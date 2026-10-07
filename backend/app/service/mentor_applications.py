from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session
from app import models as m
from app.errors import AppError, not_found
from app.mapper.repository import Mapper


def application_data(item: m.MentorApplication) -> dict:
    return {"id": item.id, "student_id": item.student_id, "mentor_id": item.mentor_id,
            "lab_id": item.lab_id, "status": item.status,
            "rejection_reason": item.rejection_reason, "created_at": item.created_at,
            "decided_at": item.decided_at}


def mentors(db: Session, keyword: str = "", cursor: str | None = None, limit: int = 20) -> dict:
    rows = Mapper(db).list_mentors(keyword.strip(), cursor, limit + 1)
    page = rows[:limit]
    return {"mentors": [{"mentor_id": user.id, "display_name": user.display_name,
                         "lab_id": lab.id, "lab_name": lab.name} for user, lab, _ in page],
            "next_cursor": page[-1][2] if len(rows) > limit else None}


def my_application(db: Session, actor: m.User) -> dict:
    item = db.scalar(select(m.MentorApplication)
                     .where(m.MentorApplication.student_id == actor.id)
                     .order_by(m.MentorApplication.created_at.desc(), m.MentorApplication.id.desc()))
    return {"application": application_data(item) if item else None}


def apply(db: Session, actor: m.User, mentor_id: str, lab_id: str) -> dict:
    repo = Mapper(db)
    # Serializes concurrent submissions for the same student on MySQL.
    repo.lock(m.User, actor.id)
    lab = repo.get(m.Lab, lab_id)
    mentor = repo.get(m.User, mentor_id)
    mentor_member = repo.one(m.Membership, m.Membership.user_id == mentor_id,
                             m.Membership.lab_id == lab_id, m.Membership.role == "mentor",
                             m.Membership.active.is_(True))
    if not lab or lab.status != "active" or not mentor or mentor.status != "active" or mentor.account_role != "mentor" or not mentor_member:
        not_found()
    if actor.account_role != "student" or mentor_id == actor.id:
        raise AppError(403, "FORBIDDEN", "导师账号不能提交学生申请")
    if repo.one(m.Mentorship, m.Mentorship.student_id == actor.id, m.Mentorship.active.is_(True)):
        raise AppError(409, "INVALID_STATE", "已绑定导师")
    if repo.one(m.MentorApplication, m.MentorApplication.student_id == actor.id,
                m.MentorApplication.status == "pending"):
        raise AppError(409, "INVALID_STATE", "已有等待确认的申请")
    item = repo.add(m.MentorApplication(student_id=actor.id, mentor_id=mentor_id, lab_id=lab_id))
    db.commit()
    return {"application": application_data(item)}


def pending(db: Session, actor: m.User) -> dict:
    if actor.account_role != "mentor":
        raise AppError(403, "FORBIDDEN", "仅导师可查看待审批申请")
    memberships = db.scalars(select(m.Membership).join(m.Lab, m.Lab.id == m.Membership.lab_id)
                             .where(m.Membership.user_id == actor.id, m.Membership.role == "mentor",
                                    m.Membership.active.is_(True), m.Lab.status == "active")).all()
    if not memberships:
        raise AppError(403, "FORBIDDEN", "仅导师可查看待审批申请")
    labs = {member.lab_id for member in memberships}
    rows = db.execute(select(m.MentorApplication, m.User)
                      .join(m.User, m.User.id == m.MentorApplication.student_id)
                      .where(m.MentorApplication.mentor_id == actor.id,
                             m.MentorApplication.lab_id.in_(labs),
                             m.MentorApplication.status == "pending")
                      .order_by(m.MentorApplication.created_at, m.MentorApplication.id))
    return {"applications": [{**application_data(item), "student_display_name": student.display_name}
                             for item, student in rows]}


def decide(db: Session, actor: m.User, application_id: str, decision: str, reason: str | None) -> dict:
    repo = Mapper(db)
    item = repo.get(m.MentorApplication, application_id)
    if not item or item.mentor_id != actor.id:
        not_found()
    # Match apply() lock order so approval and a new submission cannot race.
    student = repo.lock(m.User, item.student_id)
    item = repo.lock(m.MentorApplication, application_id)
    member = repo.one(m.Membership, m.Membership.user_id == actor.id,
                      m.Membership.lab_id == item.lab_id, m.Membership.role == "mentor",
                      m.Membership.active.is_(True))
    lab = repo.get(m.Lab, item.lab_id)
    if actor.account_role != "mentor" or not member or not lab or lab.status != "active":
        raise AppError(403, "FORBIDDEN", "导师身份已失效")
    if item.status != "pending":
        raise AppError(409, "INVALID_STATE", "申请已处理")
    if decision == "reject":
        if not reason or not reason.strip():
            raise AppError(422, "VALIDATION_ERROR", "拒绝时必须填写原因")
        item.rejection_reason = reason.strip()
        item.status = "rejected"
    else:
        if not student or student.status != "active":
            raise AppError(409, "INVALID_STATE", "学生账号已失效")
        if repo.one(m.Mentorship, m.Mentorship.student_id == item.student_id,
                    m.Mentorship.active.is_(True)):
            raise AppError(409, "INVALID_STATE", "学生已绑定导师")
        membership = repo.one(m.Membership, m.Membership.user_id == item.student_id,
                              m.Membership.lab_id == item.lab_id, m.Membership.role == "student")
        if membership:
            membership.active = True
        else:
            repo.add(m.Membership(user_id=item.student_id, lab_id=item.lab_id, role="student"))
        link = repo.one(m.Mentorship, m.Mentorship.student_id == item.student_id,
                        m.Mentorship.mentor_id == actor.id, m.Mentorship.lab_id == item.lab_id)
        if link:
            link.active = True
        else:
            repo.add(m.Mentorship(student_id=item.student_id, mentor_id=actor.id, lab_id=item.lab_id))
        item.status = "approved"
    item.decided_at = m.now()
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise AppError(409, "INVALID_STATE", "申请状态已变化，请刷新后重试") from None
    return {"application": application_data(item)}
