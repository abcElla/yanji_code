from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
import uuid

import pytest
from fastapi.testclient import TestClient
from pydantic import SecretStr
from sqlalchemy import Column, Integer, MetaData, Table, create_engine, select, text
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app import models as m
from app.config import settings
from app.database import Base, get_db
from app.main import app
from app.security import current_actor
from app.time_utils import UTCDateTime, task_overdue
from app.service.internal_agent import InternalAgentService
from scripts.repair_demo_times import correction, repair
from scripts.seed_stage_rule_qa import prepare


@pytest.fixture
def db_factory():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    yield sessionmaker(bind=engine, expire_on_commit=False)
    engine.dispose()


@pytest.mark.parametrize("wire", ["2026-10-06T12:02:29.658964Z", "2026-10-06T12:02:29.658964+00:00", "2026-10-06T20:02:29.658964+08:00"])
def test_offsets_survive_database_round_trip_as_same_instant(wire):
    engine = create_engine("sqlite://")
    table = Table("times", MetaData(), Column("id", Integer, primary_key=True), Column("at", UTCDateTime()))
    table.create(engine)
    value = datetime.fromisoformat(wire)
    with engine.begin() as connection:
        connection.execute(table.insert().values(id=1, at=value))
        loaded = connection.scalar(select(table.c.at))
        assert loaded == value and loaded.utcoffset() == timedelta(0)
        assert connection.scalar(text("SELECT at FROM times")) == "2026-10-06 12:02:29.658964"
    engine.dispose()


def test_internal_public_dates_and_legacy_snapshot_are_consistent(db_factory, monkeypatch):
    with db_factory() as db:
        lab = m.Lab(name="time-test")
        user = m.User(username="time_user", display_name="time", password_hash="unused")
        db.add_all([lab, user]); db.flush()
        db.add(m.Membership(lab_id=lab.id, user_id=user.id, role="student"))
        due = datetime.fromisoformat("2026-10-02T21:53:59+08:00")
        task = m.Task(lab_id=lab.id, student_id=user.id, title="time", description="test", type="reading", due_at=due, status="in_progress", created_by=user.id)
        run = m.AgentRun(lab_id=lab.id, student_id=user.id, requested_by=user.id, kind="risk_brief", subject={"student_id": user.id}, input={"horizon_days": 7})
        db.add_all([task, run]); db.flush()
        proposal = m.Proposal(run_id=run.id, target_student_id=user.id, action_type="weekly_report.draft", payload={}, reason="time", source_refs=[], base_versions=[], expires_at=m.now().astimezone(timezone(timedelta(hours=8))) + timedelta(hours=24))
        db.add(proposal); db.commit()
        ids = user.id, task.id, run.id, proposal.id
    def database():
        with db_factory() as db: yield db
    def actor():
        with db_factory() as db: return db.get(m.User, ids[0])
    app.dependency_overrides[get_db] = database
    app.dependency_overrides[current_actor] = actor
    monkeypatch.setattr(settings, "internal_service_key", SecretStr("time-contract-test-key-01234567890123456789"))
    root = f"/internal/v1/runs/{ids[2]}"
    try:
        with TestClient(app) as client:
            headers = {"X-Service-Key": settings.internal_service_key.get_secret_value()}
            claim = client.post(root + "/claim", headers=headers, json={"worker_id": "time-test"}).json()["data"]
            assert datetime.fromisoformat(claim["lease_expires_at"]).tzinfo is not None
            headers.update({"X-Run-Lease": claim["lease_token"], "X-Run-Attempt": str(claim["attempt"])})
            context = client.get(root + "/context", headers=headers).json()["data"]
            public = client.get(f"/api/v1/tasks/{ids[1]}").json()["data"]
            assert datetime.fromisoformat(context["tasks"][0]["due_at"]) == datetime.fromisoformat(public["due_at"]) == due
            # Simulate an immutable snapshot created by the old serializer.
            with db_factory() as db:
                snapshot = db.get(m.ContextSnapshot, context["snapshot_id"])
                payload = {**snapshot.authorized_scope, "context": {**context, "tasks": [{**context["tasks"][0], "due_at": "2026-10-02T13:53:59"}]}}
                snapshot.authorized_scope = payload; db.commit()
            replay = client.get(root + "/context", headers=headers).json()["data"]
            assert datetime.fromisoformat(replay["tasks"][0]["due_at"]) == due
            with db_factory() as db:
                saved = db.get(m.ContextSnapshot, context["snapshot_id"]).authorized_scope
                assert saved["context"]["tasks"][0]["due_at"] == "2026-10-02T13:53:59"
            run_data = client.get(f"/api/v1/agent-runs/{ids[2]}").json()["data"]
            assert datetime.fromisoformat(run_data["started_at"]).tzinfo is not None
            assert run_data["finished_at"] is None
            events = client.get(f"/api/v1/agent-runs/{ids[2]}/events").json()["data"]["events"]
            assert datetime.fromisoformat(events[0]["created_at"]).tzinfo is not None
            expires = client.get(f"/api/v1/proposals/{ids[3]}").json()["data"]["proposal"]["expires_at"]
            with db_factory() as db: assert datetime.fromisoformat(expires) == db.get(m.Proposal, ids[3]).expires_at
    finally:
        app.dependency_overrides.clear()


