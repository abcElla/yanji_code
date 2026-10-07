import uuid
import logging
from starlette.exceptions import HTTPException
from app.responses import success, failure
from fastapi.openapi.utils import get_openapi
from fastapi import FastAPI, Request, Depends
from sqlalchemy.orm import Session
from app.database import get_db
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from fastapi.encoders import jsonable_encoder
from app.controller.api import router
from app.controller.internal import router as internal_router
from app.errors import AppError, app_error_handler

app = FastAPI(title="研迹业务后端 API", version="0.3.3", description="研迹业务后端，契约3.3。JSON 统一返回 Result<T>；文件下载返回二进制。")
app.include_router(router)
app.include_router(internal_router)
app.add_exception_handler(AppError, app_error_handler)


@app.middleware("http")
async def request_id(request: Request, call_next):
    request.state.request_id = str(uuid.uuid4())
    response = await call_next(request)
    response.headers["X-Request-Id"] = request.state.request_id
    return response


@app.exception_handler(RequestValidationError)
async def validation_error(request: Request, exc: RequestValidationError):
    return JSONResponse(status_code=422, content=failure(422, "VALIDATION_ERROR", "请求字段无效", {"fields": [{"loc": list(e["loc"]), "message": e["msg"]} for e in exc.errors()]}))


@app.exception_handler(HTTPException)
async def http_error(request: Request, exc: HTTPException):
    codes = {404: "NOT_FOUND", 405: "METHOD_NOT_ALLOWED"}
    return JSONResponse(status_code=exc.status_code, content=failure(exc.status_code, codes.get(exc.status_code, "HTTP_ERROR"), str(exc.detail)), headers=exc.headers)


@app.exception_handler(Exception)
async def unexpected_error(request: Request, exc: Exception):
    logging.getLogger(__name__).error("Unhandled request failure", exc_info=exc)
    return JSONResponse(status_code=500, content=failure(500, "INTERNAL_ERROR", "服务器内部错误"), headers={"X-Request-Id": getattr(request.state, "request_id", str(uuid.uuid4()))})


@app.get("/health/live", tags=["运维"])
def live():
    return success({"status": "ok"})


@app.get("/health/ready", tags=["运维"])
def ready(db: Session = Depends(get_db)):
    from app.service.worker_health import readiness
    try:
        data = readiness(db)
    except Exception:
        logging.getLogger(__name__).warning("Readiness database or heartbeat schema unavailable")
        return JSONResponse(status_code=503, content=failure(503, "READINESS_UNAVAILABLE",
                            "数据库或Worker心跳表不可用", retryable=True))
    if data["status"] != "ready":
        return JSONResponse(status_code=503, content=jsonable_encoder(failure(503, "BACKGROUND_NOT_READY",
                            "后台消费者缺失或队列积压", data, retryable=True)))
    return JSONResponse(content=jsonable_encoder(success(data)))


def result_openapi():
    """Declare the common envelope without wrapping file streams."""
    if app.openapi_schema:
        return app.openapi_schema
    schema = get_openapi(title=app.title, version=app.version, description=app.description, routes=app.routes)
    error_schema = {"type": "object", "required": ["code", "data", "message"], "properties": {
        "code": {"type": "integer", "minimum": 1}, "message": {"type": "string"},
        "data": {"type": "object", "required": ["error_code", "retryable", "details"], "properties": {
            "error_code": {"type": "string"}, "retryable": {"type": "boolean"}, "details": {"type": "object"}}}}}
    for path, item in schema["paths"].items():
        for operation in item.values():
            if not isinstance(operation, dict) or "responses" not in operation:
                continue
            if path == "/api/v1/files/{id}/download":
                operation["responses"]["200"] = {"description": "文件二进制流", "content": {"application/octet-stream": {"schema": {"type": "string", "format": "binary"}}}}
            for status, response in operation["responses"].items():
                response["headers"] = {"X-Request-Id": {"schema": {"type": "string", "format": "uuid"}}}
                content = response.get("content", {}).get("application/json")
                if content is not None and status.startswith("2"):
                    declared = content.get("schema", {})
                    name = declared.get("$ref", "").rsplit("/", 1)[-1]
                    resolved = schema.get("components", {}).get("schemas", {}).get(name, declared)
                    if {"code", "data", "message"}.issubset(resolved.get("properties", {})):
                        continue  # Preserve typed Result<T> instead of erasing its data model.
                    content["schema"] = {"type": "object", "required": ["code", "data", "message"], "properties": {
                        "code": {"type": "integer", "enum": [0]}, "data": declared, "message": {"type": "string", "enum": ["success"]}}}
            for status in (400, 401, 403, 404, 405, 409, 413, 415, 422, 429, 500, 503):
                operation["responses"][str(status)] = {"description": "Result 错误；code=HTTP状态码×100", "headers": {"X-Request-Id": {"schema": {"type": "string", "format": "uuid"}}}, "content": {"application/json": {"schema": error_schema}}}
    app.openapi_schema = schema
    return schema


app.openapi = result_openapi
