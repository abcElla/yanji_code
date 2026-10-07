import hashlib
import json
from datetime import date, timedelta
from typing import Literal
from fastapi import APIRouter, Depends, File, Form, Header, Query, Request, UploadFile
from fastapi.responses import FileResponse
from starlette.background import BackgroundTask
from app import storage
from app.public_models import RunKind, RunPage, RunDetail, ExperimentPage, ExperimentDetail
from app.schemas import Result
from fastapi.encoders import jsonable_encoder
from uuid import UUID
from sqlalchemy.orm import Session
from sqlalchemy.exc import IntegrityError
from app import models as m
from app.config import settings
from app.database import get_db
from app.errors import AppError, not_found
from app.mapper.repository import Mapper
from app.schemas import RegisterIn, LoginIn, PasswordIn, MentorApplicationIn, MentorDecisionIn, StageCreate, StagePatch, StageSubmit, StageReview, TaskCreate, TaskPatch, TaskTransition, ReportCreate, ReportPatch, VersionIn, ReviewIn, RunCreate, PaperCreate, ProposalReject, ExperimentCreate, ExperimentPatch, NoteCreate, NotePatch, ReviewDraftPatch
from app.security import current_actor
from app.service.auth import register, login, me_data, logout, list_sessions, revoke_session as revoke_user_session, change_password
from app.service.mentor_applications import mentors as list_mentors, my_application, apply as apply_to_mentor, pending as pending_applications, decide as decide_application
from app.service.business import BusinessService
from app.service.overview import NotificationService, OverviewService
from app.service.stage_task import StageTaskService
from app.service.file_source import FileSourceService
from app.service.agent import AgentService
from app.service.records import RecordService
from app.schemas import parse_due_at

from app.responses import UNSET, success

router = APIRouter(prefix="/api/v1")


def envelope(request: Request, data, next_cursor=UNSET):
    return success(data, next_cursor)


def business(db: Session = Depends(get_db), actor: m.User = Depends(current_actor)) -> BusinessService:
    return BusinessService(db, actor)


def stage_task(db: Session = Depends(get_db), actor: m.User = Depends(current_actor)) -> StageTaskService:
    return StageTaskService(db, actor)


def overview(db: Session = Depends(get_db), actor: m.User = Depends(current_actor)) -> OverviewService:
    return OverviewService(db, actor)


def notifications(db: Session = Depends(get_db), actor: m.User = Depends(current_actor)) -> NotificationService:
    return NotificationService(db, actor)


def file_source(db: Session = Depends(get_db), actor: m.User = Depends(current_actor)) -> FileSourceService:
    return FileSourceService(db, actor)


def agent(db: Session = Depends(get_db), actor: m.User = Depends(current_actor)) -> AgentService:
    return AgentService(db, actor)


def records(db: Session = Depends(get_db), actor: m.User = Depends(current_actor)) -> RecordService:
    return RecordService(db, actor)


