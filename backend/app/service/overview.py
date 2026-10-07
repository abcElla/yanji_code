from datetime import datetime, timezone
from uuid import UUID
from sqlalchemy.orm import Session
from app import models as m
from app.errors import AppError, not_found
from app.mapper.repository import Mapper
from app.service.business import BusinessService
from app.service.pagination import encode_cursor, decode_cursor
from app.service.auth import me_data
from app.time_utils import task_overdue


def _notification_data(item: m.Notification) -> dict:
    return {
        "id": item.id,
        "type": item.type,
        "target": item.target,
        "read_at": item.read_at,
        "closed_at": item.closed_at,
        "created_at": item.created_at,
    }


class OverviewService(BusinessService):
    def students(self, cursor: str | None, limit: int):
        active_mentor = self.repo.one(m.Membership, m.Membership.user_id == self.actor.id, m.Membership.role == "mentor", m.Membership.active.is_(True))
        if not active_mentor:
            raise AppError(403, "FORBIDDEN", "仅导师可查看学生列表")
        if cursor:
            try:
                UUID(cursor)
            except ValueError:
                raise AppError(422, "VALIDATION_ERROR", "cursor 无效") from None
        rows = self.repo.authorized_students(self.actor.id, after_id=cursor, limit=limit + 1)
        page = rows[:limit]
        next_cursor = page[-1][0].id if len(rows) > limit else None
        return [{"id": user.id, "display_name": user.display_name, "lab_id": link.lab_id} for link, user in page], next_cursor

    def dashboard(self, role: str | None, student_id: str | None):
        if role not in (None, "student", "mentor"):
            raise AppError(422, "VALIDATION_ERROR", "role 只能是 student 或 mentor")
        own_student = self.repo.one(m.Membership, m.Membership.user_id == self.actor.id, m.Membership.role == "student", m.Membership.active.is_(True))
        selected = role or ("student" if own_student else self.actor.account_role)
        identity = me_data(self.db, self.actor)
        if selected == "student":
            if student_id and student_id != self.actor.id:
                raise AppError(403, "FORBIDDEN", "学生总览只能查看本人")
            scopes = [(member.lab_id, self.actor.id) for member in self.repo.many(m.Membership, m.Membership.user_id == self.actor.id, m.Membership.role == "student", m.Membership.active.is_(True)) if (lab := self.repo.get(m.Lab, member.lab_id)) and lab.status == "active"]
            if not scopes:
                if self.actor.account_role != "student":
                    raise AppError(403, "FORBIDDEN", "无学生身份")
        elif student_id:
            lab_id = self.access_student(student_id, mentor_only=True)
            scopes = [(lab_id, student_id)]
        else:
            mentor = self.repo.one(m.Membership, m.Membership.user_id == self.actor.id, m.Membership.role == "mentor", m.Membership.active.is_(True))
            if not mentor:
                raise AppError(403, "FORBIDDEN", "无导师身份")
            scopes = sorted({(link.lab_id, link.student_id) for link, _ in self.repo.authorized_students(self.actor.id, limit=10000)})
        tasks = self.repo.tasks_for_scopes(scopes)
        reports = self.repo.reports_for_scopes(scopes)
        proposals = self.repo.pending_proposals_for_scopes(scopes, m.now())
        now = m.now().replace(tzinfo=None)
        overdue = [task for task in tasks if task_overdue(task, m.now())]
        visible_tasks = sorted(tasks, key=lambda task: (task.status == "completed", task.due_at is None, task.due_at.replace(tzinfo=None) if task.due_at else datetime.max, task.priority, task.id))[:20]
        return {
            "role": selected,
            "onboarding_status": identity["onboarding_status"],
            "collaboration_enabled": identity["collaboration_enabled"],
            "counters": {
                "students_total": len({student_id for _, student_id in scopes}),
                "tasks_total": len(tasks),
                "tasks_completed": sum(task.status == "completed" for task in tasks),
                "tasks_overdue": len(overdue),
                "reports_submitted": sum(report.status in ("submitted", "reviewed", "changes_requested") for report in reports),
                "pending_proposals": len(proposals),
            },
            "tasks": [self.task_data(task) for task in visible_tasks],
            "risks": [{"type": "task_overdue", "task_id": task.id, "student_id": task.student_id, "due_at": task.due_at, "reason": "任务已逾期"} for task in overdue[:20]],
            "pending_proposals": [{"id": p.id, "run_id": p.run_id, "action_type": p.action_type, "target_student_id": p.target_student_id, "status": p.status} for p in proposals[:20]],
        }


class NotificationService:
    def __init__(self, db: Session, actor: m.User):
        self.db, self.actor, self.repo = db, actor, Mapper(db)

    def list(self, cursor: str | None, unread_only: bool, limit: int):
        created_at, item_id = decode_cursor(cursor)
        rows = self.repo.list_notifications(self.actor.id, unread_only, created_at, item_id, limit + 1)
        page = rows[:limit]
        next_cursor = encode_cursor(page[-1].created_at, page[-1].id) if len(rows) > limit else None
        return [_notification_data(item) for item in page], next_cursor

    def mark_read(self, notification_id: str):
        item = self.repo.get(m.Notification, notification_id)
        if not item or item.recipient_id != self.actor.id:
            not_found()
        if item.read_at is None:
            item.read_at = m.now()
            self.db.commit()
        return _notification_data(item)
