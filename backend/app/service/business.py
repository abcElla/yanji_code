from datetime import date
from sqlalchemy.orm import Session
from app import models as m
from app.errors import AppError, not_found
from app.schemas import StageCreate, StagePatch, TaskCreate, TaskPatch, TaskTransition, ReportCreate, ReportPatch, ReviewIn, RunCreate
from app.service.common import Service, object_data

STAGE_FIELDS = ["id", "lab_id", "student_id", "title", "goal", "due_at", "rule_set_id", "status", "version"]
TASK_FIELDS = ["id", "lab_id", "student_id", "stage_id", "title", "description", "type", "due_at", "status", "priority", "acceptance_criteria", "dependency_ids", "origin", "created_by", "version"]
REPORT_FIELDS = ["id", "lab_id", "student_id", "week_start", "status", "current_revision", "version", "done_items", "issues", "next_plan", "help_needed"]


class BusinessService(Service):
    def stage(self, id: str):
        return self.visible(self.repo.get(m.Stage, id))

    def create_stage(self, data: StageCreate):
        lab = self.access_student(str(data.student_id), mentor_only=True)
        obj = self.repo.add(m.Stage(lab_id=lab, student_id=str(data.student_id), title=data.title, goal=data.goal, due_at=data.due_at, rule_set_id=str(data.rule_set_id) if data.rule_set_id else None))
        self.db.commit()
        return object_data(obj, STAGE_FIELDS)

    def patch_stage(self, id: str, data: StagePatch):
        obj = self.stage(id)
        self.access_student(obj.student_id, mentor_only=True)
        self.version(obj, data.expected_version)
        for key, value in data.model_dump(exclude_unset=True, exclude={"expected_version"}).items():
            setattr(obj, key, value)
        obj.version += 1
        self.db.commit()
        return object_data(obj, STAGE_FIELDS)

    def change_stage(self, id: str, expected: int, status: str, mentor_only: bool):
        obj = self.stage(id)
        self.access_student(obj.student_id, mentor_only=mentor_only)
        if not mentor_only and obj.student_id != self.actor.id:
            raise AppError(403, "FORBIDDEN", "只能提交本人阶段")
        self.version(obj, expected)
        if (obj.status, status) not in {("active", "submitted"), ("submitted", "accepted"), ("submitted", "active")}:
            raise AppError(400, "INVALID_STATE", "阶段状态不允许此操作")
        obj.status, obj.version = status, obj.version + 1
        self.db.commit()
        return object_data(obj, STAGE_FIELDS)

    def task(self, id: str):
        return self.visible(self.repo.get(m.Task, id))

    def task_data(self, obj):
        data = object_data(obj, TASK_FIELDS)
        data["is_overdue"] = bool(obj.due_at and obj.status != "completed" and obj.due_at.replace(tzinfo=None) < m.now().replace(tzinfo=None))
        data["blocking_reason"] = None
        if any(self.repo.get(m.Task, dep) is None or self.repo.get(m.Task, dep).status != "completed" for dep in obj.dependency_ids):
            data["blocking_reason"] = "依赖任务尚未完成"
        return data

    def create_task(self, data: TaskCreate):
        student = str(data.student_id)
        lab = self.access_student(student, mentor_only=data.stage_id is not None)
        if data.stage_id:
            stage = self.stage(str(data.stage_id))
            if stage.student_id != student or stage.lab_id != lab:
                raise AppError(400, "INVALID_STATE", "阶段与学生不匹配")
        elif student != self.actor.id:
            self.access_student(student, mentor_only=True)
        for dep_id in data.dependency_ids:
            dep = self.task(str(dep_id))
            if dep.student_id != student or dep.lab_id != lab:
                raise AppError(400, "INVALID_STATE", "依赖任务范围不匹配")
        obj = self.repo.add(m.Task(lab_id=lab, student_id=student, stage_id=str(data.stage_id) if data.stage_id else None, title=data.title, description=data.description, type=data.type, due_at=data.due_at, priority=data.priority, acceptance_criteria=data.acceptance_criteria, dependency_ids=[str(x) for x in data.dependency_ids], created_by=self.actor.id))
        self.db.commit()
        return self.task_data(obj)

    def patch_task(self, id: str, data: TaskPatch):
        obj = self.task(id)
        self.version(obj, data.expected_version)
        values = data.model_dump(exclude_unset=True, exclude={"expected_version"})
        if obj.stage_id and obj.student_id == self.actor.id and ("due_at" in values or "acceptance_criteria" in values):
            raise AppError(403, "FORBIDDEN", "学生不能修改培养任务的期限或标准")
        if obj.student_id != self.actor.id:
            self.access_student(obj.student_id, mentor_only=True)
        for key, value in values.items():
            setattr(obj, key, value)
        obj.version += 1
        self.db.commit()
        return self.task_data(obj)

    def transition_task(self, id: str, data: TaskTransition):
        obj = self.task(id)
        self.version(obj, data.expected_version)
        allowed = {"todo": {"in_progress", "blocked"}, "in_progress": {"blocked", "submitted"}, "blocked": {"in_progress", "submitted"}, "submitted": {"completed", "in_progress"}, "completed": set()}
        if data.to_status not in allowed[obj.status]:
            raise AppError(400, "INVALID_STATE", "任务状态不允许此操作")
        if data.to_status == "completed":
            if obj.stage_id:
                self.access_student(obj.student_id, mentor_only=True)
            elif obj.student_id != self.actor.id:
                self.access_student(obj.student_id, mentor_only=True)
        elif obj.student_id != self.actor.id:
            self.access_student(obj.student_id, mentor_only=True)
        if data.to_status == "submitted" and any(self.repo.get(m.Task, dep) is None or self.repo.get(m.Task, dep).status != "completed" for dep in obj.dependency_ids):
            raise AppError(400, "INVALID_STATE", "依赖任务尚未完成")
        old = obj.status
        obj.status, obj.version = data.to_status, obj.version + 1
        self.repo.add(m.TaskEvent(task_id=obj.id, actor_id=self.actor.id, from_status=old, to_status=obj.status, evidence_refs=data.evidence_refs, comment=data.comment))
        self.db.commit()
        return self.task_data(obj)

    def report(self, id: str, *, editing: bool = False):
        obj = self.visible(self.repo.get(m.WeeklyReport, id))
        if (editing or obj.status == "draft") and obj.student_id != self.actor.id:
            not_found()
        return obj

    def report_data(self, obj):
        return object_data(obj, REPORT_FIELDS)

    def create_report(self, data: ReportCreate):
        if data.week_start.weekday() != 0:
            raise AppError(400, "INVALID_PERIOD", "week_start 必须是周一")
        member = self.repo.one(m.Membership, m.Membership.user_id == self.actor.id, m.Membership.role == "student", m.Membership.active.is_(True))
        if not member:
            raise AppError(403, "FORBIDDEN", "只有学生可创建周报")
        existing = self.repo.one(m.WeeklyReport, m.WeeklyReport.student_id == self.actor.id, m.WeeklyReport.week_start == data.week_start)
        if existing:
            return self.report_data(existing)
        obj = self.repo.add(m.WeeklyReport(lab_id=member.lab_id, student_id=self.actor.id, week_start=data.week_start))
        self.repo.add(m.ReportRevision(report_id=obj.id, revision=1, content={"done_items": [], "issues": [], "next_plan": [], "help_needed": []}))
        self.db.commit()
        return self.report_data(obj)

    def patch_report(self, id: str, data: ReportPatch):
        obj = self.report(id, editing=True)
        self.version(obj, data.expected_version)
        if obj.status != "draft":
            raise AppError(400, "INVALID_STATE", "只能编辑草稿")
        content = data.model_dump(mode="json", exclude={"expected_version"})
        for key, value in content.items():
            setattr(obj, key, value)
        obj.version += 1
        obj.current_revision += 1
        self.repo.add(m.ReportRevision(report_id=obj.id, revision=obj.current_revision, content=content))
        self.db.commit()
        return self.report_data(obj)

    def submit_report(self, id: str, expected: int):
        obj = self.report(id, editing=True)
        self.version(obj, expected)
        if obj.status != "draft":
            raise AppError(400, "INVALID_STATE", "周报已经提交")
        obj.status, obj.version = "submitted", obj.version + 1
        rev = self.repo.one(m.ReportRevision, m.ReportRevision.report_id == id, m.ReportRevision.revision == obj.current_revision)
        rev.submitted_at = m.now()
        self.db.commit()
        return self.report_data(obj)

    def review_report(self, id: str, data: ReviewIn):
        obj = self.report(id)
        self.access_student(obj.student_id, mentor_only=True)
        self.version(obj, data.expected_version)
        if obj.status not in ("submitted", "changes_requested") or data.report_revision != obj.current_revision:
            raise AppError(400, "INVALID_STATE", "周报版本或状态不允许审阅")
        review = self.repo.add(m.MentorReview(report_id=id, report_revision=data.report_revision, mentor_id=self.actor.id, decision=data.decision, body=data.body))
        obj.status, obj.version = data.decision, obj.version + 1
        self.db.commit()
        return {"review": {"id": review.id, "body": review.body, "decision": review.decision}, "report": self.report_data(obj)}

    def create_run(self, data: RunCreate, *, commit: bool = True):
        student = str(data.subject.student_id)
        lab = self.access_student(student)
        if data.kind == "stage_plan":
            if not data.subject.stage_id or self.stage(str(data.subject.stage_id)).student_id != student:
                raise AppError(422, "VALIDATION_ERROR", "stage_plan 需要有效 stage_id")
        if data.kind == "weekly_report":
            try:
                week = date.fromisoformat(data.input["week_start"])
            except (KeyError, TypeError, ValueError):
                raise AppError(422, "VALIDATION_ERROR", "需要 week_start 日期")
            if week.weekday() != 0:
                raise AppError(400, "INVALID_PERIOD", "week_start 必须是周一")
        obj = self.repo.add(m.AgentRun(lab_id=lab, requested_by=self.actor.id, student_id=student, kind=data.kind, subject=data.subject.model_dump(mode="json"), input=data.input))
        self.repo.add(m.OutboxEvent(event_type="agent_run.requested", payload={"schema_version": 2, "run_id": obj.id}))
        if commit:
            self.db.commit()
        return {"run_id": obj.id, "status": obj.status}

    def run(self, id: str):
        obj = self.visible(self.repo.get(m.AgentRun, id))
        return {"id": obj.id, "kind": obj.kind, "status": obj.status, "step": None, "started_at": None, "finished_at": None, "result": obj.result, "error": obj.error, "proposal_ids": [], "version": obj.version}