def idem(request: Request, db: Session, actor: m.User, key: str | None, body: dict, build):
    if not key or len(key) > 100:
        raise AppError(422, "VALIDATION_ERROR", "Idempotency-Key 必填，最多100字符")
    repo = Mapper(db)
    path = request.url.path
    digest = hashlib.sha256(json.dumps(body, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode()).hexdigest()
    record = repo.one(m.IdempotencyRecord, m.IdempotencyRecord.actor_id == actor.id, m.IdempotencyRecord.method == request.method, m.IdempotencyRecord.path == path, m.IdempotencyRecord.key == key)
    if record:
        if record.body_hash != digest:
            raise AppError(409, "IDEMPOTENCY_CONFLICT", "同一幂等键对应不同请求")
        return record.response
    result = build()
    repo.add(m.IdempotencyRecord(actor_id=actor.id, method=request.method, path=path, key=key, body_hash=digest, response=jsonable_encoder(result), expires_at=m.now() + timedelta(days=7)))
    db.commit()
    return result


@router.post("/auth/register", status_code=201, tags=["身份与总览"])
def auth_register(request: Request, body: RegisterIn, db: Session = Depends(get_db)):
    return envelope(request, register(db, body))


@router.post("/auth/login", tags=["身份与总览"])
def auth_login(request: Request, body: LoginIn, db: Session = Depends(get_db)):
    return envelope(request, login(db, body, request.client.host if request.client else "unknown"))


@router.post("/auth/logout", tags=["身份与总览"])
def auth_logout(request: Request, authorization: str = Header(), db: Session = Depends(get_db), actor: m.User = Depends(current_actor)):
    return envelope(request, logout(db, authorization))


@router.get("/auth/sessions", tags=["身份与总览"])
def auth_sessions(request: Request, authorization: str = Header(), db: Session = Depends(get_db), actor: m.User = Depends(current_actor)):
    return envelope(request, list_sessions(db, actor, authorization))


@router.delete("/auth/sessions/{id}", tags=["身份与总览"])
def revoke_session(id: str, request: Request, db: Session = Depends(get_db), actor: m.User = Depends(current_actor)):
    return envelope(request, revoke_user_session(db, actor, id))


@router.post("/auth/password", tags=["身份与总览"])
def auth_password(request: Request, body: PasswordIn, db: Session = Depends(get_db), actor: m.User = Depends(current_actor)):
    return envelope(request, change_password(db, actor, body.current_password, body.new_password))


@router.get("/me", tags=["身份与总览"])
def me(request: Request, db: Session = Depends(get_db), actor: m.User = Depends(current_actor)):
    return envelope(request, me_data(db, actor))


@router.get("/mentors", tags=["导师申请"])
def mentor_list(request: Request, keyword: str = Query(default="", max_length=100), cursor: UUID | None = None,
                limit: int = Query(default=20, ge=1, le=100), db: Session = Depends(get_db), actor: m.User = Depends(current_actor)):
    return envelope(request, list_mentors(db, keyword, str(cursor) if cursor else None, limit))


@router.post("/mentor-applications", status_code=201, tags=["导师申请"])
def mentor_application_create(request: Request, body: MentorApplicationIn, db: Session = Depends(get_db), actor: m.User = Depends(current_actor)):
    return envelope(request, apply_to_mentor(db, actor, str(body.mentor_id), str(body.lab_id)))


@router.get("/mentor-applications/me", tags=["导师申请"])
def mentor_application_me(request: Request, db: Session = Depends(get_db), actor: m.User = Depends(current_actor)):
    return envelope(request, my_application(db, actor))


@router.get("/mentor-applications/pending", tags=["导师申请"])
def mentor_application_pending(request: Request, db: Session = Depends(get_db), actor: m.User = Depends(current_actor)):
    return envelope(request, pending_applications(db, actor))


@router.post("/mentor-applications/{id}/decision", tags=["导师申请"])
def mentor_application_decision(id: UUID, request: Request, body: MentorDecisionIn, db: Session = Depends(get_db), actor: m.User = Depends(current_actor)):
    return envelope(request, decide_application(db, actor, str(id), body.decision, body.reason))


@router.get("/client-config", tags=["身份与总览"])
def client_config(request: Request, platform: Literal["android"] = "android", build: int = Query(1, ge=0)):
    return envelope(request, {"api_contract": settings.api_contract_version, "min_supported_build": settings.min_supported_build, "latest_build": settings.latest_build, "update_url": settings.update_url or None})


@router.get("/students", tags=["身份与总览"])
def students(request: Request, cursor: str | None = None, limit: int = Query(20, ge=1, le=100), svc: OverviewService = Depends(overview)):
    items, next_cursor = svc.students(cursor, limit)
    return envelope(request, {"students": items}, next_cursor)


@router.get("/dashboard", tags=["身份与总览"])
def dashboard(request: Request, role: str | None = None, student_id: str | None = None, svc: OverviewService = Depends(overview)):
    return envelope(request, svc.dashboard(role, student_id))


@router.get("/notifications", tags=["身份与总览"])
def notifications_list(request: Request, cursor: str | None = None, unread_only: bool = False, limit: int = Query(20, ge=1, le=100), svc: NotificationService = Depends(notifications)):
    items, next_cursor = svc.list(cursor, unread_only, limit)
    return envelope(request, {"items": items}, next_cursor)


@router.post("/notifications/{id}/read", tags=["身份与总览"])
def notifications_mark_read(id: str, request: Request, svc: NotificationService = Depends(notifications)):
    return envelope(request, {"notification": svc.mark_read(id)})


@router.post("/stages", status_code=201, tags=["阶段与任务"])
def stages_create(request: Request, body: StageCreate, svc: StageTaskService = Depends(stage_task)):
    return envelope(request, svc.create_stage(body))


@router.get("/stages", tags=["阶段与任务"])
def stages_list(request: Request, student_id: str | None = None, cursor: str | None = None, limit: int = Query(20, ge=1, le=100), svc: StageTaskService = Depends(stage_task)):
    items, next_cursor = svc.list_stages(student_id, cursor, limit)
    return envelope(request, {"stages": items}, next_cursor)


@router.get("/stages/{id}", tags=["阶段与任务"])
def stages_get(id: str, request: Request, svc: StageTaskService = Depends(stage_task)):
    return envelope(request, svc.stage_detail(id))


@router.patch("/stages/{id}", tags=["阶段与任务"])
def stages_patch(id: str, request: Request, body: StagePatch, svc: StageTaskService = Depends(stage_task)):
    return envelope(request, svc.patch_stage(id, body))


@router.post("/stages/{id}/submit", tags=["阶段与任务"])
def stages_submit(id: str, request: Request, body: StageSubmit, idempotency_key: str | None = Header(default=None), svc: StageTaskService = Depends(stage_task)):
    svc.stage(id)
    result = idem(request, svc.db, svc.actor, idempotency_key, body.model_dump(mode="json"), lambda: svc.submit_stage(id, body, commit=False))
    return envelope(request, result)


@router.post("/stages/{id}/review", tags=["阶段与任务"])
def stages_review(id: str, request: Request, body: StageReview, svc: StageTaskService = Depends(stage_task)):
    return envelope(request, svc.review_stage(id, body))


@router.get("/tasks", tags=["阶段与任务"])
def tasks_list(request: Request, student_id: str | None = None, stage_id: str | None = None, status: str | None = None, due_before: str | None = None, cursor: str | None = None, limit: int = Query(20, ge=1, le=100), svc: StageTaskService = Depends(stage_task)):
    try:
        deadline = parse_due_at(due_before) if due_before else None
    except ValueError:
        raise AppError(422, "VALIDATION_ERROR", "due_before 必须是带时区时间或 YYYY-MM-DD") from None
    items, next_cursor = svc.list_tasks(student_id, stage_id, status, deadline, cursor, limit)
    return envelope(request, {"tasks": items}, next_cursor)


@router.post("/tasks", status_code=201, tags=["阶段与任务"])
def tasks_create(request: Request, body: TaskCreate, svc: StageTaskService = Depends(stage_task)):
    return envelope(request, svc.create_task(body))


@router.get("/tasks/{id}", tags=["阶段与任务"])
def tasks_get(id: str, request: Request, svc: StageTaskService = Depends(stage_task)):
    return envelope(request, svc.task_detail(id))


@router.patch("/tasks/{id}", tags=["阶段与任务"])
def tasks_patch(id: str, request: Request, body: TaskPatch, svc: StageTaskService = Depends(stage_task)):
    return envelope(request, svc.patch_task(id, body))


@router.post("/tasks/{id}/transition", tags=["阶段与任务"])
def tasks_transition(id: str, request: Request, body: TaskTransition, idempotency_key: str | None = Header(default=None), svc: StageTaskService = Depends(stage_task)):
    svc.task(id)
    result = idem(request, svc.db, svc.actor, idempotency_key, body.model_dump(mode="json"), lambda: svc.transition_task(id, body, commit=False))
    return envelope(request, result)


@router.get("/tasks/{id}/events", tags=["阶段与任务"])
def tasks_events(id: str, request: Request, cursor: str | None = None, limit: int = Query(20, ge=1, le=100), svc: StageTaskService = Depends(stage_task)):
    items, next_cursor = svc.task_events(id, cursor, limit)
    return envelope(request, {"events": items}, next_cursor)


@router.get("/experiments", response_model=Result[ExperimentPage], tags=["实验 笔记 周报"])
def experiments_list(request: Request, student_id: UUID | None = None, task_id: UUID | None = None, cursor: str | None = None, limit: int = Query(20, ge=1, le=100), svc: RecordService = Depends(records)):
    return envelope(request, svc.list_experiments(str(student_id) if student_id else None, str(task_id) if task_id else None, cursor, limit))


@router.post("/experiments", status_code=201, response_model=Result[ExperimentDetail], tags=["实验 笔记 周报"])
def experiments_create(request: Request, body: ExperimentCreate, svc: RecordService = Depends(records)):
    return envelope(request, svc.create_experiment(body))


@router.get("/experiments/{id}", response_model=Result[ExperimentDetail], tags=["实验 笔记 周报"])
def experiments_get(id: UUID, request: Request, revision: int | None = Query(default=None, ge=1), svc: RecordService = Depends(records)):
    return envelope(request, svc.experiment_data(svc.experiment(str(id)), revision))


@router.patch("/experiments/{id}", response_model=Result[ExperimentDetail], tags=["实验 笔记 周报"])
def experiments_patch(id: UUID, request: Request, body: ExperimentPatch, svc: RecordService = Depends(records)):
    return envelope(request, svc.patch_experiment(str(id), body))


@router.post("/experiments/{id}/confirm", response_model=Result[ExperimentDetail], tags=["实验 笔记 周报"])
def experiments_confirm(id: UUID, request: Request, body: VersionIn, svc: RecordService = Depends(records)):
    return envelope(request, svc.confirm_experiment(str(id), body.expected_version))


@router.post("/notes", status_code=201, tags=["实验 笔记 周报"])
def notes_create(request: Request, body: NoteCreate, svc: RecordService = Depends(records)):
    return envelope(request, svc.create_note(body))


@router.get("/notes/{id}", tags=["实验 笔记 周报"])
def notes_get(id: UUID, request: Request, revision: int | None = Query(default=None, ge=1), svc: RecordService = Depends(records)):
    return envelope(request, svc.note_data(svc.note(str(id)), revision))


@router.patch("/notes/{id}", tags=["实验 笔记 周报"])
def notes_patch(id: UUID, request: Request, body: NotePatch, svc: RecordService = Depends(records)):
    return envelope(request, svc.patch_note(str(id), body))


@router.post("/notes/{id}/confirm", tags=["实验 笔记 周报"])
def notes_confirm(id: UUID, request: Request, body: VersionIn, svc: RecordService = Depends(records)):
    return envelope(request, svc.confirm_note(str(id), body.expected_version))


@router.get("/weekly-reports", tags=["实验 笔记 周报"])
def reports_list(request: Request, student_id: UUID | None = None, week_start: date | None = None, status: str | None = None, cursor: str | None = None, limit: int = Query(20, ge=1, le=100), svc: RecordService = Depends(records)):
    items, next_cursor = svc.list_reports(str(student_id) if student_id else None, week_start, status, cursor, limit)
    return envelope(request, {"reports": items}, next_cursor)


@router.post("/weekly-reports", status_code=201, tags=["实验 笔记 周报"])
def reports_create(request: Request, body: ReportCreate, svc: RecordService = Depends(records)):
    return envelope(request, svc.create_report(body))


@router.get("/weekly-reports/{id}", tags=["实验 笔记 周报"])
def reports_get(id: UUID, request: Request, revision: int | None = Query(default=None, ge=1), svc: RecordService = Depends(records)):
    return envelope(request, svc.report_data(svc.report(str(id)), revision, include_reviews=True))


@router.patch("/weekly-reports/{id}", tags=["实验 笔记 周报"])
def reports_patch(id: UUID, request: Request, body: ReportPatch, svc: RecordService = Depends(records)):
    return envelope(request, svc.patch_report(str(id), body))


@router.post("/weekly-reports/{id}/submit", tags=["实验 笔记 周报"])
def reports_submit(id: UUID, request: Request, body: VersionIn, idempotency_key: str | None = Header(default=None), svc: RecordService = Depends(records)):
    svc.report(str(id), editing=True)
    result = idem(request, svc.db, svc.actor, idempotency_key, body.model_dump(), lambda: svc.submit_report(str(id), body.expected_version, commit=False))
    return envelope(request, result)


@router.post("/weekly-reports/{id}/reviews", tags=["实验 笔记 周报"])
def reports_review(id: UUID, request: Request, body: ReviewIn, svc: RecordService = Depends(records)):
    return envelope(request, svc.review_report(str(id), body))


@router.get("/review-drafts/{id}", tags=["实验 笔记 周报"])
def review_drafts_get(id: UUID, request: Request, svc: RecordService = Depends(records)):
    return envelope(request, svc.review_draft_data(svc.review_draft(str(id))))


@router.patch("/review-drafts/{id}", tags=["实验 笔记 周报"])
def review_drafts_patch(id: UUID, request: Request, body: ReviewDraftPatch, svc: RecordService = Depends(records)):
    return envelope(request, svc.patch_review_draft(str(id), body))


@router.get("/agent-runs", response_model=Result[RunPage], tags=["AI与建议"])
def agent_runs_list(request: Request, student_id: UUID | None = None, kind: RunKind | None = None, cursor: str | None = None, limit: int = Query(20, ge=1, le=100), svc: AgentService = Depends(agent)):
    return envelope(request, svc.list_runs(str(student_id) if student_id else None, kind, cursor, limit))


@router.post("/agent-runs", status_code=202, tags=["AI与建议"])
def runs_create(request: Request, body: RunCreate, idempotency_key: str | None = Header(default=None), svc: AgentService = Depends(agent)):
    svc.access_student(str(body.subject.student_id))
    result = idem(request, svc.db, svc.actor, idempotency_key, body.model_dump(mode="json"), lambda: svc.create_run(body, commit=False))
    return envelope(request, result)


@router.get("/agent-runs/{id}", response_model=Result[RunDetail], tags=["AI与建议"])
def runs_get(id: UUID, request: Request, svc: AgentService = Depends(agent)):
    return envelope(request, svc.run(str(id)))


@router.get("/agent-runs/{id}/events", tags=["AI与建议"])
def runs_events(id: UUID, request: Request, after_seq: int = Query(0, ge=0), limit: int = Query(20, ge=1, le=100), svc: AgentService = Depends(agent)):
    return envelope(request, svc.events(str(id), after_seq, limit))


@router.post("/agent-runs/{id}/cancel", tags=["AI与建议"])
def runs_cancel(id: UUID, request: Request, body: VersionIn, svc: AgentService = Depends(agent)):
    return envelope(request, svc.cancel(str(id), body.expected_version))


@router.post("/agent-runs/{id}/retry", status_code=202, tags=["AI与建议"])
def runs_retry(id: UUID, request: Request, idempotency_key: str | None = Header(default=None), svc: AgentService = Depends(agent)):
    svc._run(str(id))
    return envelope(request, idem(request, svc.db, svc.actor, idempotency_key, {"retry_of": str(id)}, lambda: svc.retry(str(id), commit=False)))


@router.get("/proposals", tags=["AI与建议"])
def proposals_list(request: Request, run_id: UUID | None = None, status: str | None = None, student_id: UUID | None = None, svc: AgentService = Depends(agent)):
    if status and status not in {"pending", "applied", "rejected", "expired"}:
        raise AppError(422, "VALIDATION_ERROR", "status 无效")
    return envelope(request, svc.proposals(str(run_id) if run_id else None, status, str(student_id) if student_id else None))


@router.get("/proposals/{id}", tags=["AI与建议"])
def proposals_get(id: UUID, request: Request, svc: AgentService = Depends(agent)):
    return envelope(request, svc.proposal_detail(str(id)))


@router.post("/proposals/{id}/approve", tags=["AI与建议"])
def proposals_approve(id: UUID, request: Request, body: VersionIn, idempotency_key: str | None = Header(default=None), svc: AgentService = Depends(agent)):
    svc._proposal(str(id))
    try:
        result = idem(request, svc.db, svc.actor, idempotency_key, body.model_dump(), lambda: svc.approve(str(id), body.expected_version, commit=False))
    except IntegrityError:
        svc.db.rollback()
        raise AppError(409, "VERSION_CONFLICT", "业务对象已变化，请重新生成建议") from None
    return envelope(request, result)


@router.post("/proposals/{id}/reject", tags=["AI与建议"])
def proposals_reject(id: UUID, request: Request, body: ProposalReject, svc: AgentService = Depends(agent)):
    return envelope(request, svc.reject(str(id), body.expected_version, body.reason))


@router.post("/files", status_code=201, tags=["文件与来源"])
def files_upload(request: Request, file: UploadFile = File(...), purpose: str = Form(...), lab_id: UUID = Form(...), client_upload_id: UUID = Form(...), idempotency_key: str | None = Header(default=None), svc: FileSourceService = Depends(file_source)):
    return envelope(request, svc.upload(file, purpose, str(lab_id), str(client_upload_id), idempotency_key))


@router.get("/files/{id}", tags=["文件与来源"])
def files_get(id: UUID, request: Request, svc: FileSourceService = Depends(file_source)):
    return envelope(request, svc.get_file(str(id)))


@router.get("/files/{id}/download", tags=["文件与来源"])
def files_download(id: UUID, svc: FileSourceService = Depends(file_source)):
    key, mime = svc.download(str(id))
    handle = storage.materialize(key)
    try:
        path = handle.__enter__()
    except storage.StorageError:
        raise AppError(503, "STORAGE_UNAVAILABLE", "文件暂不可用", retryable=True) from None
    extension = {"application/pdf": ".pdf", "application/vnd.openxmlformats-officedocument.wordprocessingml.document": ".docx", "image/png": ".png", "image/jpeg": ".jpg"}.get(mime, "")
    try:
        return FileResponse(path, media_type=mime, filename=f"{id}{extension}", headers={"Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"}, background=BackgroundTask(handle.__exit__, None, None, None))
    except Exception:
        handle.__exit__(None, None, None)
        raise


@router.post("/papers", status_code=202, tags=["文件与来源"])
def papers_create(request: Request, body: PaperCreate, svc: FileSourceService = Depends(file_source)):
    return envelope(request, svc.create_paper(body))


@router.get("/papers", tags=["文件与来源"])
def papers_list(request: Request, keyword: str | None = None, task_id: UUID | None = None, cursor: str | None = None, limit: int = Query(20, ge=1, le=100), svc: FileSourceService = Depends(file_source)):
    items, next_cursor = svc.list_papers(keyword, str(task_id) if task_id else None, cursor, limit)
    return envelope(request, {"papers": items}, next_cursor)


@router.get("/papers/{id}", tags=["文件与来源"])
def papers_get(id: UUID, request: Request, svc: FileSourceService = Depends(file_source)):
    return envelope(request, svc.paper_data(svc.paper(str(id))))


@router.delete("/papers/{id}", tags=["文件与来源"])
def papers_delete(id: UUID, request: Request, body: VersionIn, svc: FileSourceService = Depends(file_source)):
    return envelope(request, svc.delete_paper(str(id), body.expected_version))


@router.post("/papers/{id}/reingest", status_code=202, tags=["文件与来源"])
def papers_reingest(id: UUID, request: Request, body: VersionIn, svc: FileSourceService = Depends(file_source)):
    return envelope(request, svc.reingest(str(id), body.expected_version))


@router.get("/sources/{id}", tags=["文件与来源"])
def sources_get(id: UUID, request: Request, revision: int | None = Query(default=None, ge=1), locator: str | None = None, svc: FileSourceService = Depends(file_source)):
    return envelope(request, svc.source_detail(str(id), revision, locator))
