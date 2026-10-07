from datetime import date, datetime, time, timedelta, timezone
from typing import Any, Literal
from uuid import UUID
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator
from app.responses import Result


class StrictModel(BaseModel):
    model_config = ConfigDict(extra="forbid")


class EvidenceLocator(StrictModel):
    kind: Literal["pdf_page", "docx_paragraph", "record_field"]
    page: int | None = Field(default=None, ge=1)
    paragraph: int | None = Field(default=None, ge=1)
    field: str | None = Field(default=None, min_length=1, max_length=100)

    @model_validator(mode="after")
    def correct_position(self):
        if (self.kind == "pdf_page" and self.page is None) or (self.kind == "docx_paragraph" and self.paragraph is None) or (self.kind == "record_field" and not self.field):
            raise ValueError("locator 缺少与 kind 对应的位置")
        return self


class EvidenceRef(StrictModel):
    source_id: UUID
    source_revision: int = Field(ge=1)
    chunk_id: str | None = Field(default=None, max_length=80)
    locator: EvidenceLocator
    quote: str = Field(min_length=1, max_length=300)


class RegisterIn(StrictModel):
    username: str = Field(pattern=r"^[A-Za-z0-9_]{4,32}$")
    password: str = Field(min_length=6, max_length=12)
    display_name: str = Field(min_length=1, max_length=50)
    role: Literal["student", "mentor"] = Field(default="student", description="注册账号身份；省略时为学生。导师注册时自动建立实验室")


class LoginIn(StrictModel):
    username: str
    password: str
    installation_id: UUID
    device_label: str = Field(max_length=100)


class PasswordIn(StrictModel):
    current_password: str
    new_password: str = Field(min_length=6, max_length=12)


class MentorApplicationIn(StrictModel):
    mentor_id: UUID
    lab_id: UUID


class MentorDecisionIn(StrictModel):
    decision: Literal["approve", "reject"]
    reason: str | None = Field(default=None, max_length=500)


class StageCreate(StrictModel):
    student_id: UUID
    lab_id: UUID | None = None
    title: str = Field(min_length=1, max_length=200)
    goal: str = Field(min_length=1, max_length=5000)
    due_at: datetime | None = None
    rule_set_id: UUID | None = None

    @field_validator("due_at", mode="before")
    @classmethod
    def normalize_due_at(cls, value):
        return parse_due_at(value)


class StagePatch(StrictModel):
    expected_version: int = Field(ge=1)
    title: str | None = Field(default=None, min_length=1, max_length=200)
    goal: str | None = Field(default=None, min_length=1, max_length=5000)
    due_at: datetime | None = None

    @field_validator("due_at", mode="before")
    @classmethod
    def normalize_due_at(cls, value):
        return parse_due_at(value)


class StageSubmit(StrictModel):
    expected_version: int = Field(ge=1)
    evidence_refs: list[EvidenceRef] = []


class StageReview(StrictModel):
    expected_version: int = Field(ge=1)
    decision: Literal["accept", "return"]
    comment: str = Field(default="", max_length=5000)


class TaskCreate(StrictModel):
    student_id: UUID
    lab_id: UUID | None = None
    stage_id: UUID | None = None
    title: str = Field(min_length=1, max_length=200)
    description: str = Field(default="", max_length=5000)
    type: Literal["reading", "experiment", "writing", "other"] = "other"
    due_at: datetime | None = None
    priority: int = Field(default=2, ge=1, le=3)
    acceptance_criteria: list[str] = []
    dependency_ids: list[UUID] = Field(default_factory=list, max_length=100)

    @field_validator("due_at", mode="before")
    @classmethod
    def normalize_due_at(cls, value):
        return parse_due_at(value)


class TaskPatch(StrictModel):
    expected_version: int = Field(ge=1)
    title: str | None = Field(default=None, min_length=1, max_length=200)
    description: str | None = Field(default=None, max_length=5000)
    due_at: datetime | None = None
    priority: int | None = Field(default=None, ge=1, le=3)
    acceptance_criteria: list[str] | None = None
    dependency_ids: list[UUID] | None = Field(default=None, max_length=100)

    @field_validator("due_at", mode="before")
    @classmethod
    def normalize_due_at(cls, value):
        return parse_due_at(value)


class TaskTransition(StrictModel):
    expected_version: int = Field(ge=1)
    to_status: Literal["todo", "in_progress", "blocked", "submitted", "completed"]
    evidence_refs: list[EvidenceRef] = []
    comment: str = Field(default="", max_length=5000)


