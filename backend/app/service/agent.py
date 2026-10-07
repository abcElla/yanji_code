from datetime import date, datetime, timezone
from uuid import UUID

from pydantic import ValidationError

from app import models as m
from app.errors import AppError, not_found
from app.schemas import EvidenceRef, ReportItem, RunCreate, parse_due_at
from app.service.stage_task import StageTaskService
from app.service.common import object_data
from app.service.pagination import decode_cursor, encode_cursor


class AgentService(StageTaskService):
    """Public run lifecycle and the whitelist of proposal actions."""

    def run_summary(self, run):
        data = object_data(run, ["id", "kind", "status", "step", "student_id", "created_at", "started_at", "finished_at", "version"])
        data["subject"] = {key: value for key, value in (run.subject or {}).items()
                           if key in {"student_id", "stage_id", "task_id", "paper_id"}
                           and (value is None or isinstance(value, str))}
        data["input"] = {key: value for key, value in (run.input or {}).items()
                         if (key in {"question", "week_start"} and isinstance(value, str))
                         or (key == "horizon_days" and type(value) is int)}
        return data

    def list_runs(self, student_id, kind, cursor, limit):
        scopes = self._scopes(student_id)
        at, after = decode_cursor(cursor)
        rows = self.repo.list_runs(scopes, kind, at, after, limit + 1)
        items = rows[:limit]
        return {"runs": [self.run_summary(row) for row in items],
                "next_cursor": encode_cursor(items[-1].created_at, items[-1].id) if len(rows) > limit else None}

    def create_run(self, data: RunCreate, *, commit=True):
        student = str(data.subject.student_id)
        lab = self.access_student(student)
        if data.kind == "paper_guide":
            paper = self.repo.get(m.Paper, str(data.subject.paper_id)) if data.subject.paper_id else None
            if not paper or paper.lab_id != lab or paper.revoked_at or paper.ingest_status != "ready" or (paper.owner_id != self.actor.id and paper.visibility != "lab"):
                raise AppError(422, "SOURCE_NOT_READY", "需要可访问且已解析的文献")
        if data.kind == "research_qa" and not str(data.input.get("question", "")).strip():
            raise AppError(422, "VALIDATION_ERROR", "需要 question")
        if data.kind == "risk_brief":
            days = data.input.get("horizon_days")
            if type(days) is not int or not 1 <= days <= 30:
                raise AppError(422, "VALIDATION_ERROR", "horizon_days 必须为1至30")
        return super().create_run(data, commit=commit)

    def _run(self, run_id: str, *, lock=False):
        run = self.repo.lock(m.AgentRun, run_id) if lock else self.repo.get(m.AgentRun, run_id)
        if not run:
            not_found()
        try:
            self.access_student_in_lab(run.student_id, run.lab_id)
        except AppError:
            not_found()
        return run

    def run(self, run_id: str):
        run = self._run(run_id)
        queue = None
        if run.status == "queued":
            from app.config import settings
            from app.service.worker_health import age_seconds
            seconds = age_seconds(run.created_at)
            event = self.repo.latest_run_event(run.id)
            delayed = seconds >= settings.queue_warning_seconds
            message = "排队时间较长，请检查后台消费者和Agent连接" if delayed else "任务已入队，等待后台处理"
            if event and event.message:
                message = event.message
            queue = {"waiting_seconds": seconds, "delayed": delayed, "message": message}
        return {**self.run_summary(run), "result": run.result, "error": run.error, "proposal_ids": self.repo.run_proposal_ids(run.id), "queue": queue}

    def events(self, run_id: str, after_seq: int, limit: int):
        self._run(run_id)
        rows = self.repo.run_events(run_id, after_seq, limit)
        return {"events": [{"seq": x.seq, "step": x.step, "status": x.status, "message": x.message, "created_at": x.created_at} for x in rows], "next_seq": rows[-1].seq if rows else after_seq}

    def cancel(self, run_id: str, expected: int):
        run = self._run(run_id, lock=True)
        if run.requested_by != self.actor.id:
            raise AppError(403, "FORBIDDEN", "只有发起者可取消任务")
        self.version(run, expected)
        if run.status not in {"queued", "running"}:
            raise AppError(409, "INVALID_STATE", "任务已结束")
        run.status, run.finished_at, run.version = "cancelled", m.now(), run.version + 1
        run.lease_expiry = None
        run.lease_token_hash = None
        self.repo.add(m.OutboxEvent(event_type="agent_run.cancelled", payload={"run_id": run.id}))
        self.db.commit()
        return self.run(run_id)

    def retry(self, run_id: str, *, commit=False):
        old = self._run(run_id)
        if old.requested_by != self.actor.id:
            raise AppError(403, "FORBIDDEN", "只有发起者可重试任务")
        if old.status not in {"failed", "cancelled"}:
            raise AppError(409, "INVALID_STATE", "只有失败或取消的任务可重试")
        self.access_student_in_lab(old.student_id, old.lab_id)
        # Revalidate referenced business objects before cloning the request.
        data = RunCreate.model_validate({"kind": old.kind, "subject": old.subject, "input": old.input, "client_context": {}})
        result = self.create_run(data, commit=commit)
        return {"run_id": result["run_id"], "retry_of": old.id, "status": result["status"]}

    def _proposal(self, proposal_id: str, *, lock=False):
        proposal = self.repo.lock(m.Proposal, proposal_id) if lock else self.repo.get(m.Proposal, proposal_id)
        if not proposal:
            not_found()
        run = self._run(proposal.run_id)
        if proposal.target_student_id != run.student_id:
            not_found()
        return proposal, run

    def _can_approve(self, proposal: m.Proposal, run: m.AgentRun):
        action = proposal.action_type
        if action in {"weekly_report.draft", "reading_note.draft"}:
            return self.actor.id == proposal.target_student_id
        if action in {"task.reschedule_batch", "mentor_feedback.draft"}:
            try:
                self.access_student_in_lab(run.student_id, run.lab_id, mentor_only=True)
                return True
            except AppError:
                return False
        if action == "task.create_batch":
            tasks = proposal.payload.get("tasks") if isinstance(proposal.payload, dict) else None
            if not isinstance(tasks, list) or not tasks:
                return False
            if any(isinstance(item, dict) and item.get("stage_id") for item in tasks):
                try:
                    self.access_student_in_lab(run.student_id, run.lab_id, mentor_only=True)
                    return True
                except AppError:
                    return False
            return self.actor.id == run.student_id
        return False

    def proposal_data(self, proposal):
        return {"id": proposal.id, "run_id": proposal.run_id, "action_type": proposal.action_type, "target_student_id": proposal.target_student_id, "target": proposal.target, "payload": proposal.payload, "reason": proposal.reason, "source_refs": proposal.source_refs, "base_versions": proposal.base_versions, "status": proposal.status, "version": proposal.version, "expires_at": proposal.expires_at, "execution_receipt": proposal.execution_receipt}

    def proposal_detail(self, proposal_id):
        proposal, run = self._proposal(proposal_id)
        return {"proposal": self.proposal_data(proposal), "can_approve": proposal.status == "pending" and self._before_expiry(proposal) and self._can_approve(proposal, run)}

    def proposals(self, run_id, status, student_id):
        scopes = self._scopes(student_id)
        if run_id:
            self._run(run_id)
        rows = self.repo.list_proposals(scopes, run_id, status, student_id)
        return {"proposals": [self.proposal_data(x) for x in rows]}

    def _before_expiry(self, proposal):
        expiry = proposal.expires_at
        return (expiry if expiry.tzinfo else expiry.replace(tzinfo=timezone.utc)) > m.now()

    def reject(self, proposal_id, expected, reason):
        proposal, run = self._proposal(proposal_id, lock=True)
        if not self._can_approve(proposal, run):
            raise AppError(403, "FORBIDDEN", "无权处理此建议")
        self.version(proposal, expected)
        if proposal.status != "pending" or not self._before_expiry(proposal):
            raise AppError(409, "INVALID_STATE", "建议已处理或过期")
        proposal.status, proposal.version = "rejected", proposal.version + 1
        self.repo.add(m.OutboxEvent(event_type="proposal.rejected", payload={"proposal_id": proposal.id, "reason": reason, "actor_id": self.actor.id}))
        self.db.commit()
        return self.proposal_data(proposal)

    def _uuid(self, value, field):
        try:
            return str(UUID(str(value)))
        except (ValueError, TypeError):
            raise AppError(422, "VALIDATION_ERROR", f"{field} 必须是 UUID") from None

    def _refs(self, proposal, lab_id):
        refs = list(proposal.source_refs or [])
        payload = proposal.payload or {}
        try:
            if proposal.action_type == "weekly_report.draft":
                for section in ("done_items", "issues", "next_plan", "help_needed"):
                    for item in payload.get(section, []):
                        refs.extend(item.get("source_refs", []))
            elif proposal.action_type == "reading_note.draft":
                refs.extend(payload.get("source_refs", []))
            parsed = [EvidenceRef.model_validate(x) for x in refs]
        except (ValidationError, TypeError, AttributeError, ValueError):
            raise AppError(422, "VALIDATION_ERROR", "来源引用格式无效") from None
        self._validate_evidence(parsed, lab_id)
        for ref in parsed:
            source = self.repo.get(m.Source, str(ref.source_id))
            if source.active_revision != ref.source_revision:
                raise AppError(409, "SOURCE_STALE", "来源已有新版本，请重新生成建议")
            if source.visibility == "mentors" and source.owner_id != self.actor.id:
                try:
                    self.access_student_in_lab(source.owner_id, lab_id, mentor_only=True)
                except AppError:
                    not_found()
            if source.kind == "paper":
                paper = self.repo.get(m.Paper, source.entity_id)
                if not paper or paper.revoked_at or paper.ingest_status != "ready" or (paper.owner_id != self.actor.id and paper.visibility != "lab"):
                    not_found()

    def _base_versions(self, proposal, run):
        base = proposal.base_versions
        if not isinstance(base, list) or not base:
            raise AppError(422, "VALIDATION_ERROR", "建议缺少 base_versions")
        models = {"task": m.Task, "stage": m.Stage, "weekly_report": m.WeeklyReport, "paper": m.Paper, "reading_note": m.ReadingNote, "mentor_review_draft": m.MentorReviewDraft}
        checked = set()
        for item in base:
            if not isinstance(item, dict) or item.get("type") not in models or type(item.get("version")) is not int:
                raise AppError(422, "VALIDATION_ERROR", "base_versions 格式无效")
            if item.get("id") is None:
                if item["type"] != "weekly_report" or item["version"] != 0 or proposal.action_type != "weekly_report.draft":
                    raise AppError(422, "VALIDATION_ERROR", "无效的空版本基线")
                try:
                    week = date.fromisoformat(proposal.payload["week_start"])
                except (KeyError, TypeError, ValueError):
                    raise AppError(422, "VALIDATION_ERROR", "week_start 无效") from None
                if self.repo.one(m.WeeklyReport, m.WeeklyReport.student_id == run.student_id, m.WeeklyReport.week_start == week):
                    raise AppError(409, "VERSION_CONFLICT", "周报已创建，请重新生成建议")
                checked.add(("weekly_report", None))
                continue
            object_id = self._uuid(item["id"], "base_versions.id")
            obj = self.repo.lock(models[item["type"]], object_id)
            if not obj or obj.version != item["version"]:
                raise AppError(409, "VERSION_CONFLICT", "业务对象已变化，请重新生成建议")
            owner = getattr(obj, "student_id", getattr(obj, "owner_id", None))
            shared_paper = item["type"] == "paper" and obj.visibility == "lab" and obj.lab_id == run.lab_id and obj.revoked_at is None
            if owner and owner != run.student_id and item["type"] != "mentor_review_draft" and not shared_paper:
                raise AppError(403, "FORBIDDEN", "版本基线不在目标学生范围")
            if hasattr(obj, "lab_id") and obj.lab_id != run.lab_id:
                raise AppError(403, "FORBIDDEN", "版本基线不在当前实验室")
            checked.add((item["type"], object_id))
        payload = proposal.payload
        action = proposal.action_type
        required = set()
        if action == "task.create_batch":
            rows = payload.get("tasks")
            if not isinstance(rows, list):
                raise AppError(422, "VALIDATION_ERROR", "tasks 格式无效")
            required = {("stage", self._uuid(row["stage_id"], "stage_id")) for row in rows if isinstance(row, dict) and row.get("stage_id")}
        elif action == "task.reschedule_batch":
            rows = payload.get("items")
            if not isinstance(rows, list):
                raise AppError(422, "VALIDATION_ERROR", "items 格式无效")
            required = {("task", self._uuid(row.get("task_id"), "task_id")) for row in rows if isinstance(row, dict)}
        elif action == "weekly_report.draft":
            try:
                week = date.fromisoformat(payload["week_start"])
            except (KeyError, TypeError, ValueError):
                raise AppError(422, "VALIDATION_ERROR", "week_start 无效") from None
            report = self.repo.one(m.WeeklyReport, m.WeeklyReport.student_id == run.student_id, m.WeeklyReport.week_start == week)
            required = {("weekly_report", report.id if report else None)}
        elif action == "reading_note.draft":
            required = {("paper", self._uuid(payload.get("paper_id"), "paper_id"))}
        elif action == "mentor_feedback.draft":
            required = {("weekly_report", self._uuid(payload.get("report_id"), "report_id"))}
        if not required.issubset(checked):
            raise AppError(422, "VALIDATION_ERROR", "建议缺少目标对象的版本基线")

    def approve(self, proposal_id, expected, *, commit=False):
        proposal, run = self._proposal(proposal_id, lock=True)
        if not self._can_approve(proposal, run):
            raise AppError(403, "FORBIDDEN", "无权采纳此建议")
        self.version(proposal, expected)
        if proposal.status != "pending" or not self._before_expiry(proposal) or run.status != "succeeded":
            raise AppError(409, "INVALID_STATE", "建议不可采纳")
        if not isinstance(proposal.payload, dict):
            raise AppError(422, "VALIDATION_ERROR", "建议 payload 必须是对象")
        self._refs(proposal, run.lab_id)
        self._base_versions(proposal, run)
        handlers = {"task.create_batch": self._create_tasks, "task.reschedule_batch": self._reschedule_tasks, "weekly_report.draft": self._report_draft, "reading_note.draft": self._note_draft, "mentor_feedback.draft": self._feedback_draft}
        handler = handlers.get(proposal.action_type)
        if not handler:
            raise AppError(422, "VALIDATION_ERROR", "不支持的建议动作")
        receipt = handler(proposal, run)
        proposal.status, proposal.version, proposal.execution_receipt = "applied", proposal.version + 1, receipt
        self.repo.add(m.ProposalExecution(proposal_id=proposal.id, actor_id=self.actor.id, receipt_json=receipt))
        self.repo.add(m.OutboxEvent(event_type="proposal.applied", payload={"proposal_id": proposal.id, "run_id": run.id, "actor_id": self.actor.id}))
        result = {"proposal": self.proposal_data(proposal), "execution_receipt": receipt}
        if commit:
            self.db.commit()
        return result

    def _create_tasks(self, proposal, run):
        rows = proposal.payload.get("tasks") if isinstance(proposal.payload, dict) else None
        if not isinstance(rows, list) or not 1 <= len(rows) <= 20:
            raise AppError(422, "VALIDATION_ERROR", "tasks 必须包含1至20项")
        keys, tasks = {}, []
        for row in rows:
            if not isinstance(row, dict) or not isinstance(row.get("local_key"), str) or not 1 <= len(row["local_key"]) <= 80 or row["local_key"] in keys:
                raise AppError(422, "VALIDATION_ERROR", "local_key 缺失或重复")
            title = row.get("title")
            if not isinstance(title, str) or not 1 <= len(title.strip()) <= 200 or row.get("type", "other") not in {"reading", "experiment", "writing", "other"}:
                raise AppError(422, "VALIDATION_ERROR", "任务标题或类型无效")
            stage_id = self._uuid(row["stage_id"], "stage_id") if row.get("stage_id") else None
            if stage_id:
                stage = self.repo.get(m.Stage, stage_id)
                if not stage or stage.student_id != run.student_id or stage.lab_id != run.lab_id:
                    raise AppError(422, "VALIDATION_ERROR", "阶段与目标学生不匹配")
            elif self.actor.id != run.student_id:
                raise AppError(403, "FORBIDDEN", "导师不能代学生采纳个人任务")
            try:
                due = parse_due_at(row.get("due_at"))
            except (ValueError, TypeError):
                raise AppError(422, "VALIDATION_ERROR", "due_at 无效") from None
            criteria = row.get("acceptance_criteria", [])
            if not isinstance(criteria, list) or any(not isinstance(x, str) for x in criteria):
                raise AppError(422, "VALIDATION_ERROR", "验收标准无效")
            keys[row["local_key"]] = m.uid()
            tasks.append((row, stage_id, due, criteria))
        edges = {}
        for row, _, _, _ in tasks:
            local = row.get("depends_on_local_keys", [])
            existing = row.get("existing_dependency_ids", [])
            if not isinstance(local, list) or not isinstance(existing, list) or any(x not in keys for x in local):
                raise AppError(422, "VALIDATION_ERROR", "任务依赖无效")
            edges[row["local_key"]] = local
            for item in existing:
                dep = self.repo.get(m.Task, self._uuid(item, "existing_dependency_ids"))
                if not dep or dep.student_id != run.student_id or dep.lab_id != run.lab_id:
                    raise AppError(422, "VALIDATION_ERROR", "已有依赖不在目标学生范围")
        visiting, visited = set(), set()
        def visit(key):
            if key in visiting:
                raise AppError(422, "VALIDATION_ERROR", "任务依赖存在环")
            if key in visited:
                return
            visiting.add(key)
            for dep in edges[key]:
                visit(dep)
            visiting.remove(key)
            visited.add(key)
        for key in keys:
            visit(key)
        for row, stage_id, due, criteria in tasks:
            self.repo.add(m.Task(id=keys[row["local_key"]], lab_id=run.lab_id, student_id=run.student_id, stage_id=stage_id, title=row["title"].strip(), description=str(row.get("description", "")), type=row.get("type", "other"), due_at=due, priority=2, acceptance_criteria=criteria, dependency_ids=[], origin="agent_approved", created_by=self.actor.id))
        for row, _, _, _ in tasks:
            ids = [keys[x] for x in edges[row["local_key"]]] + [self._uuid(x, "existing_dependency_ids") for x in row.get("existing_dependency_ids", [])]
            self.repo.set_dependencies(self.repo.get(m.Task, keys[row["local_key"]]), list(dict.fromkeys(ids)))
        return {"resource_type": "task", "resource_ids": list(keys.values()), "local_key_ids": keys, "status": "todo"}

    def _reschedule_tasks(self, proposal, run):
        rows = proposal.payload.get("items") if isinstance(proposal.payload, dict) else None
        if not isinstance(rows, list) or not 1 <= len(rows) <= 20:
            raise AppError(422, "VALIDATION_ERROR", "items 必须包含1至20项")
        ids = []
        for row in rows:
            if not isinstance(row, dict):
                raise AppError(422, "VALIDATION_ERROR", "调整项无效")
            task = self.repo.lock(m.Task, self._uuid(row.get("task_id"), "task_id"))
            if not task or task.student_id != run.student_id or task.lab_id != run.lab_id or task.id in ids:
                raise AppError(422, "VALIDATION_ERROR", "任务不在当前范围或重复")
            if task.status == "completed":
                raise AppError(409, "INVALID_STATE", "已完成任务不能改期")
            try:
                due = parse_due_at(row.get("new_due_at"))
            except (ValueError, TypeError):
                raise AppError(422, "VALIDATION_ERROR", "new_due_at 无效") from None
            if due is None:
                raise AppError(422, "VALIDATION_ERROR", "new_due_at 必填")
            task.due_at, task.version = due, task.version + 1
            self.repo.add(m.TaskEvent(task_id=task.id, actor_id=self.actor.id, from_status=task.status, to_status=task.status, evidence_refs=[], comment=str(row.get("reason", "AI建议调整期限"))[:5000]))
            ids.append(task.id)
        return {"resource_type": "task", "resource_ids": ids, "status": "rescheduled"}

    def _report_draft(self, proposal, run):
        payload = proposal.payload
        try:
            week = date.fromisoformat(payload["week_start"])
            fields = {key: [ReportItem.model_validate(x).model_dump(mode="json") for x in payload[key]] for key in ("done_items", "issues", "next_plan", "help_needed")}
        except (KeyError, TypeError, ValueError, ValidationError):
            raise AppError(422, "VALIDATION_ERROR", "周报草稿内容无效") from None
        if week.weekday() != 0:
            raise AppError(422, "VALIDATION_ERROR", "week_start 必须是周一")
        report = self.repo.one(m.WeeklyReport, m.WeeklyReport.student_id == run.student_id, m.WeeklyReport.week_start == week)
        if report and report.status != "draft":
            raise AppError(409, "INVALID_STATE", "周报已提交")
        if report:
            report.current_revision += 1
            report.version += 1
        else:
            report = self.repo.add(m.WeeklyReport(lab_id=run.lab_id, student_id=run.student_id, week_start=week, status="draft", current_revision=1, version=1))
        for key, value in fields.items():
            setattr(report, key, value)
        self.repo.add(m.ReportRevision(report_id=report.id, revision=report.current_revision, content=fields))
        return {"resource_type": "weekly_report", "resource_ids": [report.id], "status": "draft"}

    def _note_draft(self, proposal, run):
        payload = proposal.payload
        paper = self.repo.get(m.Paper, self._uuid(payload.get("paper_id"), "paper_id"))
        if not paper or paper.revoked_at or paper.lab_id != run.lab_id or paper.ingest_status != "ready" or (paper.owner_id != self.actor.id and paper.visibility != "lab"):
            raise AppError(422, "SOURCE_NOT_READY", "文献不可访问或未解析")
        task_id = self._uuid(payload["task_id"], "task_id") if payload.get("task_id") else None
        if task_id:
            task = self.repo.get(m.Task, task_id)
            if not task or task.student_id != run.student_id or task.lab_id != run.lab_id:
                raise AppError(422, "VALIDATION_ERROR", "任务不在目标学生范围")
        claims, questions = payload.get("claims"), payload.get("questions")
        if not isinstance(claims, list) or not isinstance(questions, list) or any(not isinstance(x, str) for x in claims + questions):
            raise AppError(422, "VALIDATION_ERROR", "笔记内容无效")
        note = self.repo.add(m.ReadingNote(lab_id=run.lab_id, owner_id=run.student_id, paper_id=paper.id, task_id=task_id, status="draft", current_revision=1, version=1))
        self.repo.add(m.ReadingNoteRevision(note_id=note.id, revision=1, claims=claims, questions=questions, source_refs=payload.get("source_refs", [])))
        return {"resource_type": "reading_note", "resource_ids": [note.id], "status": "draft"}

    def _feedback_draft(self, proposal, run):
        payload = proposal.payload
        report = self.repo.get(m.WeeklyReport, self._uuid(payload.get("report_id"), "report_id"))
        revision = payload.get("report_revision")
        body = payload.get("body")
        if not report or report.lab_id != run.lab_id or report.student_id != run.student_id or type(revision) is not int or revision != report.current_revision or report.status not in {"submitted", "changes_requested"} or not isinstance(body, str) or not body.strip():
            raise AppError(422, "VALIDATION_ERROR", "导师反馈目标或内容无效")
        draft = self.repo.one(m.MentorReviewDraft, m.MentorReviewDraft.report_id == report.id, m.MentorReviewDraft.report_revision == revision, m.MentorReviewDraft.mentor_id == self.actor.id)
        if draft:
            draft.body, draft.version = body.strip(), draft.version + 1
        else:
            draft = self.repo.add(m.MentorReviewDraft(lab_id=run.lab_id, report_id=report.id, report_revision=revision, mentor_id=self.actor.id, body=body.strip(), version=1))
        return {"resource_type": "mentor_review_draft", "resource_ids": [draft.id], "status": "draft"}
