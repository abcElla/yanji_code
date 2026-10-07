import hashlib
import hmac
import json
import secrets
from datetime import date, datetime, time, timedelta, timezone

from sqlalchemy.exc import IntegrityError

from app import models as m
from app.errors import AppError, not_found
from app.internal_schemas import EventIn, FailIn, FinalizeIn, SearchIn
from app.mapper.repository import Mapper
from app.service.agent import AgentService
from app.service.file_source import FileSourceService
from app.time_utils import context_times, utc_iso, utc_datetime
from app.service.lexical_search import query_terms, lexical_score


def naive_utc(value):
    return utc_datetime(value).replace(tzinfo=None) if value is not None else None


class InternalAgentService:
    LEASE_SECONDS = 90

    def __init__(self, db):
        self.db = db
        self.repo = Mapper(db)

    def _run(self, run_id, *, lock=False):
        run = self.repo.lock(m.AgentRun, run_id) if lock else self.repo.get(m.AgentRun, run_id)
        if not run:
            not_found()
        return run

    def _scope(self, run):
        requester = self.repo.get(m.User, run.requested_by)
        if not requester or requester.status != "active":
            raise AppError(403, "SCOPE_REVOKED", "原请求者已失去访问权")
        try:
            AgentService(self.db, requester).access_student_in_lab(run.student_id, run.lab_id)
        except AppError:
            raise AppError(403, "SCOPE_REVOKED", "运行授权范围已失效") from None
        return requester

    def _lease(self, run, attempt, token, *, terminal_replay=False):
        if not token or len(token) > 200 or run.attempt != attempt or not run.lease_token_hash or not hmac.compare_digest(hashlib.sha256(token.encode()).hexdigest(), run.lease_token_hash):
            raise AppError(409, "LEASE_INVALID", "运行租约无效")
        if terminal_replay and run.status in {"succeeded", "failed"}:
            return
        if run.status != "running" or not run.lease_expiry or naive_utc(run.lease_expiry) <= naive_utc(m.now()):
            raise AppError(409, "LEASE_EXPIRED", "运行租约已过期或任务已结束")

    def claim(self, run_id, worker_id):
        run = self._run(run_id, lock=True)
        self._scope(run)
        if run.status in {"succeeded", "failed", "cancelled"}:
            return {"run_id": run.id, "status": run.status, "attempt": run.attempt}
        if run.status == "running" and run.lease_expiry and naive_utc(run.lease_expiry) > naive_utc(m.now()):
            raise AppError(409, "RUN_BUSY", "运行正在由其他 Worker 处理")
        token = secrets.token_urlsafe(32)
        run.attempt += 1
        run.status = "running"
        run.step = "claimed"
        run.started_at = run.started_at or m.now()
        run.lease_expiry = m.now() + timedelta(seconds=self.LEASE_SECONDS)
        run.lease_token_hash = hashlib.sha256(token.encode()).hexdigest()
        run.version += 1
        self.repo.add(m.AgentRunEvent(run_id=run.id, attempt=run.attempt, event_key=f"claim:{run.attempt}", seq=self.repo.next_run_event_seq(run.id), step="claimed", status="running", message=None))
        self.db.commit()
        return {"run_id": run.id, "status": run.status, "attempt": run.attempt, "lease_token": token, "lease_expires_at": run.lease_expiry, "worker_id": worker_id}

    def heartbeat(self, run_id, attempt, token):
        run = self._run(run_id, lock=True)
        self._scope(run)
        self._lease(run, attempt, token)
        run.lease_expiry = m.now() + timedelta(seconds=self.LEASE_SECONDS)
        self.db.commit()
        return {"run_id": run.id, "attempt": run.attempt, "lease_expires_at": run.lease_expiry}

    def _visible_source(self, run, requester, source):
        if not source or source.lab_id != run.lab_id or source.revoked_at:
            return False
        if not FileSourceService(self.db, requester)._can_see(source.lab_id, source.owner_id, source.visibility):
            return False
        if source.kind == "paper":
            paper = self.repo.get(m.Paper, source.entity_id)
            return bool(paper and paper.lab_id == run.lab_id and paper.owner_id == source.owner_id and not paper.revoked_at and paper.ingest_status == "ready" and (paper.owner_id == requester.id or paper.visibility == "lab"))
        if source.kind == "experiment":
            obj = self.repo.get(m.Experiment, source.entity_id)
            rev = self.repo.one(m.ExperimentRevision, m.ExperimentRevision.experiment_id == obj.id,
                                m.ExperimentRevision.revision == obj.current_revision) if obj else None
            return bool(obj and obj.lab_id == run.lab_id and obj.owner_id == source.owner_id == run.student_id
                        and obj.status == "confirmed" and rev and self._record_matches(source, rev, "experiment")
                        and (requester.id == obj.owner_id or obj.visibility in {"lab", "mentors"}))
        if source.kind in {"note", "reading_note"}:
            obj = self.repo.get(m.ReadingNote, source.entity_id)
            rev = self.repo.one(m.ReadingNoteRevision, m.ReadingNoteRevision.note_id == obj.id,
                                m.ReadingNoteRevision.revision == obj.current_revision) if obj else None
            return bool(obj and obj.lab_id == run.lab_id and obj.owner_id == source.owner_id == run.student_id
                        and obj.status == "confirmed" and rev and self._record_matches(source, rev, "note"))
        if source.kind == "rule":
            rule = self.repo.get(m.StageRuleSet, source.entity_id)
            revision = self.repo.one(m.SourceRevision, m.SourceRevision.source_id == source.id,
                                     m.SourceRevision.revision == source.active_revision)
            if not rule or rule.lab_id != run.lab_id or rule.revision != source.active_revision or not revision:
                return False
            approver = self.repo.get(m.User, rule.approved_by)
            member = self.repo.one(m.Membership, m.Membership.lab_id == run.lab_id,
                                   m.Membership.user_id == rule.approved_by, m.Membership.role == "mentor", m.Membership.active.is_(True))
            try:
                matches = json.loads(revision.text_snapshot or "") == rule.rules_json
            except ValueError:
                matches = False
            return bool(approver and approver.status == "active" and member and source.owner_id == rule.approved_by
                        and naive_utc(rule.effective_at) <= naive_utc(m.now()) and matches)
        return False

    def _record_matches(self, source, revision, kind):
        """Source revision numbers may differ from record revisions after old migrations."""
        stored = self.repo.one(m.SourceRevision, m.SourceRevision.source_id == source.id,
                               m.SourceRevision.revision == source.active_revision)
        if not stored:
            return False
        expected = ({"purpose": revision.purpose, "parameters": revision.parameters_json, "steps": revision.steps_json,
                     "results": revision.results_text, "reflection": revision.reflection, "file_ids": revision.file_ids}
                    if kind == "experiment" else {"claims": revision.claims, "questions": revision.questions,
                                                   "source_refs": revision.source_refs})
        try:
            return json.loads(stored.text_snapshot or "") == expected
        except ValueError:
            return False

    def _snapshot(self, run, requester):
        existing = self.repo.get(m.ContextSnapshot, run.snapshot_id) if run.snapshot_id else None
        if existing:
            saved_context = existing.authorized_scope["context"]
            subject_stage = (run.subject or {}).get("stage_id")
            if subject_stage:
                current_stage = self.repo.get(m.Stage, subject_stage)
                saved_stage = saved_context.get("stage") or {}
                if not current_stage or current_stage.lab_id != run.lab_id or current_stage.student_id != run.student_id or current_stage.version != saved_stage.get("version"):
                    raise AppError(409, "CONTEXT_STALE", "阶段版本已变化，请重新运行")
                current_rule = self.repo.get(m.StageRuleSet, current_stage.rule_set_id) if current_stage.rule_set_id else None
                if ((current_rule.revision if current_rule else None) != saved_context.get("stage_rule_revision")
                        or (current_rule.rules_json if current_rule else None) != saved_context.get("stage_rules")):
                    raise AppError(409, "CONTEXT_STALE", "阶段规则已变化，请重新运行")
            for item in existing.source_versions:
                source = self.repo.get(m.Source, item["source_id"])
                if not self._visible_source(run, requester, source) or source.active_revision != item["revision"]:
                    raise AppError(409, "SOURCE_STALE", "上下文来源已变化，请重新运行")
            return context_times(saved_context)
        tasks = self.repo.run_tasks(run.lab_id, run.student_id)
        stage_id = run.subject.get("stage_id") if isinstance(run.subject, dict) else None
        if stage_id:
            tasks = [task for task in tasks if task.stage_id == stage_id]
        task_data = [{"id": x.id, "stage_id": x.stage_id, "title": x.title, "description": x.description, "status": x.status, "due_at": utc_iso(x.due_at), "version": x.version} for x in tasks]
        period = None
        week = None
        if run.kind == "weekly_report":
            try:
                week = date.fromisoformat(run.input["week_start"])
                if week.weekday() != 0:
                    raise ValueError("week_start must be Monday")
            except (KeyError, TypeError, ValueError):
                raise AppError(422, "VALIDATION_ERROR", "运行周报日期必须为周一") from None
            start = datetime.combine(week, time.min, tzinfo=timezone(timedelta(hours=8))).astimezone(timezone.utc)
            period = (start.replace(tzinfo=None), (start + timedelta(days=7)).replace(tzinfo=None))
        sources = [x for x in self.repo.run_sources(run.lab_id) if self._visible_source(run, requester, x)]
        if stage_id:
            sources = [x for x in sources if self._stage_source(x, stage_id, run)]
        # Preserve record mappings even when the lab has many paper sources.
        sources.sort(key=lambda x: (x.owner_id != run.student_id or x.kind not in {"experiment", "note", "reading_note"}, x.id))
        record_sources = {(x.kind, x.entity_id): x for x in sources}
        def metadata(item, rev, kinds):
            source = next((record_sources[(kind, item.id)] for kind in kinds if (kind, item.id) in record_sources), None)
            if source is None:
                return None
            source_revision = self.repo.one(m.SourceRevision, m.SourceRevision.source_id == source.id,
                                            m.SourceRevision.revision == source.active_revision)
            if source_revision is None:
                return None
            confirmed = rev.confirmed_at
            if confirmed and confirmed.tzinfo is None:
                confirmed = confirmed.replace(tzinfo=timezone.utc)
            return {"confirmed_at": confirmed.isoformat() if confirmed else None,
                    "source_id": source.id, "source_revision": source_revision.revision}
        experiments = []
        for item in self.repo.run_experiments(run.lab_id, run.student_id, period):
            if stage_id and item.task_id not in {task.id for task in tasks}:
                continue
            if requester.id != run.student_id and item.visibility not in {"lab", "mentors"}:
                continue
            rev = self.repo.one(m.ExperimentRevision, m.ExperimentRevision.experiment_id == item.id, m.ExperimentRevision.revision == item.current_revision)
            info = metadata(item, rev, ("experiment",)) if rev else None
            if info:
                experiments.append({"id": item.id, "revision": item.current_revision, "purpose": rev.purpose, "parameters": rev.parameters_json, "steps": rev.steps_json, "results": rev.results_text, "version": item.version, **info})
        notes = []
        for item in self.repo.run_notes(run.lab_id, run.student_id, period):
            if stage_id and item.task_id not in {task.id for task in tasks}:
                continue
            if requester.id != run.student_id:
                source = self.repo.one(m.Source, m.Source.kind.in_(["note", "reading_note"]), m.Source.entity_id == item.id, m.Source.revoked_at.is_(None))
                if not self._visible_source(run, requester, source):
                    continue
            rev = self.repo.one(m.ReadingNoteRevision, m.ReadingNoteRevision.note_id == item.id, m.ReadingNoteRevision.revision == item.current_revision)
            info = metadata(item, rev, ("note", "reading_note")) if rev else None
            if info:
                notes.append({"id": item.id, "paper_id": item.paper_id, "revision": item.current_revision, "claims": rev.claims, "questions": rev.questions, "version": item.version, **info})
        required_sources = {x["source_id"] for x in experiments + notes}
        if period:
            sources = [x for x in sources if x.kind not in {"experiment", "note", "reading_note"} or x.id in required_sources]
        sources.sort(key=lambda x: (x.id not in required_sources and x.kind != "rule", x.id))
        sources = sources[:200]
        pinned_ids = {source.id for source in sources}
        experiments = [item for item in experiments if item["source_id"] in pinned_ids]
        notes = [item for item in notes if item["source_id"] in pinned_ids]
        source_versions = [{"source_id": x.id, "revision": x.active_revision} for x in sources]
        report = None
        if run.kind == "weekly_report":
            report = self.repo.one(m.WeeklyReport, m.WeeklyReport.student_id == run.student_id, m.WeeklyReport.week_start == week)
        stage = self.repo.get(m.Stage, stage_id) if stage_id else None
        if stage_id and (not stage or stage.lab_id != run.lab_id or stage.student_id != run.student_id):
            raise AppError(409, "CONTEXT_STALE", "运行阶段已失效")
        context = {"schema_version": 2, "snapshot_id": m.uid(), "run_id": run.id, "requested_by": run.requested_by, "student_id": run.student_id, "lab_id": run.lab_id, "kind": run.kind, "subject": run.subject, "input": run.input, "allowed_actions": ["task.create_batch", "task.reschedule_batch", "weekly_report.draft", "reading_note.draft", "mentor_feedback.draft"], "stage_rule_revision": None, "tasks": task_data, "confirmed_experiments": experiments, "confirmed_notes": notes, "existing_report_version": report.version if report else 0, "source_versions": source_versions, "business_versions": [{"type": "task", "id": x.id, "version": x.version} for x in tasks] + ([{"type": "stage", "id": stage.id, "version": stage.version}] if stage else []) + ([{"type": "weekly_report", "id": report.id, "version": report.version}] if report else []), "limits": {"search_top_k": 10, "max_proposals": 20}}
        context["allowed_actions"] = {"stage_plan": ["task.create_batch", "task.reschedule_batch"], "paper_guide": ["reading_note.draft"], "weekly_report": ["weekly_report.draft"], "research_qa": [], "risk_brief": ["task.reschedule_batch", "mentor_feedback.draft"]}.get(run.kind, [])
        context["stage"] = {"id": stage.id, "title": stage.title, "goal": stage.goal, "due_at": utc_iso(stage.due_at), "status": stage.status, "version": stage.version} if stage else None
        context["stage_rules"] = None
        context["stage_rule_source"] = None
        paper_id = run.subject.get("paper_id") if isinstance(run.subject, dict) else None
        context["paper"] = None
        if paper_id:
            paper = self.repo.get(m.Paper, paper_id)
            if not paper or paper.lab_id != run.lab_id or paper.revoked_at or paper.ingest_status != "ready" or (paper.owner_id != requester.id and paper.visibility != "lab"):
                raise AppError(409, "CONTEXT_STALE", "运行文献已失效")
            context["paper"] = {"id": paper.id, "title": paper.title, "authors": paper.authors, "publication_year": paper.publication_year, "doi": paper.doi, "source_id": paper.source_id, "version": paper.version}
        if stage and stage.rule_set_id:
            rule = self.repo.get(m.StageRuleSet, stage.rule_set_id)
            if not rule or rule.lab_id != run.lab_id or naive_utc(rule.effective_at) > naive_utc(m.now()):
                raise AppError(409, "CONTEXT_STALE", "阶段规则不存在或尚未生效")
            context["stage_rule_revision"] = rule.revision
            context["stage_rules"] = rule.rules_json
            rule_source = next((source for source in sources if source.kind == "rule" and source.entity_id == rule.id), None)
            fields = sorted(key for key in rule.rules_json if isinstance(key, str) and 1 <= len(key) <= 100) if isinstance(rule.rules_json, dict) else []
            field = "requirements" if "requirements" in fields else (fields[0] if fields else None)
            if rule_source and field:
                context["stage_rule_source"] = {"source_id": rule_source.id, "source_revision": rule_source.active_revision,
                                                "locator": {"kind": "record_field", "field": field}}
        snapshot = m.ContextSnapshot(id=context["snapshot_id"], run_id=run.id, authorized_scope={"lab_id": run.lab_id, "student_id": run.student_id, "requested_by": run.requested_by, "context": context}, source_versions=source_versions, business_versions=context["business_versions"])
        self.repo.add(snapshot)
        run.snapshot_id = snapshot.id
        self.db.commit()
        return context

    def context(self, run_id, attempt, token):
        run = self._run(run_id, lock=True)
        requester = self._scope(run)
        self._lease(run, attempt, token)
        return self._snapshot(run, requester)

    def _source_in_snapshot(self, run, context, source_id, revision=None):
        pinned = next((item for item in context["source_versions"] if item["source_id"] == source_id), None)
        if not pinned:
            not_found()
        if revision is not None and revision != pinned["revision"]:
            not_found()
        source = self.repo.get(m.Source, source_id)
        requester = self._scope(run)
        if not self._visible_source(run, requester, source) or source.active_revision != pinned["revision"]:
            raise AppError(409, "SOURCE_STALE", "来源权限或版本已变化")
        return source, pinned["revision"]

    def _stage_source(self, source, stage_id, run):
        if source.kind == "rule":
            stage = self.repo.get(m.Stage, stage_id)
            return bool(stage and source.entity_id == stage.rule_set_id)
        if source.kind == "experiment":
            obj = self.repo.get(m.Experiment, source.entity_id)
            task = self.repo.get(m.Task, obj.task_id) if obj and obj.task_id else None
            return bool(task and task.stage_id == stage_id and task.student_id == run.student_id)
        if source.kind in {"note", "reading_note"}:
            obj = self.repo.get(m.ReadingNote, source.entity_id)
            task = self.repo.get(m.Task, obj.task_id) if obj and obj.task_id else None
            return bool(task and task.stage_id == stage_id and task.student_id == run.student_id)
        if source.kind == "paper":
            notes = self.repo.many(m.ReadingNote, m.ReadingNote.paper_id == source.entity_id, m.ReadingNote.owner_id == run.student_id, m.ReadingNote.status == "confirmed", limit=100)
            return any(self.repo.get(m.Task, x.task_id) and self.repo.get(m.Task, x.task_id).stage_id == stage_id for x in notes if x.task_id)
        return False

    def search(self, run_id, attempt, token, body: SearchIn):
        run = self._run(run_id, lock=True)
        requester = self._scope(run)
        self._lease(run, attempt, token)
        context = self._snapshot(run, requester)
        subject_stage = run.subject.get("stage_id") if isinstance(run.subject, dict) else None
        stage_id = str(body.stage_id) if body.stage_id else subject_stage
        if subject_stage and stage_id != subject_stage:
            raise AppError(403, "FORBIDDEN", "阶段不在当前运行主题内")
        if stage_id:
            stage = self.repo.get(m.Stage, stage_id)
            if not stage or stage.lab_id != run.lab_id or stage.student_id != run.student_id:
                raise AppError(403, "FORBIDDEN", "阶段不在当前运行范围")
        visible = []
        for item in context["source_versions"]:
            source, revision = self._source_in_snapshot(run, context, item["source_id"], item["revision"])
            if body.source_kinds and source.kind not in body.source_kinds:
                continue
            if stage_id and not self._stage_source(source, stage_id, run):
                continue
            visible.append((source.id, revision))
        terms = query_terms(body.query)
        candidates = []
        for chunk in self.repo.run_chunks(visible):
            score = lexical_score(chunk.text, terms)
            if score:
                candidates.append((score, chunk))
        candidates.sort(key=lambda pair: (-pair[0], pair[1].source_id, pair[1].chunk_id))
        return {"chunks": [{"source_id": x.source_id, "source_revision": x.source_revision, "chunk_id": x.chunk_id, "text": x.text[:3000], "locator": x.locator, "score": score} for score, x in candidates[:body.top_k]], "retrieval_mode": "lexical"}

    def source(self, run_id, attempt, token, source_id, revision, locator):
        run = self._run(run_id, lock=True)
        requester = self._scope(run)
        self._lease(run, attempt, token)
        context = self._snapshot(run, requester)
        source, number = self._source_in_snapshot(run, context, source_id, revision)
        item = self.repo.one(m.SourceRevision, m.SourceRevision.source_id == source.id, m.SourceRevision.revision == number)
        if not item:
            not_found()
        snippet = (item.text_snapshot or "")[:3000]
        if locator and item.locator_scheme == "record_field":
            from app.service.record_sources import record_excerpt
            snippet = record_excerpt(item, locator)[:3000]
        elif locator:
            matches = [x for x in self.repo.run_chunks([(source.id, number)]) if x.locator == locator]
            if not matches:
                not_found()
            snippet = matches[0].text[:3000]
        title = source.kind
        if source.kind == "paper":
            paper = self.repo.get(m.Paper, source.entity_id)
            title = paper.title if paper else source.kind
        return {"source_id": source.id, "source_revision": number, "title": title, "kind": source.kind, "excerpt": snippet, "locator": locator, "file_id": item.file_id, "content_hash": item.content_hash}

    def event(self, run_id, token, body: EventIn):
        run = self._run(run_id, lock=True)
        self._scope(run)
        self._lease(run, body.attempt, token)
        existing = self.repo.one(m.AgentRunEvent, m.AgentRunEvent.run_id == run.id, m.AgentRunEvent.attempt == body.attempt, m.AgentRunEvent.event_key == body.event_key)
        if existing:
            if (existing.step, existing.status, existing.message) != (body.step, body.status, body.message):
                raise AppError(409, "IDEMPOTENCY_CONFLICT", "同一 event_key 对应不同内容")
            return {"seq": existing.seq, "run_id": run.id}
        event = self.repo.add(m.AgentRunEvent(run_id=run.id, attempt=body.attempt, event_key=body.event_key, seq=self.repo.next_run_event_seq(run.id), step=body.step, status=body.status, message=body.message))
        run.step = body.step
        self.db.commit()
        return {"seq": event.seq, "run_id": run.id}

    def _receipt(self, run, operation, attempt):
        return self.repo.one(m.IdempotencyRecord, m.IdempotencyRecord.actor_id == run.requested_by, m.IdempotencyRecord.method == "INTERNAL", m.IdempotencyRecord.path == f"/internal/v1/runs/{run.id}/{operation}", m.IdempotencyRecord.key == str(attempt))

    def _save_receipt(self, run, operation, attempt, digest, response):
        self.repo.add(m.IdempotencyRecord(actor_id=run.requested_by, method="INTERNAL", path=f"/internal/v1/runs/{run.id}/{operation}", key=str(attempt), body_hash=digest, response=response, expires_at=m.now() + timedelta(days=7)))

    def _hash_body(self, body):
        return hashlib.sha256(json.dumps(body.model_dump(mode="json"), ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()).hexdigest()

    def _validate_refs(self, run, context, requester, refs):
        service = AgentService(self.db, requester)
        service._validate_evidence(refs, run.lab_id)
        for ref in refs:
            self._source_in_snapshot(run, context, str(ref.source_id), ref.source_revision)

    def _draft_refs(self, draft):
        refs = list(draft.source_refs)
        payload = draft.payload
        nested = []
        from app.schemas import EvidenceRef
        from pydantic import ValidationError
        try:
            if draft.action_type == "weekly_report.draft":
                for section in ("done_items", "issues", "next_plan", "help_needed"):
                    for item in payload.get(section, []):
                        nested.extend(item.get("source_refs", []))
            elif draft.action_type == "reading_note.draft":
                nested.extend(payload.get("source_refs", []))
            refs.extend(EvidenceRef.model_validate(item) for item in nested)
        except (ValidationError, TypeError, AttributeError, ValueError):
            raise AppError(422, "VALIDATION_ERROR", "建议来源引用格式无效") from None
        return refs

    def finalize(self, run_id, token, body: FinalizeIn):
        run = self._run(run_id, lock=True)
        requester = self._scope(run)
        digest = self._hash_body(body)
        prior = self._receipt(run, "finalize", body.attempt)
        if prior:
            self._lease(run, body.attempt, token, terminal_replay=True)
            if prior.body_hash != digest:
                raise AppError(409, "IDEMPOTENCY_CONFLICT", "同一 attempt 对应不同结果")
            return prior.response
        self._lease(run, body.attempt, token)
        if not run.snapshot_id:
            raise AppError(409, "CONTEXT_REQUIRED", "必须先获取运行上下文")
        context = self._snapshot(run, requester)
        if body.result.outcome != "ok" and body.proposal_drafts:
            raise AppError(422, "VALIDATION_ERROR", "资料不足时不能产生待执行建议")
        refs = [ref for claim in body.result.claims for ref in claim.source_refs]
        self._validate_refs(run, context, requester, refs)
        proposal_ids = []
        service = AgentService(self.db, requester)
        for draft in body.proposal_drafts:
            if draft.action_type not in context["allowed_actions"]:
                raise AppError(422, "VALIDATION_ERROR", "当前运行类型不允许此建议动作")
            if str(draft.target_student_id) != run.student_id or draft.expires_at.astimezone(timezone.utc) <= m.now():
                raise AppError(422, "VALIDATION_ERROR", "建议目标或有效期无效")
            data = draft.model_dump(mode="json")
            proposal = m.Proposal(run_id=run.id, target_student_id=run.student_id, action_type=draft.action_type, target=data["target"], payload=data["payload"], reason=draft.reason, source_refs=data["source_refs"], base_versions=data["base_versions"], expires_at=draft.expires_at, status="pending", version=1)
            self._validate_refs(run, context, requester, self._draft_refs(draft))
            service._refs(proposal, run.lab_id)
            service._base_versions(proposal, run)
            self.repo.add(proposal)
            proposal_ids.append(proposal.id)
        result = body.result.model_dump(mode="json")
        result["proposal_ids"] = proposal_ids
        run.result = result
        run.error = None
        run.status = "succeeded"
        run.step = "completed"
        run.finished_at = m.now()
        run.lease_expiry = None
        run.version += 1
        self.repo.add(m.AgentRunEvent(run_id=run.id, attempt=run.attempt, event_key=f"finalize:{run.attempt}", seq=self.repo.next_run_event_seq(run.id), step="completed", status="completed", message=None))
        response = {"run_id": run.id, "status": run.status, "proposal_ids": proposal_ids, "version": run.version}
        self._save_receipt(run, "finalize", body.attempt, digest, response)
        try:
            self.db.commit()
        except IntegrityError:
            self.db.rollback()
            raise AppError(409, "VERSION_CONFLICT", "运行结果发生并发冲突") from None
        return response

    def fail(self, run_id, token, body: FailIn):
        run = self._run(run_id, lock=True)
        self._scope(run)
        digest = self._hash_body(body)
        prior = self._receipt(run, "fail", body.attempt)
        if prior:
            self._lease(run, body.attempt, token, terminal_replay=True)
            if prior.body_hash != digest:
                raise AppError(409, "IDEMPOTENCY_CONFLICT", "同一 attempt 对应不同失败内容")
            return prior.response
        self._lease(run, body.attempt, token)
        run.status = "failed"
        run.error = {"code": body.code, "message": body.message, "retryable": body.retryable}
        run.step = "failed"
        run.finished_at = m.now()
        run.lease_expiry = None
        run.version += 1
        self.repo.add(m.AgentRunEvent(run_id=run.id, attempt=run.attempt, event_key=f"fail:{run.attempt}", seq=self.repo.next_run_event_seq(run.id), step="failed", status="failed", message=body.message))
        response = {"run_id": run.id, "status": run.status, "error": run.error, "version": run.version}
        self._save_receipt(run, "fail", body.attempt, digest, response)
        self.db.commit()
        return response
