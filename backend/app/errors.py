from fastapi import Request
from fastapi.responses import JSONResponse
from app.responses import failure


class AppError(Exception):
    def __init__(self, status: int, code: str, message: str, details: dict | None = None, retryable: bool = False):
        self.status, self.code, self.message = status, code, message
        self.details, self.retryable = details or {}, retryable


async def app_error_handler(request: Request, exc: AppError):
    return JSONResponse(status_code=exc.status, content=failure(exc.status, exc.code, exc.message, exc.details, exc.retryable))


def not_found():
    raise AppError(404, "NOT_FOUND", "资源不存在")


def conflict(current: int):
    raise AppError(409, "VERSION_CONFLICT", "内容已更新，请刷新后重试", {"current_version": current})
