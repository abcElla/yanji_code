import pytest
from app.config import settings


@pytest.fixture(autouse=True)
def isolated_storage_backend(monkeypatch):
    # Tests must never depend on, or write to, a developer's configured MinIO.
    # MinIO tests explicitly opt in and inject their own test client.
    monkeypatch.setattr(settings, "storage_backend", "local")


@pytest.fixture
def contract_env():
    from fastapi import Request
    from fastapi.testclient import TestClient
    from sqlalchemy import create_engine
    from sqlalchemy.orm import sessionmaker
    from sqlalchemy.pool import StaticPool
    from app import models as m
    from app.database import Base, get_db
    from app.main import app
    from app.security import current_actor
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)
    with sessions() as db:
        lab = m.Lab(name="contract")
        other_lab = m.Lab(name="other-contract")
        users = {key: m.User(username=key, display_name=key, password_hash="unused", account_role="mentor" if key == "mentor" else "student")
                 for key in ("student", "peer", "mentor", "outsider")}
        db.add_all([lab, other_lab, *users.values()]); db.flush()
        for key, user in users.items():
            db.add(m.Membership(lab_id=other_lab.id if key == "outsider" else lab.id,
                                user_id=user.id, role="mentor" if key == "mentor" else "student"))
        link = m.Mentorship(lab_id=lab.id, student_id=users["student"].id, mentor_id=users["mentor"].id)
        db.add(link); db.commit()
        ids = {key: value.id for key, value in users.items()}
        ids.update(lab=lab.id, other_lab=other_lab.id, link=link.id)
    def override_db():
        with sessions() as db:
            yield db
    def actor(request: Request):
        with sessions() as db:
            return db.get(m.User, ids[request.headers.get("X-Test-Actor", "student")])
    previous = dict(app.dependency_overrides)
    app.dependency_overrides[get_db] = override_db
    app.dependency_overrides[current_actor] = actor
    try:
        with TestClient(app) as client:
            yield sessions, client, ids
    finally:
        app.dependency_overrides.clear()
        app.dependency_overrides.update(previous)
        engine.dispose()
