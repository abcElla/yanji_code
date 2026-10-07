"""Response contracts for history and experiment recovery; no internal credentials."""
from datetime import datetime
from typing import Any, Literal
from uuid import UUID
from pydantic import BaseModel
from app.schemas import Subject

RunKind = Literal["stage_plan", "paper_guide", "weekly_report", "research_qa", "risk_brief"]


class RunSummary(BaseModel):
    id: UUID
    kind: RunKind
    status: Literal["queued", "running", "succeeded", "failed", "cancelled"]
    step: str | None
    student_id: UUID
    subject: Subject
    input: dict[str, str | int]
    created_at: datetime
    started_at: datetime | None
    finished_at: datetime | None
    version: int


class RunDetail(RunSummary):
    result: dict[str, Any] | None
    error: dict[str, Any] | None
    proposal_ids: list[UUID]
    queue: dict[str, Any] | None


class RunPage(BaseModel):
    runs: list[RunSummary]
    next_cursor: str | None


class ExperimentSummary(BaseModel):
    id: UUID
    task_id: UUID | None
    status: Literal["draft", "confirmed"]
    visibility: Literal["private", "mentors", "lab"]
    current_revision: int
    version: int
    purpose: str
    confirmed_at: datetime | None
    created_at: datetime


class ExperimentPage(BaseModel):
    experiments: list[ExperimentSummary]
    next_cursor: str | None


class ExperimentDetail(ExperimentSummary):
    lab_id: UUID
    owner_id: UUID
    revision: int
    parameters: dict[str, Any]
    steps: list[str]
    results: str
    reflection: str
    file_ids: list[UUID]
    source_id: UUID | None = None
    source_revision: int | None = None
