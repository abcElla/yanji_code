import json
import urllib.error
from datetime import timedelta

import pytest
from pydantic import SecretStr
from sqlalchemy import create_engine, select
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app import models as m, worker, agent_dispatch
from app.config import settings
from app.database import Base
from app.errors import AppError
from app.internal_schemas import FinalizeIn
from app.service.internal_agent import InternalAgentService


@pytest.fixture
def dispatch(monkeypatch):
    engine = create_engine("sqlite://", poolclass=StaticPool)
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)
    monkeypatch.setattr(worker, "SessionLocal", sessions)
    monkeypatch.setattr(settings, "agent_execution_mode", "external")
    monkeypatch.setattr(settings, "agent_dispatch_url", "http://127.0.0.1:8091/internal/v1/tasks")
    monkeypatch.setattr(settings, "agent_receiver_key", SecretStr("receiver-test-only-" + "x" * 32))
    monkeypatch.setattr(settings, "internal_service_key", SecretStr("backend-test-only-" + "y" * 32))
    monkeypatch.setattr(worker, "model_result", lambda _: pytest.fail("External mode invoked the Python model"))
    with sessions() as db:
        student = m.User(username="dispatch", display_name="student", password_hash="unused")
        lab = m.Lab(name="dispatch")
        db.add_all([student, lab]); db.flush()
        db.add(m.Membership(user_id=student.id, lab_id=lab.id, role="student"))
        run = m.AgentRun(lab_id=lab.id, student_id=student.id, requested_by=student.id,
                        kind="research_qa", subject={"student_id": student.id}, input={"question": "test"})
        db.add(run); db.flush()
        event = m.OutboxEvent(event_type="agent_run.requested", payload={"run_id": run.id})
        db.add(event); db.commit()
        ids = run.id, event.id
    yield sessions, ids
    engine.dispose()


def make_due(sessions, event_id):
    with sessions() as db:
        event = db.get(m.OutboxEvent, event_id)
        event.next_attempt_at = m.now() - timedelta(seconds=1)
        db.commit()


def test_accepted_task_remains_durable_and_can_recover_before_claim(dispatch, monkeypatch):
    sessions, (run_id, event_id) = dispatch
    sent = []
    monkeypatch.setattr(worker, "send_task", lambda run, event: sent.append((run, event)))
    assert worker.process_once(("agent_run.requested",))
    with sessions() as db:
        event = db.get(m.OutboxEvent, event_id)
        assert event.published_at is None and event.locked_until is None
        assert event.next_attempt_at > m.now()
        assert db.get(m.AgentRun, run_id).status == "queued"
    # Receiver crashed after 202 and before claim; same event is sent again.
    make_due(sessions, event_id)
    assert worker.process_once(("agent_run.requested",))
    assert sent == [(run_id, event_id), (run_id, event_id)]
    with sessions() as db:
        service = InternalAgentService(db)
        claim = service.claim(run_id, "java-test")
        service.context(run_id, claim["attempt"], claim["lease_token"])
        final = FinalizeIn(attempt=claim["attempt"], result={"outcome": "insufficient_evidence",
            "summary": "No evidence", "claims": [], "missing_inputs": [], "limitations": []})
        service.finalize(run_id, claim["lease_token"], final)
        service.finalize(run_id, claim["lease_token"], final)
    make_due(sessions, event_id)
    assert worker.process_once(("agent_run.requested",))
    assert len(sent) == 2
    with sessions() as db:
        assert db.get(m.OutboxEvent, event_id).published_at
        assert db.get(m.AgentRun, run_id).status == "succeeded"
        assert db.query(m.Proposal).count() == 0


def test_live_lease_is_not_redispatched_and_expiry_can_be_reclaimed(dispatch, monkeypatch):
    sessions, (run_id, event_id) = dispatch
    sent = []
    monkeypatch.setattr(worker, "send_task", lambda *args: sent.append(args))
    with sessions() as db:
        first = InternalAgentService(db).claim(run_id, "crashing-java")
    worker.process_once(("agent_run.requested",))
    assert sent == []
    with sessions() as db:
        db.get(m.AgentRun, run_id).lease_expiry = m.now() - timedelta(seconds=1)
        db.commit()
    make_due(sessions, event_id)
    worker.process_once(("agent_run.requested",))
    assert sent == [(run_id, event_id)]
    with sessions() as db:
        service = InternalAgentService(db)
        second = service.claim(run_id, "new-java")
        assert second["attempt"] == first["attempt"] + 1
        with pytest.raises(AppError):
            service.heartbeat(run_id, first["attempt"], first["lease_token"])


