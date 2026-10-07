import hmac
import json
from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query, Request
from fastapi.encoders import jsonable_encoder
from fastapi.responses import JSONResponse
from sqlalchemy.orm import Session

from app.config import settings
from app.database import get_db
from app.errors import AppError
from app.responses import success
from app.internal_schemas import ClaimIn, EventIn, FailIn, FinalizeIn, HeartbeatIn, SearchIn
from app.service.internal_agent import InternalAgentService


router = APIRouter(prefix="/internal/v1", tags=["Agent 内部接口"])


def service_identity(x_service_key: str | None = Header(default=None)):
    configured = settings.internal_service_key.get_secret_value() if settings.internal_service_key else ""
    if len(configured) < 32:
        raise AppError(503, "SERVICE_NOT_CONFIGURED", "内部服务身份尚未配置")
    if not x_service_key or not hmac.compare_digest(x_service_key, configured):
        raise AppError(401, "SERVICE_UNAUTHORIZED", "内部服务身份无效")


def internal_service(db: Session = Depends(get_db), _=Depends(service_identity)):
    return InternalAgentService(db)


def result(request: Request, data):
    return JSONResponse(content=jsonable_encoder(success(data)), headers={"Cache-Control": "no-store"})


@router.post("/runs/{id}/claim")
def claim(id: UUID, request: Request, body: ClaimIn, svc: InternalAgentService = Depends(internal_service)):
    return result(request, svc.claim(str(id), body.worker_id))


@router.post("/runs/{id}/heartbeat")
def heartbeat(id: UUID, request: Request, body: HeartbeatIn, x_run_lease: str | None = Header(default=None), svc: InternalAgentService = Depends(internal_service)):
    return result(request, svc.heartbeat(str(id), body.attempt, x_run_lease))


@router.get("/runs/{id}/context")
def context(id: UUID, request: Request, x_run_attempt: int = Header(ge=1), x_run_lease: str | None = Header(default=None), svc: InternalAgentService = Depends(internal_service)):
    return result(request, svc.context(str(id), x_run_attempt, x_run_lease))


@router.post("/runs/{id}/search")
def search(id: UUID, request: Request, body: SearchIn, x_run_attempt: int = Header(ge=1), x_run_lease: str | None = Header(default=None), svc: InternalAgentService = Depends(internal_service)):
    return result(request, svc.search(str(id), x_run_attempt, x_run_lease, body))


@router.get("/runs/{id}/sources/{source_id}")
def source(id: UUID, source_id: UUID, request: Request, revision: int | None = Query(default=None, ge=1), locator: str | None = None, x_run_attempt: int = Header(ge=1), x_run_lease: str | None = Header(default=None), svc: InternalAgentService = Depends(internal_service)):
    parsed = None
    if locator:
        try:
            parsed = json.loads(locator)
        except (TypeError, ValueError):
            raise AppError(422, "VALIDATION_ERROR", "locator 必须是 JSON 对象") from None
        if not isinstance(parsed, dict):
            raise AppError(422, "VALIDATION_ERROR", "locator 必须是 JSON 对象")
    return result(request, svc.source(str(id), x_run_attempt, x_run_lease, str(source_id), revision, parsed))


@router.post("/runs/{id}/events")
def event(id: UUID, request: Request, body: EventIn, x_run_lease: str | None = Header(default=None), svc: InternalAgentService = Depends(internal_service)):
    return result(request, svc.event(str(id), x_run_lease, body))


@router.post("/runs/{id}/finalize")
def finalize(id: UUID, request: Request, body: FinalizeIn, x_run_lease: str | None = Header(default=None), svc: InternalAgentService = Depends(internal_service)):
    return result(request, svc.finalize(str(id), x_run_lease, body))


@router.post("/runs/{id}/fail")
def fail(id: UUID, request: Request, body: FailIn, x_run_lease: str | None = Header(default=None), svc: InternalAgentService = Depends(internal_service)):
    return result(request, svc.fail(str(id), x_run_lease, body))
