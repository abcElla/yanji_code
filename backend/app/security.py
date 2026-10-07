import hashlib
import secrets
from datetime import timedelta
from argon2 import PasswordHasher
from argon2.exceptions import VerifyMismatchError, VerificationError
from fastapi import Depends, Header
from sqlalchemy.orm import Session
from app.database import get_db
from app.errors import AppError
from app.mapper.repository import Mapper
from app import models as m

hasher = PasswordHasher()


def token_hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def verify_password(password: str, encoded: str) -> bool:
    try:
        return hasher.verify(encoded, password)
    except (VerifyMismatchError, VerificationError):
        return False


def current_actor(authorization: str | None = Header(default=None), db: Session = Depends(get_db)) -> m.User:
    if not authorization or not authorization.startswith("Bearer "):
        raise AppError(401, "SESSION_EXPIRED", "请重新登录")
    session = Mapper(db).one(m.SessionToken, m.SessionToken.token_hash == token_hash(authorization[7:]))
    if not session or session.revoked_at or session.expires_at.replace(tzinfo=None) <= m.now().replace(tzinfo=None):
        raise AppError(401, "SESSION_EXPIRED", "会话已失效")
    user = db.get(m.User, session.user_id)
    if not user or user.status != "active":
        raise AppError(401, "SESSION_REVOKED", "会话已撤销")
    session.last_seen_at = m.now()
    db.commit()
    return user