def test_transient_outage_keeps_event_after_original_retry_limit(dispatch, monkeypatch):
    sessions, (run_id, event_id) = dispatch
    def unavailable(*args):
        raise agent_dispatch.DispatchError("AGENT_DISPATCH_UNAVAILABLE", "offline", retryable=True)
    monkeypatch.setattr(worker, "send_task", unavailable)
    for _ in range(worker.MAX_ATTEMPTS + 2):
        make_due(sessions, event_id)
        worker.process_once(("agent_run.requested",))
    with sessions() as db:
        event = db.get(m.OutboxEvent, event_id)
        assert event.published_at is None and event.attempt_count == worker.MAX_ATTEMPTS + 2
        assert event.payload["diagnostics"]["last_error_code"] == "AGENT_DISPATCH_UNAVAILABLE"
        assert event.payload["diagnostics"]["dispatch_attempts"] == worker.MAX_ATTEMPTS + 2
        assert db.get(m.AgentRun, run_id).status == "queued"
        events = db.scalars(select(m.AgentRunEvent).where(m.AgentRunEvent.run_id == run_id)).all()
        assert len(events) == 1 and events[0].step == "dispatch_retry"
        assert "重试" in events[0].message


@pytest.mark.parametrize("cancel_during_request", [False, True])
def test_auth_failure_is_visible_and_cannot_overwrite_cancellation(dispatch, monkeypatch, cancel_during_request):
    sessions, (run_id, event_id) = dispatch
    def rejected(*args):
        if cancel_during_request:
            with sessions() as db:
                run = db.get(m.AgentRun, run_id)
                run.status = "cancelled"
                db.commit()
        raise agent_dispatch.DispatchError("AGENT_RECEIVER_UNAUTHORIZED", "wrong receiver key")
    monkeypatch.setattr(worker, "send_task", rejected)
    worker.process_once(("agent_run.requested",))
    with sessions() as db:
        run = db.get(m.AgentRun, run_id)
        assert run.status == ("cancelled" if cancel_during_request else "failed")
        assert db.get(m.OutboxEvent, event_id).published_at
        if not cancel_during_request:
            assert run.error["code"] == "AGENT_RECEIVER_UNAUTHORIZED"
            assert db.scalar(select(m.AgentRunEvent).where(m.AgentRunEvent.run_id == run_id)).step == "failed"


def test_recovery_recreates_missing_outbox_and_expired_reservation(dispatch, monkeypatch):
    sessions, (run_id, event_id) = dispatch
    sent = []
    monkeypatch.setattr(worker, "send_task", lambda *args: sent.append(args))
    with sessions() as db:
        db.get(m.OutboxEvent, event_id).published_at = m.now()
        db.commit()
    assert worker.process_once(("agent_run.requested",))
    with sessions() as db:
        replacement = db.scalar(select(m.OutboxEvent).where(m.OutboxEvent.published_at.is_(None)))
        new_id = replacement.id
        assert worker.reserve_event(db, ("agent_run.requested",)) == new_id
        replacement.locked_until = m.now() - timedelta(seconds=1)
        db.commit()
    assert worker.process_once(("agent_run.requested",))
    assert sent == [(run_id, new_id)]


def test_transport_sends_only_identifiers_and_receiver_credential(dispatch, monkeypatch):
    _, (run_id, event_id) = dispatch
    class Response:
        status = 202
        def __enter__(self): return self
        def __exit__(self, *args): pass
    class Opener:
        def open(self, request, timeout):
            assert json.loads(request.data) == {"schema_version": 1, "run_id": run_id, "event_id": event_id}
            assert request.get_header("X-agent-key") == settings.agent_receiver_key.get_secret_value()
            assert settings.internal_service_key.get_secret_value().encode() not in request.data
            assert timeout == settings.agent_dispatch_timeout_seconds
            return Response()
    monkeypatch.setattr(agent_dispatch.urllib.request, "build_opener", lambda *handlers: Opener())
    agent_dispatch.send_task(run_id, event_id)
    assert agent_dispatch.NoRedirect().redirect_request(None, None, 302, None, None, "http://other") is None


@pytest.mark.parametrize("status,retryable", [(401, False), (403, False), (404, False), (302, False), (429, True), (503, True)])
def test_transport_classifies_http_errors_without_response_or_key_leaks(dispatch, monkeypatch, status, retryable):
    _, ids = dispatch
    class Opener:
        def open(self, request, timeout):
            raise urllib.error.HTTPError(request.full_url, status, "private response", {}, None)
    monkeypatch.setattr(agent_dispatch.urllib.request, "build_opener", lambda *handlers: Opener())
    with pytest.raises(agent_dispatch.DispatchError) as error:
        agent_dispatch.send_task(*ids)
    assert error.value.retryable is retryable
    assert "private response" not in str(error.value)
    assert settings.agent_receiver_key.get_secret_value() not in str(error.value)
