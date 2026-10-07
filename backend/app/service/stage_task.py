from datetime import datetime, timezone
from uuid import UUID
from app import models as m
from app.errors import AppError, not_found
from app.schemas import EvidenceRef, StageCreate, StagePatch, StageReview, StageSubmit, TaskCreate, TaskPatch, TaskTransition
from app.service.business import BusinessService, STAGE_FIELDS, TASK_FIELDS
from app.service.common import object_data
from app.service.pagination import decode_cursor, encode_cursor
from app.time_utils import task_overdue


class StageTaskService(BusinessService):
    """Stage and task rules; controllers only translate HTTP to these operations."""

    def _scopes(self, student_id: str | None):
        if student_id:
            scopes = []
            for member in self.repo.many(m.Membership, m.Membership.user_id == student_id, m.Membership.role == "student", m.Membership.active.is_(True)):
                try:
                    self.access_student_in_lab(student_id, member.lab_id)
                    scopes.append((member.lab_id, student_id))
                except AppError:
                    pass
            if not scopes:
                raise AppError(403, "FORBIDDEN", "无权查看该学生")
            return scopes
        scopes = set()
        for member in self.repo.many(m.Membership, m.Membership.user_id == self.actor.id, m.Membership.role == "student", m.Membership.active.is_(True)):
            lab = self.repo.get(m.Lab, member.lab_id)
            if lab and lab.status == "active":
                scopes.add((member.lab_id, self.actor.id))
        for link, _ in self.repo.authorized_students(self.actor.id, limit=10000):
            scopes.add((link.lab_id, link.student_id))
        if not scopes:
            raise AppError(403, "FORBIDDEN", "无可访问的阶段或任务")
        return sorted(scopes)

    def _rule_set(self, rule_set_id: str | None, lab_id: str):
        if not rule_set_id:
            return None
        rule_set = self.repo.get(m.StageRuleSet, rule_set_id)
        if not rule_set or rule_set.lab_id != lab_id or rule_set.effective_at.replace(tzinfo=None) > m.now().replace(tzinfo=None):
            raise AppError(422, "VALIDATION_ERROR", "阶段规则不存在或尚未生效")
        return rule_set

    def _validate_evidence(self, references: list[EvidenceRef], lab_id: str):
        for ref in references:
            source = self.repo.get(m.Source, str(ref.source_id))
            if not source or source.lab_id != lab_id or source.revoked_at is not None:
                not_found()
            if source.owner_id != self.actor.id:
                member = self.repo.one(m.Membership, m.Membership.lab_id == lab_id, m.Membership.user_id == self.actor.id, m.Membership.active.is_(True))
                if not member or source.visibility == "private" or (source.visibility == "mentors" and member.role != "mentor"):
                    not_found()
            revision = self.repo.one(m.SourceRevision, m.SourceRevision.source_id == source.id, m.SourceRevision.revision == ref.source_revision)
            if not revision or revision.locator_scheme != ref.locator.kind or not revision.text_snapshot:
                raise AppError(422, "SOURCE_NOT_READY", "引用来源尚未就绪")
            evidence_text = revision.text_snapshot
            if ref.locator.kind == "record_field":
                import json
                try:
                    fields = json.loads(revision.text_snapshot)
                except (ValueError, TypeError):
                    fields = None  # Preserve legacy plain-text snapshots.
                if isinstance(fields, dict):
                    from app.service.record_sources import record_excerpt
                    evidence_text = record_excerpt(revision, ref.locator.model_dump(exclude_none=True))
            if ref.quote not in evidence_text:
                raise AppError(422, "VALIDATION_ERROR", "引用片段与来源内容不匹配")

    def stage(self, id: str, *, lock: bool = False):
        obj = self.repo.lock(m.Stage, id) if lock else self.repo.get(m.Stage, id)
        return self.visible(obj)

    def stage_data(self, stage: m.Stage):
        return object_data(stage, STAGE_FIELDS)

    def create_stage(self, data: StageCreate):
        student_id = str(data.student_id)
        lab_id = str(data.lab_id) if data.lab_id else self.access_student(student_id, mentor_only=True)
        self.access_student_in_lab(student_id, lab_id, mentor_only=True)
        self._rule_set(str(data.rule_set_id) if data.rule_set_id else None, lab_id)
        stage = self.repo.add(m.Stage(lab_id=lab_id, student_id=student_id, title=data.title, goal=data.goal, due_at=data.due_at, rule_set_id=str(data.rule_set_id) if data.rule_set_id else None))
        self.db.commit()
        return self.stage_data(stage)

    def list_stages(self, student_id: str | None, cursor: str | None, limit: int):
        cursor_at, cursor_id = decode_cursor(cursor)
        rows = self.repo.list_stages(self._scopes(student_id), cursor_at, cursor_id, limit + 1)
        page = rows[:limit]
        next_cursor = encode_cursor(page[-1].created_at, page[-1].id) if len(rows) > limit else None
        return [self.stage_data(stage) for stage in page], next_cursor

    def stage_detail(self, id: str):
        stage = self.stage(id)
        rule_set = self._rule_set(stage.rule_set_id, stage.lab_id)
        submissions = self.repo.many(m.StageSubmission, m.StageSubmission.stage_id == id, limit=10000)
        latest = max(submissions, key=lambda item: item.stage_version) if submissions else None
        return {"stage": self.stage_data(stage), "requirements": (rule_set.rules_json.get("requirements", []) if isinstance(rule_set.rules_json, dict) else []) if rule_set else [],
                "tasks": [self.task_data(task) for task in self.repo.tasks_in_stage(id)],
                "submission": {"id": latest.id, "evidence_refs": latest.evidence_refs, "submitted_at": latest.submitted_at, "review_decision": latest.review_decision, "review_comment": latest.review_comment} if latest else None}

    def patch_stage(self, id: str, data: StagePatch):
        stage = self.stage(id, lock=True)
        self.access_student_in_lab(stage.student_id, stage.lab_id, mentor_only=True)
        self.version(stage, data.expected_version)
        if stage.status == "accepted":
            raise AppError(400, "INVALID_STATE", "已验收阶段不可编辑")
        values = data.model_dump(exclude_unset=True, exclude={"expected_version"})
        if not values:
            raise AppError(422, "VALIDATION_ERROR", "没有需要修改的字段")
        for name, value in values.items():
            setattr(stage, name, value)
        stage.version += 1
        self.db.commit()
        return self.stage_data(stage)

    def submit_stage(self, id: str, data: StageSubmit, *, commit: bool = True):
        stage = self.stage(id, lock=True)
        if stage.student_id != self.actor.id:
            raise AppError(403, "FORBIDDEN", "只能提交本人阶段")
        self.version(stage, data.expected_version)
        if stage.status != "active":
            raise AppError(400, "INVALID_STATE", "阶段不可重复提交")
        self._validate_evidence(data.evidence_refs, stage.lab_id)
        stage.status = "submitted"
        stage.version += 1
        self.repo.add(m.StageSubmission(stage_id=stage.id, stage_version=stage.version, actor_id=self.actor.id, evidence_refs=[ref.model_dump(mode="json") for ref in data.evidence_refs]))
        if commit:
            self.db.commit()
        else:
            self.db.flush()
        return self.stage_data(stage)

    def review_stage(self, id: str, data: StageReview):
        stage = self.stage(id, lock=True)
        self.access_student_in_lab(stage.student_id, stage.lab_id, mentor_only=True)
        self.version(stage, data.expected_version)
        if stage.status != "submitted":
            raise AppError(400, "INVALID_STATE", "只有已提交阶段可审阅")
        submission = self.repo.one(m.StageSubmission, m.StageSubmission.stage_id == id, m.StageSubmission.stage_version == stage.version)
        if not submission:
            raise AppError(409, "INVALID_STATE", "阶段提交记录缺失")
        submission.reviewed_by = self.actor.id
        submission.review_decision = data.decision
        submission.review_comment = data.comment
        submission.reviewed_at = m.now()
        stage.status = "accepted" if data.decision == "accept" else "active"
        stage.version += 1
        self.db.commit()
        return self.stage_data(stage)

    def task(self, id: str, *, lock: bool = False):
        obj = self.repo.lock(m.Task, id) if lock else self.repo.get(m.Task, id)
        return self.visible(obj)

    def task_data(self, task: m.Task):
        data = object_data(task, TASK_FIELDS)
        dependencies = self.repo.dependency_ids(task)
        data["dependency_ids"] = dependencies
        data["is_overdue"] = task_overdue(task, m.now())
        data["blocking_reason"] = "依赖任务尚未完成" if any((dependency := self.repo.get(m.Task, item)) is None or dependency.status != "completed" for item in dependencies) else None
        return data

    def _validate_dependencies(self, task_id: str, lab_id: str, student_id: str, dependency_ids: list[str]):
        if len(dependency_ids) != len(set(dependency_ids)) or task_id in dependency_ids:
            raise AppError(409, "DEPENDENCY_CYCLE", "依赖任务重复或引用自身")
        for dependency_id in dependency_ids:
            dependency = self.repo.get(m.Task, dependency_id)
            if not dependency or dependency.lab_id != lab_id or dependency.student_id != student_id:
                raise AppError(422, "VALIDATION_ERROR", "依赖任务不存在或不属于同一学生")
        graph = {item.id: set(self.repo.dependency_ids(item)) for item in self.repo.lock_tasks_in_scope(lab_id, student_id)}
        graph[task_id] = set(dependency_ids)
        visiting, visited = set(), set()

        def visit(node: str):
            if node in visiting:
                raise AppError(409, "DEPENDENCY_CYCLE", "任务依赖不能成环")
            if node in visited:
                return
            visiting.add(node)
            for child in graph.get(node, ()):
                visit(child)
            visiting.remove(node)
            visited.add(node)

        visit(task_id)

    def create_task(self, data: TaskCreate):
        student_id = str(data.student_id)
        if data.stage_id:
            stage = self.stage(str(data.stage_id))
            if stage.student_id != student_id or (data.lab_id and stage.lab_id != str(data.lab_id)):
                raise AppError(422, "VALIDATION_ERROR", "阶段与学生或实验室不匹配")
            self.access_student_in_lab(student_id, stage.lab_id, mentor_only=True)
            if stage.status != "active":
                raise AppError(400, "INVALID_STATE", "阶段当前不可添加任务")
            lab_id = stage.lab_id
        else:
            lab_id = str(data.lab_id) if data.lab_id else self.access_student(student_id)
            self.access_student_in_lab(student_id, lab_id)
            if student_id != self.actor.id:
                self.access_student_in_lab(student_id, lab_id, mentor_only=True)
        task_id = m.uid()
        dependency_ids = [str(item) for item in data.dependency_ids]
        self._validate_dependencies(task_id, lab_id, student_id, dependency_ids)
        task = self.repo.add(m.Task(id=task_id, lab_id=lab_id, student_id=student_id, stage_id=str(data.stage_id) if data.stage_id else None,
                                    title=data.title, description=data.description, type=data.type, due_at=data.due_at, priority=data.priority,
                                    acceptance_criteria=data.acceptance_criteria, dependency_ids=dependency_ids, created_by=self.actor.id))
        self.repo.set_dependencies(task, dependency_ids)
        self.repo.add(m.TaskEvent(task_id=task.id, actor_id=self.actor.id, from_status="", to_status="todo", comment="创建任务"))
        self.db.commit()
        return self.task_data(task)

    def list_tasks(self, student_id: str | None, stage_id: str | None, status: str | None, due_before: datetime | None, cursor: str | None, limit: int):
        if status and status not in {"todo", "in_progress", "blocked", "submitted", "completed"}:
            raise AppError(422, "VALIDATION_ERROR", "任务状态无效")
        scopes = self._scopes(student_id)
        if stage_id:
            stage = self.stage(stage_id)
            if (stage.lab_id, stage.student_id) not in scopes:
                not_found()
            scopes = [(stage.lab_id, stage.student_id)]
        cursor_at, cursor_id = decode_cursor(cursor)
        rows = self.repo.list_tasks(scopes, stage_id, status, due_before, cursor_at, cursor_id, limit + 1)
        page = rows[:limit]
        next_cursor = encode_cursor(page[-1].created_at, page[-1].id) if len(rows) > limit else None
        return [self.task_data(task) for task in page], next_cursor

    def task_detail(self, id: str):
        task = self.task(id)
        data = self.task_data(task)
        events = self.repo.list_task_events(id, None, None, 10000)
        data["evidence_refs"] = next((event.evidence_refs for event in events if event.to_status == "submitted"), [])
        return data

    def patch_task(self, id: str, data: TaskPatch):
        task = self.task(id)
        self.repo.lock_tasks_in_scope(task.lab_id, task.student_id)
        self.db.refresh(task)
        self.version(task, data.expected_version)
        if task.status in ("submitted", "completed"):
            raise AppError(400, "INVALID_STATE", "已提交或完成的任务不可编辑")
        values = data.model_dump(exclude_unset=True, exclude={"expected_version"})
        if not values:
            raise AppError(422, "VALIDATION_ERROR", "没有需要修改的字段")
        if task.student_id != self.actor.id:
            self.access_student_in_lab(task.student_id, task.lab_id, mentor_only=True)
        if task.stage_id and task.student_id == self.actor.id and any(name in values for name in ("due_at", "acceptance_criteria", "dependency_ids")):
            raise AppError(403, "FORBIDDEN", "学生不能修改培养任务期限、标准或依赖")
        dependency_ids = values.pop("dependency_ids", None)
        if dependency_ids is not None:
            dependency_ids = [str(item) for item in dependency_ids]
            self._validate_dependencies(task.id, task.lab_id, task.student_id, dependency_ids)
            self.repo.set_dependencies(task, dependency_ids)
        for name, value in values.items():
            setattr(task, name, value)
        task.version += 1
        self.repo.add(m.TaskEvent(task_id=task.id, actor_id=self.actor.id, from_status=task.status, to_status=task.status, comment="编辑任务"))
        self.db.commit()
        return self.task_data(task)

    def transition_task(self, id: str, data: TaskTransition, *, commit: bool = True):
        task = self.task(id, lock=True)
        self.version(task, data.expected_version)
        if task.student_id == self.actor.id:
            if task.stage_id and data.to_status == "completed":
                raise AppError(403, "FORBIDDEN", "培养任务须由导师验收")
            if task.status == "submitted" and data.to_status == "in_progress":
                raise AppError(403, "FORBIDDEN", "只有导师可退回已提交任务")
        else:
            self.access_student_in_lab(task.student_id, task.lab_id, mentor_only=True)
            if task.status != "submitted" or data.to_status not in ("completed", "in_progress"):
                raise AppError(403, "FORBIDDEN", "导师只能验收或退回已提交任务")
        if task.student_id == self.actor.id and not task.stage_id and data.to_status == "completed" and task.status != "completed":
            pass
        else:
            allowed = {"todo": {"in_progress", "blocked"}, "in_progress": {"blocked", "submitted"}, "blocked": {"in_progress", "submitted"}, "submitted": {"completed", "in_progress"}, "completed": set()}
            if data.to_status not in allowed[task.status]:
                raise AppError(400, "INVALID_STATE", "任务状态不允许此操作")
        if data.to_status in ("submitted", "completed") and any((dependency := self.repo.get(m.Task, item)) is None or dependency.status != "completed" for item in self.repo.dependency_ids(task)):
            raise AppError(400, "INVALID_STATE", "依赖任务尚未完成")
        self._validate_evidence(data.evidence_refs, task.lab_id)
        previous = task.status
        task.status = data.to_status
        task.version += 1
        self.repo.add(m.TaskEvent(task_id=task.id, actor_id=self.actor.id, from_status=previous, to_status=task.status,
                                  evidence_refs=[ref.model_dump(mode="json") for ref in data.evidence_refs], comment=data.comment))
        if task.status == "completed":
            self.repo.add(m.OutboxEvent(event_type="task.completed", payload={"task_id": task.id, "student_id": task.student_id, "lab_id": task.lab_id}))
        if commit:
            self.db.commit()
        else:
            self.db.flush()
        return self.task_data(task)

    def task_events(self, id: str, cursor: str | None, limit: int):
        self.task(id)
        cursor_at, cursor_id = decode_cursor(cursor)
        rows = self.repo.list_task_events(id, cursor_at, cursor_id, limit + 1)
        page = rows[:limit]
        next_cursor = encode_cursor(page[-1].happened_at, page[-1].id) if len(rows) > limit else None
        return [object_data(item, ["id", "task_id", "actor_id", "from_status", "to_status", "evidence_refs", "comment", "happened_at"]) for item in page], next_cursor
