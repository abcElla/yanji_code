import secrets
import threading
from datetime import timedelta
from sqlalchemy.orm import Session
from sqlalchemy.exc import IntegrityError
from app import models as m
from app.config import settings
from app.errors import AppError, not_found
from app.mapper.repository import Mapper
from app.schemas import LoginIn, RegisterIn
from app.security import hasher, token_hash, verify_password

_failed_logins: dict[tuple[str, str], list] = {}
_failed_logins_lock = threading.Lock()
_dummy_hash = hasher.hash("not-a-real-account-password")


def _check_login_limit(username: str, remote_ip: str):
    key = (username, remote_ip)
    cutoff = m.now() - timedelta(minutes=15)
    with _failed_logins_lock:
        recent = [at for at in _failed_logins.get(key, []) if at > cutoff]
        _failed_logins[key] = recent
        if len(recent) >= 5:
            raise AppError(429, "QUOTA_EXCEEDED", "登录尝试过多，请稍后重试", {"retry_after": 900})
    return key


def _record_login_failure(key):
    with _failed_logins_lock:
        _failed_logins.setdefault(key, []).append(m.now())


def _clear_login_failures(key):
    with _failed_logins_lock:
        _failed_logins.pop(key, None)


def memberships(db: Session, user_id: str):
    repo = Mapper(db)
    return repo.many(m.Membership, m.Membership.user_id == user_id, m.Membership.active.is_(True))


def user_data(db: Session, user: m.User):
    repo = Mapper(db)
    roles = sorted({user.account_role} | {x.role for x in memberships(db, user.id) if (lab := repo.get(m.Lab, x.lab_id)) and lab.status == "active"})
    return {"id": user.id, "display_name": user.display_name, "account_role": user.account_role, "allowed_roles": roles}


def me_data(db: Session, user: m.User):
    repo = Mapper(db)
    member_list = memberships(db, user.id)
    active_labs = {member.lab_id for member in member_list if (lab := repo.get(m.Lab, member.lab_id)) and lab.status == "active"}
    member_list = [member for member in member_list if member.lab_id in active_labs]
    links = repo.many(m.Mentorship, m.Mentorship.mentor_id == user.id, m.Mentorship.active.is_(True))
    links += repo.many(m.Mentorship, m.Mentorship.student_id == user.id, m.Mentorship.active.is_(True))
    links = [link for link in links if link.lab_id in active_labs]
    roles = sorted({user.account_role} | {member.role for member in member_list})
    collaboration_enabled = any(member.role == "mentor" for member in member_list) or any(link.student_id == user.id for link in links)
    application = repo.one(m.MentorApplication, m.MentorApplication.student_id == user.id, m.MentorApplication.status == "pending")
    return {"user": {"id": user.id, "display_name": user.display_name, "account_role": user.account_role, "allowed_roles": roles}, "allowed_roles": roles,
            "onboarding_status": "joined" if collaboration_enabled else ("pending" if application else "choose_mentor"),
            "collaboration_enabled": collaboration_enabled,
            "memberships": [{"lab_id": member.lab_id, "role": member.role} for member in member_list],
            "mentorships": [{"lab_id": link.lab_id, "mentor_id": link.mentor_id, "student_id": link.student_id} for link in links]}


def register(db: Session, data: RegisterIn):
    repo = Mapper(db)
    username = data.username.lower()
    if repo.one(m.User, m.User.username == username):
        raise AppError(409, "INVALID_STATE", "用户名不可用")
    try:
        user = repo.add(m.User(username=username, password_hash=hasher.hash(data.password), display_name=data.display_name, account_role=data.role))
        if data.role == "mentor":
            lab = repo.add(m.Lab(name=f"{data.display_name}的实验室"))
            repo.add(m.Membership(user_id=user.id, lab_id=lab.id, role="mentor"))
        db.commit()
    except IntegrityError:
        db.rollback()
        raise AppError(409, "INVALID_STATE", "用户名不可用")
    except Exception:
        db.rollback()
        raise
    return {"user_id": user.id}


def login(db: Session, data: LoginIn, remote_ip: str = "unknown"):
    repo = Mapper(db)
    username = data.username.lower()
    key = _check_login_limit(username, remote_ip)
    user = repo.one(m.User, m.User.username == username)
    password_ok = verify_password(data.password, user.password_hash if user else _dummy_hash)
    if not user or user.status != "active" or not password_ok:
        _record_login_failure(key)
        raise AppError(401, "INVALID_CREDENTIALS", "用户名或密码错误")
    _clear_login_failures(key)
    token = secrets.token_urlsafe(48)
    session = repo.add(m.SessionToken(user_id=user.id, token_hash=token_hash(token), installation_id=str(data.installation_id), device_label=data.device_label, expires_at=m.now() + timedelta(days=settings.session_days)))
    db.commit()
    return {"access_token": token, "token_type": "Bearer", "expires_at": session.expires_at, "session_id": session.id, "user": user_data(db, user)}


def logout(db: Session, authorization: str):
    session = Mapper(db).one(m.SessionToken, m.SessionToken.token_hash == token_hash(authorization[7:]))
    if session and session.revoked_at is None:
        session.revoked_at = m.now()
        db.commit()
    return {"ok": True}


def list_sessions(db: Session, actor: m.User, authorization: str):
    current_hash = token_hash(authorization[7:])
    now = m.now().replace(tzinfo=None)
    return [{"id": item.id, "device_label": item.device_label, "last_seen_at": item.last_seen_at,
             "expires_at": item.expires_at, "current": item.token_hash == current_hash}
            for item in Mapper(db).user_sessions(actor.id) if item.expires_at.replace(tzinfo=None) > now]


def revoke_session(db: Session, actor: m.User, session_id: str):
    session = db.get(m.SessionToken, session_id)
    if not session or session.user_id != actor.id:
        not_found()
    if session.revoked_at is None:
        session.revoked_at = m.now()
        db.commit()
    return {"ok": True}


def change_password(db: Session, actor: m.User, current_password: str, new_password: str):
    if not verify_password(current_password, actor.password_hash):
        raise AppError(401, "INVALID_CREDENTIALS", "当前密码错误")
    actor.password_hash = hasher.hash(new_password)
    for item in Mapper(db).user_sessions(actor.id):
        item.revoked_at = m.now()
    db.commit()
    return {"ok": True}