@pytest.mark.parametrize("status,days,expected", [("todo", -1, True), ("in_progress", -1, True), ("blocked", -1, True), ("submitted", -1, False), ("completed", -1, False), ("todo", 1, False)])
def test_overdue_status_and_deadline_boundaries(status, days, expected):
    at = m.now()
    assert task_overdue(SimpleNamespace(status=status, due_at=at+timedelta(days=days)), at) == expected


def test_rule_fixture_has_authorized_searchable_source_and_is_idempotent(db_factory):
    with db_factory() as db:
        lab = m.Lab(name="rule-test")
        student = m.User(username="rule_student", display_name="s", password_hash="unused")
        mentor = m.User(username="rule_mentor", display_name="m", password_hash="unused", account_role="mentor")
        db.add_all([lab, student, mentor]); db.flush()
        db.add_all([m.Membership(lab_id=lab.id, user_id=student.id, role="student"), m.Membership(lab_id=lab.id, user_id=mentor.id, role="mentor"), m.Mentorship(lab_id=lab.id, mentor_id=mentor.id, student_id=student.id)])
        db.flush()
        ids = prepare(db, student.id, mentor.id, lab.id)
        db.commit()
        assert prepare(db, student.id, mentor.id, lab.id) == ids
        assert db.query(m.StageRuleSet).count() == 1
        assert db.query(m.Chunk).count() > 0
        run = m.AgentRun(lab_id=lab.id, student_id=student.id, requested_by=mentor.id, kind="stage_plan", subject={"student_id": student.id, "stage_id": ids["stage_id"]}, input={})
        db.add(run); db.flush()
        context = InternalAgentService(db)._snapshot(run, mentor)
        assert context["stage_rule_revision"] == 1 and context["stage_rules"]["test_only"]
        assert {"source_id": ids["source_id"], "revision": 1} in context["source_versions"]
        with pytest.raises(ValueError): prepare(db, student.id, str(uuid.uuid4()), lab.id)


def test_history_repair_requires_uuid_proof_and_preserves_changed_deadline(db_factory):
    identifier = uuid.uuid1()
    created = datetime(1582,10,15,tzinfo=timezone.utc)+timedelta(microseconds=identifier.time//10)
    local_storage = created + timedelta(hours=8)
    assert correction(str(identifier), local_storage, 0) == created
    assert correction(str(identifier), created, 0) is None
    assert correction(str(uuid.uuid4()), local_storage, 0) is None
    with db_factory() as db:
        user = m.User(username="student_new", display_name="test", password_hash="unused")
        lab = m.Lab(name="history")
        db.add_all([user, lab]); db.flush()
        task = m.Task(id=str(identifier), lab_id=lab.id, student_id=user.id, title="演示·阅读三篇相关论文", description="test", type="reading", created_by=user.id, created_at=local_storage, due_at=created+timedelta(days=6), version=3)
        db.add(task); db.commit()
        changes = repair(db); db.commit()
        assert len(changes) == 1 and changes[0]["field"] == "created_at"
        assert task.due_at == created+timedelta(days=6) and task.version == 3
        assert repair(db) == []
