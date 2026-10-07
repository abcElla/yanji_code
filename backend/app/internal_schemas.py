from datetime import datetime, timezone
from typing import Any, Literal
from uuid import UUID

from pydantic import Field, field_validator

from app.schemas import EvidenceRef, StrictModel


class ClaimIn(StrictModel):
    worker_id: str = Field(min_length=1, max_length=100)


class HeartbeatIn(StrictModel):
    attempt: int = Field(ge=1)


class SearchIn(StrictModel):
    query: str = Field(min_length=1, max_length=500)
    stage_id: UUID | None = None
    source_kinds: list[str] | None = Field(default=None, max_length=10)
    top_k: int = Field(default=6, ge=1, le=10)


class EventIn(StrictModel):
    attempt: int = Field(ge=1)
    event_key: str = Field(min_length=1, max_length=100)
    step: str = Field(min_length=1, max_length=80)
    status: str = Field(min_length=1, max_length=30)
    message: str | None = Field(default=None, max_length=500)


class Claim(StrictModel):
    text: str = Field(min_length=1, max_length=5000)
    source_refs: list[EvidenceRef] = Field(default_factory=list)


class AgentResultIn(StrictModel):
    outcome: Literal["ok", "insufficient_evidence", "needs_input"]
    summary: str = Field(min_length=1, max_length=5000)
    claims: list[Claim] = Field(default_factory=list)
    missing_inputs: list[str] = Field(default_factory=list)
    limitations: list[str] = Field(default_factory=list)


class BaseVersion(StrictModel):
    type: Literal["task", "stage", "weekly_report", "paper", "reading_note", "mentor_review_draft"]
    id: UUID | None
    version: int = Field(ge=0)


class ProposalDraft(StrictModel):
    action_type: Literal["task.create_batch", "task.reschedule_batch", "weekly_report.draft", "reading_note.draft", "mentor_feedback.draft"]
    target_student_id: UUID
    target: dict[str, Any] | None = None
    payload: dict[str, Any]
    reason: str = Field(min_length=1, max_length=5000)
    source_refs: list[EvidenceRef] = Field(default_factory=list)
    base_versions: list[BaseVersion] = Field(min_length=1)
    expires_at: datetime

    @field_validator("expires_at")
    @classmethod
    def timezone_required(cls, value):
        if value.tzinfo is None or value.utcoffset() is None:
            raise ValueError("expires_at 必须带时区")
        return value.astimezone(timezone.utc)


class FinalizeIn(StrictModel):
    attempt: int = Field(ge=1)
    result: AgentResultIn
    proposal_drafts: list[ProposalDraft] = Field(default_factory=list, max_length=20)


class FailIn(StrictModel):
    attempt: int = Field(ge=1)
    code: str = Field(min_length=1, max_length=80)
    message: str = Field(min_length=1, max_length=500)
    retryable: bool = False
