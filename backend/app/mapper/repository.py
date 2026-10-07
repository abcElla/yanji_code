from datetime import datetime
from sqlalchemy import and_, delete, func, or_, select
from sqlalchemy.orm import Session
from app import models as m


class Mapper:
    """Only persistence queries live here; authorization and transitions stay in services."""

    def __init__(self, db: Session):
        self.db = db

    def get(self, model, id: str):
        return self.db.get(model, id)

    def lock(self, model, id: str):
        return self.db.scalar(select(model).where(model.id == id).with_for_update())

    def one(self, model, *predicates):
        return self.db.scalar(select(model).where(*predicates))

    def many(self, model, *predicates, limit: int = 100):
        return list(self.db.scalars(select(model).where(*predicates).limit(limit)))

    def add(self, obj):
        self.db.add(obj)
        self.db.flush()
        return obj

    def commit(self):
        self.db.commit()

    def rollback(self):
        self.db.rollback()

    def mentor_link(self, mentor_id: str, student_id: str):
        return self.one(m.Mentorship, m.Mentorship.mentor_id == mentor_id, m.Mentorship.student_id == student_id, m.Mentorship.active.is_(True))

    def student_membership(self, student_id: str, lab_id: str):
        return self.one(m.Membership, m.Membership.user_id == student_id, m.Membership.lab_id == lab_id, m.Membership.role == "student", m.Membership.active.is_(True))

    def lock_invitation(self, code_hash: str):
        return self.db.scalar(select(m.Invitation).where(m.Invitation.code_hash == code_hash).with_for_update())

    def list_mentors(self, keyword: str, cursor: str | None, limit: int):
        stmt = (select(m.User, m.Lab, m.Membership.id)
                .join(m.Membership, m.Membership.user_id == m.User.id)
                .join(m.Lab, m.Lab.id == m.Membership.lab_id)
                .where(m.User.account_role == "mentor", m.User.status == "active",
                       m.Lab.status == "active", m.Membership.role == "mentor",
                       m.Membership.active.is_(True)))
        if keyword:
            # Treat %, _ and the escape character as literal search text.
            stmt = stmt.where(or_(m.User.display_name.icontains(keyword, autoescape=True),
                                  m.User.id.icontains(keyword, autoescape=True)))
        if cursor:
            stmt = stmt.where(m.Membership.id > cursor)
        return list(self.db.execute(stmt.order_by(m.Membership.id).limit(limit)))

    def user_sessions(self, user_id: str):
        return list(self.db.scalars(select(m.SessionToken).where(m.SessionToken.user_id == user_id, m.SessionToken.revoked_at.is_(None)).order_by(m.SessionToken.last_seen_at.desc(), m.SessionToken.id.desc())))

    def authorized_students(self, mentor_id: str, *, after_id: str | None = None, limit: int = 20):
        mentor_member = m.Membership.__table__.alias("mentor_member")
        student_member = m.Membership.__table__.alias("student_member")
        stmt = (
            select(m.Mentorship, m.User)
            .join(m.User, m.User.id == m.Mentorship.student_id)
            .join(m.Lab, m.Lab.id == m.Mentorship.lab_id)
            .join(mentor_member, and_(mentor_member.c.lab_id == m.Mentorship.lab_id, mentor_member.c.user_id == mentor_id, mentor_member.c.role == "mentor", mentor_member.c.active.is_(True)))
            .join(student_member, and_(student_member.c.lab_id == m.Mentorship.lab_id, student_member.c.user_id == m.Mentorship.student_id, student_member.c.role == "student", student_member.c.active.is_(True)))
            .where(m.Mentorship.mentor_id == mentor_id, m.Mentorship.active.is_(True), m.User.status == "active", m.Lab.status == "active")
            .order_by(m.Mentorship.id)
            .limit(limit)
        )
        if after_id:
            stmt = stmt.where(m.Mentorship.id > after_id)
        return list(self.db.execute(stmt))

    def list_notifications(self, recipient_id: str, unread_only: bool, cursor_at: datetime | None, cursor_id: str | None, limit: int):
        stmt = select(m.Notification).where(m.Notification.recipient_id == recipient_id, m.Notification.closed_at.is_(None))
        if unread_only:
            stmt = stmt.where(m.Notification.read_at.is_(None))
        if cursor_at and cursor_id:
            stmt = stmt.where(or_(m.Notification.created_at < cursor_at, and_(m.Notification.created_at == cursor_at, m.Notification.id < cursor_id)))
        stmt = stmt.order_by(m.Notification.created_at.desc(), m.Notification.id.desc()).limit(limit)
        return list(self.db.scalars(stmt))

    def tasks_for_scopes(self, scopes: list[tuple[str, str]]):
        filters = [and_(m.Task.lab_id == lab_id, m.Task.student_id == student_id) for lab_id, student_id in scopes]
        return list(self.db.scalars(select(m.Task).where(or_(*filters)))) if filters else []

    def reports_for_scopes(self, scopes: list[tuple[str, str]]):
        filters = [and_(m.WeeklyReport.lab_id == lab_id, m.WeeklyReport.student_id == student_id) for lab_id, student_id in scopes]
        return list(self.db.scalars(select(m.WeeklyReport).where(or_(*filters)))) if filters else []

    def pending_proposals_for_scopes(self, scopes: list[tuple[str, str]], at: datetime):
        if not scopes:
            return []
        filters = [and_(m.AgentRun.lab_id == lab_id, m.Proposal.target_student_id == student_id) for lab_id, student_id in scopes]
        stmt = select(m.Proposal).join(m.AgentRun, m.AgentRun.id == m.Proposal.run_id).where(or_(*filters), m.Proposal.status == "pending", m.Proposal.expires_at > at)
        return list(self.db.scalars(stmt))

    def list_stages(self, scopes: list[tuple[str, str]], cursor_at: datetime | None, cursor_id: str | None, limit: int):
        if not scopes:
            return []
        scope_filter = or_(*(and_(m.Stage.lab_id == lab, m.Stage.student_id == student) for lab, student in scopes))
        stmt = select(m.Stage).where(scope_filter)
        if cursor_at and cursor_id:
            stmt = stmt.where(or_(m.Stage.created_at < cursor_at, and_(m.Stage.created_at == cursor_at, m.Stage.id < cursor_id)))
        return list(self.db.scalars(stmt.order_by(m.Stage.created_at.desc(), m.Stage.id.desc()).limit(limit)))

    def list_tasks(self, scopes: list[tuple[str, str]], stage_id: str | None, status: str | None, due_before: datetime | None, cursor_at: datetime | None, cursor_id: str | None, limit: int):
        if not scopes:
            return []
        scope_filter = or_(*(and_(m.Task.lab_id == lab, m.Task.student_id == student) for lab, student in scopes))
        stmt = select(m.Task).where(scope_filter)
        if stage_id:
            stmt = stmt.where(m.Task.stage_id == stage_id)
        if status:
            stmt = stmt.where(m.Task.status == status)
        if due_before:
            stmt = stmt.where(m.Task.due_at < due_before)
        if cursor_at and cursor_id:
            stmt = stmt.where(or_(m.Task.created_at < cursor_at, and_(m.Task.created_at == cursor_at, m.Task.id < cursor_id)))
        return list(self.db.scalars(stmt.order_by(m.Task.created_at.desc(), m.Task.id.desc()).limit(limit)))

    def tasks_in_stage(self, stage_id: str):
        return list(self.db.scalars(select(m.Task).where(m.Task.stage_id == stage_id).order_by(m.Task.created_at, m.Task.id)))

    def tasks_in_scope(self, lab_id: str, student_id: str):
        return list(self.db.scalars(select(m.Task).where(m.Task.lab_id == lab_id, m.Task.student_id == student_id)))

    def lock_tasks_in_scope(self, lab_id: str, student_id: str):
        stmt = select(m.Task).where(m.Task.lab_id == lab_id, m.Task.student_id == student_id).order_by(m.Task.id).with_for_update()
        return list(self.db.scalars(stmt))

    def dependency_ids(self, task: m.Task):
        ids = list(self.db.scalars(select(m.TaskDependency.depends_on_task_id).where(m.TaskDependency.task_id == task.id)))
        return ids if ids else list(task.dependency_ids or [])

    def set_dependencies(self, task: m.Task, dependency_ids: list[str]):
        self.db.execute(delete(m.TaskDependency).where(m.TaskDependency.task_id == task.id))
        for dependency_id in dependency_ids:
            self.db.add(m.TaskDependency(task_id=task.id, depends_on_task_id=dependency_id))
        task.dependency_ids = dependency_ids
        self.db.flush()

    def list_task_events(self, task_id: str, cursor_at: datetime | None, cursor_id: str | None, limit: int):
        stmt = select(m.TaskEvent).where(m.TaskEvent.task_id == task_id)
        if cursor_at and cursor_id:
            stmt = stmt.where(or_(m.TaskEvent.happened_at < cursor_at, and_(m.TaskEvent.happened_at == cursor_at, m.TaskEvent.id < cursor_id)))
        return list(self.db.scalars(stmt.order_by(m.TaskEvent.happened_at.desc(), m.TaskEvent.id.desc()).limit(limit)))

    def list_papers(self, lab_ids: list[str], actor_id: str, keyword: str | None, task_id: str | None, cursor_at: datetime | None, cursor_id: str | None, limit: int):
        stmt = select(m.Paper).where(m.Paper.lab_id.in_(lab_ids), m.Paper.revoked_at.is_(None), or_(m.Paper.owner_id == actor_id, m.Paper.visibility == "lab"))
        if keyword:
            stmt = stmt.where(m.Paper.title.like(f"%{keyword[:100]}%"))
        if task_id:
            stmt = stmt.where(m.Paper.id.in_(select(m.ReadingNote.paper_id).where(m.ReadingNote.task_id == task_id)))
        if cursor_at and cursor_id:
            stmt = stmt.where(or_(m.Paper.created_at < cursor_at, and_(m.Paper.created_at == cursor_at, m.Paper.id < cursor_id)))
        return list(self.db.scalars(stmt.order_by(m.Paper.created_at.desc(), m.Paper.id.desc()).limit(limit)))

    def run_events(self, run_id: str, after_seq: int, limit: int):
        return list(self.db.scalars(select(m.AgentRunEvent).where(m.AgentRunEvent.run_id == run_id, m.AgentRunEvent.seq > after_seq).order_by(m.AgentRunEvent.seq).limit(limit)))

    def list_runs(self, scopes, kind, cursor_at, cursor_id, limit):
        if not scopes:
            return []
        scope = or_(*(and_(m.AgentRun.lab_id == lab, m.AgentRun.student_id == student) for lab, student in scopes))
        stmt = select(m.AgentRun).where(scope)
        if kind:
            stmt = stmt.where(m.AgentRun.kind == kind)
        if cursor_at and cursor_id:
            stmt = stmt.where(or_(m.AgentRun.created_at < cursor_at,
                                 and_(m.AgentRun.created_at == cursor_at, m.AgentRun.id < cursor_id)))
        return list(self.db.scalars(stmt.order_by(m.AgentRun.created_at.desc(), m.AgentRun.id.desc()).limit(limit)))

    def list_experiments(self, scopes, actor_id, task_id, cursor_at, cursor_id, limit):
        if not scopes:
            return []
        scope = or_(*(and_(m.Experiment.lab_id == lab, m.Experiment.owner_id == student) for lab, student in scopes))
        stmt = (select(m.Experiment, m.ExperimentRevision)
                .join(m.ExperimentRevision, and_(m.ExperimentRevision.experiment_id == m.Experiment.id,
                                                 m.ExperimentRevision.revision == m.Experiment.current_revision))
                .where(scope, or_(m.Experiment.owner_id == actor_id,
                                  and_(m.Experiment.status == "confirmed",
                                       m.Experiment.visibility.in_(["lab", "mentors"])))))
        if task_id:
            stmt = stmt.where(m.Experiment.task_id == task_id)
        if cursor_at and cursor_id:
            stmt = stmt.where(or_(m.Experiment.created_at < cursor_at,
                                 and_(m.Experiment.created_at == cursor_at, m.Experiment.id < cursor_id)))
        return list(self.db.execute(stmt.order_by(m.Experiment.created_at.desc(), m.Experiment.id.desc()).limit(limit)))

    def run_proposal_ids(self, run_id: str):
        return list(self.db.scalars(select(m.Proposal.id).where(m.Proposal.run_id == run_id).order_by(m.Proposal.created_at, m.Proposal.id)))

    def list_proposals(self, scopes: list[tuple[str, str]], run_id: str | None, status: str | None, student_id: str | None):
        if not scopes:
            return []
        scope = or_(*(and_(m.AgentRun.lab_id == lab, m.Proposal.target_student_id == student) for lab, student in scopes))
        stmt = select(m.Proposal).join(m.AgentRun, m.AgentRun.id == m.Proposal.run_id).where(scope)
        if run_id:
            stmt = stmt.where(m.Proposal.run_id == run_id)
        if status:
            stmt = stmt.where(m.Proposal.status == status)
        if student_id:
            stmt = stmt.where(m.Proposal.target_student_id == student_id)
        return list(self.db.scalars(stmt.order_by(m.Proposal.created_at.desc(), m.Proposal.id.desc()).limit(100)))

    def next_run_event_seq(self, run_id: str):
        return (self.db.scalar(select(func.max(m.AgentRunEvent.seq)).where(m.AgentRunEvent.run_id == run_id)) or 0) + 1

    def latest_run_event(self, run_id: str):
        return self.db.scalar(select(m.AgentRunEvent).where(m.AgentRunEvent.run_id == run_id)
                              .order_by(m.AgentRunEvent.seq.desc()).limit(1))

    def run_sources(self, lab_id: str):
        return list(self.db.scalars(select(m.Source).where(m.Source.lab_id == lab_id, m.Source.revoked_at.is_(None)).limit(10000)))

    def run_chunks(self, source_versions: list[tuple[str, int]]):
        if not source_versions:
            return []
        predicate = or_(*(and_(m.Chunk.source_id == source_id, m.Chunk.source_revision == revision) for source_id, revision in source_versions))
        return list(self.db.scalars(select(m.Chunk).where(predicate).limit(2000)))

    def run_tasks(self, lab_id: str, student_id: str):
        return list(self.db.scalars(select(m.Task).where(m.Task.lab_id == lab_id, m.Task.student_id == student_id).order_by(m.Task.created_at.desc()).limit(200)))

    def run_experiments(self, lab_id: str, student_id: str, period=None):
        query = (select(m.Experiment).join(m.ExperimentRevision, and_(m.ExperimentRevision.experiment_id == m.Experiment.id,
                m.ExperimentRevision.revision == m.Experiment.current_revision)).where(m.Experiment.lab_id == lab_id,
                m.Experiment.owner_id == student_id, m.Experiment.status == "confirmed"))
        if period:
            query = query.where(or_(m.ExperimentRevision.confirmed_at.is_(None),
                and_(m.ExperimentRevision.confirmed_at >= period[0], m.ExperimentRevision.confirmed_at < period[1])))
        return list(self.db.scalars(query.order_by(m.Experiment.id).limit(100)))

    def run_notes(self, lab_id: str, student_id: str, period=None):
        query = (select(m.ReadingNote).join(m.ReadingNoteRevision, and_(m.ReadingNoteRevision.note_id == m.ReadingNote.id,
                m.ReadingNoteRevision.revision == m.ReadingNote.current_revision)).where(m.ReadingNote.lab_id == lab_id,
                m.ReadingNote.owner_id == student_id, m.ReadingNote.status == "confirmed"))
        if period:
            query = query.where(or_(m.ReadingNoteRevision.confirmed_at.is_(None),
                and_(m.ReadingNoteRevision.confirmed_at >= period[0], m.ReadingNoteRevision.confirmed_at < period[1])))
        return list(self.db.scalars(query.order_by(m.ReadingNote.id).limit(100)))

    def list_reports(self, scopes: list[tuple[str, str]], actor_id: str, week_start, status: str | None, cursor_at: datetime | None, cursor_id: str | None, limit: int):
        if not scopes:
            return []
        scope = or_(*(and_(m.WeeklyReport.lab_id == lab, m.WeeklyReport.student_id == student) for lab, student in scopes))
        stmt = select(m.WeeklyReport).where(scope, or_(m.WeeklyReport.student_id == actor_id, m.WeeklyReport.status != "draft"))
        if week_start:
            stmt = stmt.where(m.WeeklyReport.week_start == week_start)
        if status:
            stmt = stmt.where(m.WeeklyReport.status == status)
        if cursor_at and cursor_id:
            stmt = stmt.where(or_(m.WeeklyReport.created_at < cursor_at, and_(m.WeeklyReport.created_at == cursor_at, m.WeeklyReport.id < cursor_id)))
        return list(self.db.scalars(stmt.order_by(m.WeeklyReport.created_at.desc(), m.WeeklyReport.id.desc()).limit(limit)))

    def report_reviews(self, report_id: str, revision: int | None = None):
        stmt = select(m.MentorReview).where(m.MentorReview.report_id == report_id)
        if revision:
            stmt = stmt.where(m.MentorReview.report_revision == revision)
        return list(self.db.scalars(stmt.order_by(m.MentorReview.created_at, m.MentorReview.id)))
