from datetime import timedelta
import json

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app import models as m
from app.config import settings
from app.database import Base, get_db
from app.main import app
from app.service.agent import AgentService
from app.service.worker_health import heartbeat, readiness
from scripts import supervise_workers


@pytest.fixture
def sessions():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    factory = sessionmaker(bind=engine, expire_on_commit=False)
    yield factory
    engine.dispose()


def test_readiness_detects_missing_stale_and_wrong_mode_workers(sessions, monkeypatch):
    monkeypatch.setattr(settings, "agent_execution_mode", "external")
    with sessions() as db:
        assert readiness(db)["status"] == "degraded"
        heartbeat(db, "file-test", "files", "test-host", 1)
        heartbeat(db, "agent-test", "agent", "test-host", 2)
        assert readiness(db)["status"] == "ready"
        db.get(m.WorkerHeartbeat, "agent-test").execution_mode = "internal"
        db.commit()
        assert not readiness(db)["workers"]["agent"]["available"]
        db.get(m.WorkerHeartbeat, "agent-test").execution_mode = "external"
        db.get(m.WorkerHeartbeat, "file-test").updated_at = m.now() - timedelta(seconds=settings.worker_stale_seconds + 1)
        db.commit()
        assert not readiness(db)["workers"]["files"]["available"]


def test_public_readiness_uses_result_and_http_503_until_consumers_are_live(sessions):
    def override():
        with sessions() as db: yield db
    app.dependency_overrides[get_db] = override
    try:
        with TestClient(app) as client:
            response = client.get("/health/ready")
            assert response.status_code == 503
            assert response.json()["code"] == 50300
            assert response.json()["data"]["error_code"] == "BACKGROUND_NOT_READY"
            assert response.json()["data"]["details"]["queues"]["files"]["pending_resources"] == 0
            with sessions() as db:
                heartbeat(db, "file", "files", "test", 1)
                heartbeat(db, "agent", "agent", "test", 2)
            response = client.get("/health/ready")
            assert response.status_code == 200 and response.json()["code"] == 0
            assert response.json()["data"]["status"] == "ready"
            assert "X-Request-Id" in response.headers
    finally:
        app.dependency_overrides.clear()


def test_delayed_queue_is_visible_without_changing_run_state(sessions):
    with sessions() as db:
        user = m.User(username="queue-user", display_name="queue", password_hash="unused")
        lab = m.Lab(name="queue")
        db.add_all([user, lab]); db.flush()
        db.add(m.Membership(lab_id=lab.id, user_id=user.id, role="student"))
        run = m.AgentRun(lab_id=lab.id, student_id=user.id, requested_by=user.id, kind="research_qa",
                        subject={"student_id": user.id}, input={"question": "test"},
                        created_at=m.now() - timedelta(seconds=settings.queue_warning_seconds + 10))
        db.add(run); db.commit()
        result = AgentService(db, user).run(run.id)
        assert result["queue"]["delayed"] and result["queue"]["waiting_seconds"] >= settings.queue_warning_seconds
        assert result["status"] == "queued" and result["error"] is None
        assert readiness(db)["queues"]["agent"]["backlog_warning"]


def test_supervisor_restarts_failed_child_and_stops_only_owned_children(tmp_path, monkeypatch):
    monkeypatch.setattr(supervise_workers, "RUNTIME", tmp_path)
    stop = tmp_path / "workers.stop"
    launched = []
    class Child:
        def __init__(self, kind): self.pid = 100 + len(launched); self.returncode = None; self.kind = kind
        def poll(self): return self.returncode
        def terminate(self): self.returncode = 0
        def wait(self, timeout): return self.returncode
    def launch(kind):
        child = Child(kind); launched.append(child); return child
    turns = []
    def sleep(seconds):
        turns.append(seconds)
        if len(turns) == 1: launched[0].returncode = 1
        else: stop.write_text("stop")
    supervise_workers.supervise(stop, launch_worker=launch, sleep=sleep)
    assert [x.kind for x in launched] == ["files", "agent", "files"]
    assert all(x.poll() is not None for x in launched)
    state = json.loads((tmp_path / "workers.json").read_text())
    assert not any(x["running"] for x in state["workers"].values())