class ReportItem(StrictModel):
    id: UUID
    text: str = Field(min_length=1, max_length=5000)
    origin: Literal["human", "agent", "human_edited"]
    source_refs: list[EvidenceRef] = Field(default_factory=list, max_length=50)

    @model_validator(mode="after")
    def agent_items_need_sources(self):
        if self.origin == "agent" and not self.source_refs:
            raise ValueError("agent 条目必须包含来源")
        return self


class ExperimentContent(StrictModel):
    purpose: str = Field(min_length=1, max_length=5000)
    parameters: dict[str, Any] = Field(default_factory=dict)
    steps: list[str] = Field(default_factory=list, max_length=200)
    results: str = Field(default="", max_length=20000)
    reflection: str = Field(default="", max_length=10000)
    file_ids: list[UUID] = Field(default_factory=list, max_length=50)


class ExperimentCreate(ExperimentContent):
    task_id: UUID | None = None
    visibility: Literal["private", "lab", "mentors"] = "private"


class ExperimentPatch(ExperimentContent):
    expected_version: int = Field(ge=1)


class NoteCreate(StrictModel):
    paper_id: UUID
    task_id: UUID | None = None
    claims: list[str] = Field(default_factory=list, max_length=200)
    questions: list[str] = Field(default_factory=list, max_length=200)
    source_refs: list[EvidenceRef] = Field(default_factory=list, max_length=100)


class NotePatch(StrictModel):
    expected_version: int = Field(ge=1)
    claims: list[str] = Field(default_factory=list, max_length=200)
    questions: list[str] = Field(default_factory=list, max_length=200)
    source_refs: list[EvidenceRef] = Field(default_factory=list, max_length=100)


class ReportCreate(StrictModel):
    week_start: date
    done_items: list[ReportItem] = Field(default_factory=list, max_length=200)
    issues: list[ReportItem] = Field(default_factory=list, max_length=200)
    next_plan: list[ReportItem] = Field(default_factory=list, max_length=200)
    help_needed: list[ReportItem] = Field(default_factory=list, max_length=200)


class ReportPatch(StrictModel):
    expected_version: int = Field(ge=1)
    done_items: list[ReportItem] = Field(max_length=200)
    issues: list[ReportItem] = Field(max_length=200)
    next_plan: list[ReportItem] = Field(max_length=200)
    help_needed: list[ReportItem] = Field(max_length=200)


class VersionIn(StrictModel):
    expected_version: int


class ProposalReject(StrictModel):
    expected_version: int = Field(ge=1)
    reason: str = Field(min_length=1, max_length=2000)


class PaperCreate(StrictModel):
    file_id: UUID
    title: str = Field(min_length=1, max_length=500)
    visibility: Literal["private", "lab"]


class ReviewIn(StrictModel):
    expected_version: int = Field(ge=1)
    report_revision: int = Field(ge=1)
    decision: Literal["reviewed", "changes_requested"]
    body: str = Field(min_length=1, max_length=10000)


class ReviewDraftPatch(StrictModel):
    expected_version: int = Field(ge=1)
    body: str = Field(min_length=1, max_length=10000)


class Subject(StrictModel):
    student_id: UUID
    stage_id: UUID | None = None
    task_id: UUID | None = None
    paper_id: UUID | None = None


class RunCreate(StrictModel):
    kind: Literal["stage_plan", "paper_guide", "weekly_report", "research_qa", "risk_brief"]
    subject: Subject
    input: dict[str, Any]
    client_context: dict[str, Any] = {}


DataEnvelope = Result[Any]


def parse_due_at(value):
    if value is None or isinstance(value, datetime):
        parsed = value
    elif isinstance(value, date):
        parsed = datetime.combine(value, time(23, 59, 59), tzinfo=timezone(timedelta(hours=8)))
    elif isinstance(value, str) and len(value) == 10:
        parsed = datetime.combine(date.fromisoformat(value), time(23, 59, 59), tzinfo=timezone(timedelta(hours=8)))
    else:
        parsed = datetime.fromisoformat(value) if isinstance(value, str) else value
    if parsed is not None and (not isinstance(parsed, datetime) or parsed.tzinfo is None or parsed.utcoffset() is None):
        raise ValueError("due_at 必须包含时区")
    return parsed.astimezone(timezone.utc).replace(tzinfo=None) if parsed is not None else None
