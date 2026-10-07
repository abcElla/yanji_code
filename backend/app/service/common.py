from datetime import datetime, timezone
from sqlalchemy.orm import Session
from app.errors import AppError, conflict, not_found
from app.mapper.repository import Mapper
from app import models as m


class Service:
    def __init__(self, db: Session, actor: m.User):
        self.db, self.actor, self.repo = db, actor, Mapper(db)

    def access_student(self, student_id: str, *, mentor_only: bool = False) -> str:
        candidates = self.repo.many(m.Membership, m.Membership.user_id == student_id, m.Membership.role == "student", m.Membership.active.is_(True))
        for member in candidates:
            try:
                self.access_student_in_lab(student_id, member.lab_id, mentor_only=mentor_only)
                return member.lab_id
            except AppError:
                continue
        raise AppError(403, "FORBIDDEN", "无权访问该学生")

    def access_student_in_lab(self, student_id: str, lab_id: str, *, mentor_only: bool = False) -> None:
        lab = self.repo.get(m.Lab, lab_id)
        if not lab or lab.status != "active" or not self.repo.student_membership(student_id, lab_id):
            raise AppError(403, "FORBIDDEN", "无权访问该学生")
        if not mentor_only and student_id == self.actor.id:
            return
        mentor = self.repo.one(m.Membership, m.Membership.user_id == self.actor.id, m.Membership.lab_id == lab_id, m.Membership.role == "mentor", m.Membership.active.is_(True))
        link = self.repo.one(m.Mentorship, m.Mentorship.lab_id == lab_id, m.Mentorship.mentor_id == self.actor.id, m.Mentorship.student_id == student_id, m.Mentorship.active.is_(True))
        if not mentor or not link:
            raise AppError(403, "FORBIDDEN", "无权访问该学生")

    def visible(self, obj):
        if not obj:
            not_found()
        try:
            self.access_student_in_lab(obj.student_id, obj.lab_id)
        except AppError:
            not_found()
        return obj

    def version(self, obj, expected: int):
        if obj.version != expected:
            conflict(obj.version)


def object_data(obj, fields: list[str]) -> dict:
    data = {name: getattr(obj, name) for name in fields}
    for name, value in data.items():
        if isinstance(value, datetime):
            data[name] = (value if value.tzinfo else value.replace(tzinfo=timezone.utc)).astimezone(timezone.utc)
    return data
