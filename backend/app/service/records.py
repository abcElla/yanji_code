import hashlib
import json
from datetime import date

from app import models as m
from app.errors import AppError, not_found
from app.schemas import EvidenceRef
from app.service.common import object_data
from app.service.pagination import decode_cursor, encode_cursor
from app.service.stage_task import StageTaskService
from app.service.record_sources import ensure_record_chunks


class RecordService(StageTaskService):
    """Experiments, reading notes, weekly reports, and mentor review drafts."""

    def _student_lab(self):
        rows = self.repo.many(m.Membership, m.Membership.user_id == self.actor.id, m.Membership.role == "student", m.Membership.active.is_(True))
        for row in rows:
            lab = self.repo.get(m.Lab, row.lab_id)
            if lab and lab.status == "active":
                return row.lab_id
        raise AppError(403, "FORBIDDEN", "只有有效学生成员可执行此操作")

    def _task_for_owner(self, task_id, lab_id):
        if not task_id:
            return None
        task = self.repo.get(m.Task, task_id)
        if not task or task.lab_id != lab_id or task.student_id != self.actor.id:
            raise AppError(422, "VALIDATION_ERROR", "任务不在本人范围")
        return task

    def _files(self, file_ids, lab_id):
        ids = [str(x) for x in file_ids]
        if len(ids) != len(set(ids)):
            raise AppError(422, "VALIDATION_ERROR", "file_ids 不能重复")
        for file_id in ids:
            file = self.repo.get(m.File, file_id)
            if not file or file.lab_id != lab_id or file.owner_id != self.actor.id or file.purpose != "experiment" or file.upload_status != "uploaded":
                raise AppError(422, "VALIDATION_ERROR", "实验附件无效")
        return ids

    def _refs(self, refs, lab_id):
        parsed = [x if isinstance(x, EvidenceRef) else EvidenceRef.model_validate(x) for x in refs]
        self._validate_evidence(parsed, lab_id)
        return [x.model_dump(mode="json") for x in parsed]

    def experiment(self, experiment_id, *, editing=False):
        obj = self.repo.lock(m.Experiment, experiment_id) if editing else self.repo.get(m.Experiment, experiment_id)
        if not obj:
            not_found()
        try:
            self.access_student_in_lab(obj.owner_id, obj.lab_id)
        except AppError:
            not_found()
        if obj.owner_id != self.actor.id:
            if editing or obj.status != "confirmed" or obj.visibility not in {"lab", "mentors"}:
                not_found()
            try:
                self.access_student_in_lab(obj.owner_id, obj.lab_id, mentor_only=True)
            except AppError:
                not_found()
        return obj

    def list_experiments(self, student_id, task_id, cursor, limit):
        scopes = self._scopes(student_id)
        if task_id:
            task = self.repo.get(m.Task, task_id)
            if not task or (task.lab_id, task.student_id) not in scopes:
                not_found()
        at, after = decode_cursor(cursor)
        rows = self.repo.list_experiments(scopes, self.actor.id, task_id, at, after, limit + 1)
        items = rows[:limit]
        return {"experiments": [{**object_data(obj, ["id", "task_id", "status", "visibility", "current_revision", "version", "created_at"]),
                                 **object_data(rev, ["purpose", "confirmed_at"])} for obj, rev in items],
                "next_cursor": encode_cursor(items[-1][0].created_at, items[-1][0].id) if len(rows) > limit else None}

    def _experiment_revision(self, obj, revision=None):
        number = revision or obj.current_revision
        if number < 1 or number > obj.current_revision:
            not_found()
        rev = self.repo.one(m.ExperimentRevision, m.ExperimentRevision.experiment_id == obj.id, m.ExperimentRevision.revision == number)
        if not rev:
            not_found()
        return rev

    def experiment_data(self, obj, revision=None):
        rev = self._experiment_revision(obj, revision)
        source_data = {"source_id": None, "source_revision": None}
        if obj.status == "confirmed":
            source = self.repo.one(m.Source, m.Source.kind == "experiment", m.Source.entity_id == obj.id, m.Source.revoked_at.is_(None))
            if source:
                expected = {"purpose": rev.purpose, "parameters": rev.parameters_json, "steps": rev.steps_json,
                            "results": rev.results_text, "reflection": rev.reflection, "file_ids": rev.file_ids}
                for number in dict.fromkeys([source.active_revision, rev.revision]):
                    saved = self.repo.one(m.SourceRevision, m.SourceRevision.source_id == source.id, m.SourceRevision.revision == number)
                    try:
                        matches = saved and json.loads(saved.text_snapshot or "") == expected
                    except ValueError:
                        matches = False
                    if matches:
                        source_data = {"source_id": source.id, "source_revision": saved.revision}
                        break
        return {**object_data(obj, ["id", "lab_id", "owner_id", "task_id", "status", "visibility", "current_revision", "version", "created_at"]), "revision": rev.revision, "purpose": rev.purpose, "parameters": rev.parameters_json, "steps": rev.steps_json, "results": rev.results_text or "", "reflection": rev.reflection or "", "file_ids": rev.file_ids, "confirmed_at": rev.confirmed_at, **source_data}

    def create_experiment(self, body):
        lab_id = self._student_lab()
        self._task_for_owner(str(body.task_id) if body.task_id else None, lab_id)
        files = self._files(body.file_ids, lab_id)
        obj = self.repo.add(m.Experiment(lab_id=lab_id, owner_id=self.actor.id, task_id=str(body.task_id) if body.task_id else None, visibility=body.visibility, current_revision=1, status="draft", version=1))
        self.repo.add(m.ExperimentRevision(experiment_id=obj.id, revision=1, purpose=body.purpose, parameters_json=body.parameters, steps_json=body.steps, results_text=body.results, reflection=body.reflection, file_ids=files))
        self.db.commit()
        return self.experiment_data(obj)

    def patch_experiment(self, experiment_id, body):
        obj = self.experiment(experiment_id, editing=True)
        self.version(obj, body.expected_version)
        files = self._files(body.file_ids, obj.lab_id)
        obj.current_revision += 1
        obj.version += 1
        obj.status = "draft"
        self.repo.add(m.ExperimentRevision(experiment_id=obj.id, revision=obj.current_revision, purpose=body.purpose, parameters_json=body.parameters, steps_json=body.steps, results_text=body.results, reflection=body.reflection, file_ids=files))
        self.db.commit()
        return self.experiment_data(obj)

    def confirm_experiment(self, experiment_id, expected):
        obj = self.experiment(experiment_id, editing=True)
        self.version(obj, expected)
        if obj.status != "draft":
            raise AppError(409, "INVALID_STATE", "实验已经确认")
        rev = self._experiment_revision(obj)
        rev.confirmed_at = m.now()
        obj.status, obj.version = "confirmed", obj.version + 1
        source = self.repo.one(m.Source, m.Source.kind == "experiment", m.Source.entity_id == obj.id)
        if source:
            source.active_revision = obj.current_revision
            source.visibility = obj.visibility
            source.revoked_at = None
        else:
            source = self.repo.add(m.Source(lab_id=obj.lab_id, owner_id=obj.owner_id, kind="experiment", entity_id=obj.id, visibility=obj.visibility, active_revision=obj.current_revision))
        snapshot = json.dumps({"purpose": rev.purpose, "parameters": rev.parameters_json, "steps": rev.steps_json, "results": rev.results_text, "reflection": rev.reflection, "file_ids": rev.file_ids}, ensure_ascii=False)
        existing = self.repo.one(m.SourceRevision, m.SourceRevision.source_id == source.id, m.SourceRevision.revision == obj.current_revision)
        if not existing:
            existing = self.repo.add(m.SourceRevision(source_id=source.id, revision=obj.current_revision, content_hash=hashlib.sha256(snapshot.encode()).hexdigest(), locator_scheme="record_field", text_snapshot=snapshot))
        ensure_record_chunks(self.db, existing)
        self.repo.add(m.OutboxEvent(event_type="experiment.confirmed", payload={"experiment_id": obj.id, "source_id": source.id, "revision": obj.current_revision}))
        self.db.commit()
        return {**self.experiment_data(obj), "source_id": source.id, "source_revision": existing.revision}

    def note(self, note_id, *, editing=False):
        obj = self.repo.lock(m.ReadingNote, note_id) if editing else self.repo.get(m.ReadingNote, note_id)
        if not obj:
            not_found()
        if obj.owner_id != self.actor.id:
            if editing or obj.status != "confirmed":
                not_found()
            try:
                self.access_student_in_lab(obj.owner_id, obj.lab_id, mentor_only=True)
            except AppError:
                not_found()
        return obj

    def _note_revision(self, obj, revision=None):
        number = revision or obj.current_revision
        if number < 1 or number > obj.current_revision:
            not_found()
        rev = self.repo.one(m.ReadingNoteRevision, m.ReadingNoteRevision.note_id == obj.id, m.ReadingNoteRevision.revision == number)
        if not rev:
            not_found()
        return rev

    def note_data(self, obj, revision=None):
        rev = self._note_revision(obj, revision)
        return {**object_data(obj, ["id", "lab_id", "owner_id", "paper_id", "task_id", "status", "current_revision", "version", "created_at"]), "revision": rev.revision, "claims": rev.claims, "questions": rev.questions, "source_refs": rev.source_refs, "confirmed_at": rev.confirmed_at}

    def create_note(self, body):
        lab_id = self._student_lab()
        paper = self.repo.get(m.Paper, str(body.paper_id))
        if not paper or paper.lab_id != lab_id or paper.revoked_at or paper.ingest_status != "ready" or (paper.owner_id != self.actor.id and paper.visibility != "lab"):
            raise AppError(422, "SOURCE_NOT_READY", "文献不可访问或尚未解析")
        self._task_for_owner(str(body.task_id) if body.task_id else None, lab_id)
        refs = self._refs(body.source_refs, lab_id)
        obj = self.repo.add(m.ReadingNote(lab_id=lab_id, owner_id=self.actor.id, paper_id=paper.id, task_id=str(body.task_id) if body.task_id else None, current_revision=1, status="draft", version=1))
        self.repo.add(m.ReadingNoteRevision(note_id=obj.id, revision=1, claims=body.claims, questions=body.questions, source_refs=refs))
        self.db.commit()
        return self.note_data(obj)

    def patch_note(self, note_id, body):
        obj = self.note(note_id, editing=True)
        self.version(obj, body.expected_version)
        refs = self._refs(body.source_refs, obj.lab_id)
        obj.current_revision += 1
        obj.version += 1
        obj.status = "draft"
        self.repo.add(m.ReadingNoteRevision(note_id=obj.id, revision=obj.current_revision, claims=body.claims, questions=body.questions, source_refs=refs))
        self.db.commit()
        return self.note_data(obj)

    def confirm_note(self, note_id, expected):
        obj = self.note(note_id, editing=True)
        self.version(obj, expected)
        if obj.status != "draft":
            raise AppError(409, "INVALID_STATE", "笔记已经确认")
        rev = self._note_revision(obj)
        self._refs(rev.source_refs, obj.lab_id)
        rev.confirmed_at = m.now()
        obj.status, obj.version = "confirmed", obj.version + 1
        source = self.repo.one(m.Source, m.Source.kind == "note", m.Source.entity_id == obj.id)
        if source:
            source.active_revision, source.revoked_at = obj.current_revision, None
        else:
            source = self.repo.add(m.Source(lab_id=obj.lab_id, owner_id=obj.owner_id, kind="note", entity_id=obj.id, visibility="mentors", active_revision=obj.current_revision))
        snapshot = json.dumps({"claims": rev.claims, "questions": rev.questions, "source_refs": rev.source_refs}, ensure_ascii=False)
        existing = self.repo.one(m.SourceRevision, m.SourceRevision.source_id == source.id, m.SourceRevision.revision == obj.current_revision)
        if not existing:
            existing = self.repo.add(m.SourceRevision(source_id=source.id, revision=obj.current_revision, content_hash=hashlib.sha256(snapshot.encode()).hexdigest(), locator_scheme="record_field", text_snapshot=snapshot))
        ensure_record_chunks(self.db, existing)
        self.repo.add(m.OutboxEvent(event_type="note.confirmed", payload={"note_id": obj.id, "source_id": source.id, "revision": obj.current_revision}))
        self.db.commit()
        return {**self.note_data(obj), "source_id": source.id}

    def _report_items(self, body, lab_id):
        content = body.model_dump(mode="json", exclude={"expected_version", "week_start"})
        for section in ("done_items", "issues", "next_plan", "help_needed"):
            for item in getattr(body, section):
                self._refs(item.source_refs, lab_id)
        return content

    def report(self, report_id, *, editing=False):
        obj = self.repo.lock(m.WeeklyReport, report_id) if editing else self.repo.get(m.WeeklyReport, report_id)
        if not obj:
            not_found()
        if obj.student_id != self.actor.id:
            if editing or obj.status == "draft":
                not_found()
            try:
                self.access_student_in_lab(obj.student_id, obj.lab_id, mentor_only=True)
            except AppError:
                not_found()
        return obj

    def report_data(self, obj, revision=None, *, include_reviews=False):
        data = object_data(obj, ["id", "lab_id", "student_id", "week_start", "status", "current_revision", "version", "done_items", "issues", "next_plan", "help_needed", "created_at"])
        number = revision or obj.current_revision
        rev = self.repo.one(m.ReportRevision, m.ReportRevision.report_id == obj.id, m.ReportRevision.revision == number)
        if not rev:
            not_found()
        if revision:
            data.update(rev.content)
        data["revision"] = number
        data["submitted_at"] = rev.submitted_at
        if include_reviews:
            data["reviews"] = [{"id": x.id, "report_revision": x.report_revision, "mentor_id": x.mentor_id, "decision": x.decision, "body": x.body, "created_at": x.created_at} for x in self.repo.report_reviews(obj.id, number if revision else None)]
        return data

    def list_reports(self, student_id, week_start, status, cursor, limit):
        if status and status not in {"draft", "submitted", "reviewed", "changes_requested"}:
            raise AppError(422, "VALIDATION_ERROR", "status 无效")
        scopes = self._scopes(student_id)
        cursor_at, cursor_id = decode_cursor(cursor)
        rows = self.repo.list_reports(scopes, self.actor.id, week_start, status, cursor_at, cursor_id, limit + 1)
        page = rows[:limit]
        next_cursor = encode_cursor(page[-1].created_at, page[-1].id) if len(rows) > limit else None
        return [self.report_data(x) for x in page], next_cursor

    def create_report(self, body):
        if body.week_start.weekday() != 0:
            raise AppError(400, "INVALID_PERIOD", "week_start 必须是周一")
        lab_id = self._student_lab()
        existing = self.repo.one(m.WeeklyReport, m.WeeklyReport.student_id == self.actor.id, m.WeeklyReport.week_start == body.week_start)
        if existing:
            return self.report_data(existing)
        content = self._report_items(body, lab_id)
        obj = self.repo.add(m.WeeklyReport(lab_id=lab_id, student_id=self.actor.id, week_start=body.week_start, status="draft", current_revision=1, version=1, **content))
        self.repo.add(m.ReportRevision(report_id=obj.id, revision=1, content=content))
        self.db.commit()
        return self.report_data(obj)

    def patch_report(self, report_id, body):
        obj = self.report(report_id, editing=True)
        self.version(obj, body.expected_version)
        if obj.status not in {"draft", "changes_requested"}:
            raise AppError(409, "INVALID_STATE", "当前周报不可编辑")
        content = self._report_items(body, obj.lab_id)
        for key, value in content.items():
            setattr(obj, key, value)
        obj.current_revision += 1
        obj.version += 1
        obj.status = "draft"
        self.repo.add(m.ReportRevision(report_id=obj.id, revision=obj.current_revision, content=content))
        self.db.commit()
        return self.report_data(obj)

    def submit_report(self, report_id, expected, *, commit=True):
        obj = self.report(report_id, editing=True)
        self.version(obj, expected)
        if obj.status != "draft":
            raise AppError(409, "INVALID_STATE", "当前周报不可提交")
        content = {"done_items": obj.done_items, "issues": obj.issues, "next_plan": obj.next_plan, "help_needed": obj.help_needed}
        for section in content.values():
            for item in section:
                self._refs(item.get("source_refs", []), obj.lab_id)
        rev = self.repo.one(m.ReportRevision, m.ReportRevision.report_id == obj.id, m.ReportRevision.revision == obj.current_revision)
        if not rev:
            raise AppError(409, "REVISION_MISSING", "周报修订不存在")
        rev.submitted_at = m.now()
        obj.status, obj.version = "submitted", obj.version + 1
        self.repo.add(m.OutboxEvent(event_type="weekly_report.submitted", payload={"report_id": obj.id, "revision": obj.current_revision}))
        if commit:
            self.db.commit()
        return self.report_data(obj)

    def review_report(self, report_id, body):
        obj = self.report(report_id)
        self.access_student_in_lab(obj.student_id, obj.lab_id, mentor_only=True)
        self.version(obj, body.expected_version)
        if obj.status != "submitted" or body.report_revision != obj.current_revision:
            raise AppError(409, "INVALID_STATE", "周报版本或状态不可审阅")
        rev = self.repo.one(m.ReportRevision, m.ReportRevision.report_id == obj.id, m.ReportRevision.revision == body.report_revision)
        if not rev or not rev.submitted_at:
            raise AppError(409, "INVALID_STATE", "周报修订尚未提交")
        review = self.repo.add(m.MentorReview(report_id=obj.id, report_revision=body.report_revision, mentor_id=self.actor.id, decision=body.decision, body=body.body))
        obj.status, obj.version = body.decision, obj.version + 1
        self.db.commit()
        return {"review": {"id": review.id, "report_revision": review.report_revision, "mentor_id": review.mentor_id, "decision": review.decision, "body": review.body, "created_at": review.created_at}, "report": self.report_data(obj, include_reviews=True)}

    def review_draft(self, draft_id, *, editing=False):
        obj = self.repo.lock(m.MentorReviewDraft, draft_id) if editing else self.repo.get(m.MentorReviewDraft, draft_id)
        if not obj or obj.mentor_id != self.actor.id:
            not_found()
        report = self.repo.get(m.WeeklyReport, obj.report_id)
        if not report or report.lab_id != obj.lab_id:
            not_found()
        try:
            self.access_student_in_lab(report.student_id, report.lab_id, mentor_only=True)
        except AppError:
            not_found()
        return obj

    def review_draft_data(self, obj):
        return object_data(obj, ["id", "lab_id", "report_id", "report_revision", "mentor_id", "body", "version", "created_at"])

    def patch_review_draft(self, draft_id, body):
        obj = self.review_draft(draft_id, editing=True)
        self.version(obj, body.expected_version)
        report = self.repo.get(m.WeeklyReport, obj.report_id)
        if report.current_revision != obj.report_revision or report.status not in {"submitted", "changes_requested"}:
            raise AppError(409, "VERSION_CONFLICT", "周报版本已变化，请重新生成反馈草稿")
        obj.body, obj.version = body.body, obj.version + 1
        self.db.commit()
        return self.review_draft_data(obj)
