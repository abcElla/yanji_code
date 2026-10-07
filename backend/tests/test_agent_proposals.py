import uuid
from datetime import date, timedelta

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool
from app import models as m
from app.database import Base, get_db
from app.main import app
from app.security import hasher


def uid():
    return str(uuid.uuid4())


@pytest.fixture
def ctx():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)
    def override_db():
        with sessions() as db:
            yield db
    app.dependency_overrides[get_db] = override_db
    with sessions() as db:
        lab = m.Lab(name="建议测试")
        student = m.User(username="proposal_student", display_name="学生", password_hash=hasher.hash("password-123456"))
        mentor = m.User(username="proposal_mentor", display_name="导师", password_hash=hasher.hash("password-123456"))
        peer = m.User(username="proposal_peer", display_name="其他学生", password_hash=hasher.hash("password-123456"))
        db.add_all([lab, student, mentor, peer]); db.flush()
        db.add_all([m.Membership(lab_id=lab.id, user_id=student.id, role="student"), m.Membership(lab_id=lab.id, user_id=mentor.id, role="mentor"), m.Membership(lab_id=lab.id, user_id=peer.id, role="student"), m.Mentorship(lab_id=lab.id, mentor_id=mentor.id, student_id=student.id)])
        db.commit()
        ids = {"lab": lab.id, "student": student.id, "mentor": mentor.id, "peer": peer.id}
    with TestClient(app) as client:
        def login(name):
            response = client.post("/api/v1/auth/login", json={"username": name, "password": "password-123456", "installation_id": uid(), "device_label": "test"})
            assert response.status_code == 200, response.text
            return {"Authorization": "Bearer " + response.json()["data"]["access_token"]}
        auth = {"student": login("proposal_student"), "mentor": login("proposal_mentor"), "peer": login("proposal_peer")}
        yield client, sessions, ids, auth
    app.dependency_overrides.clear(); engine.dispose()


def seed(sessions, ids, action, payload, base, run_id=None):
    with sessions() as db:
        if run_id is None:
            run = m.AgentRun(lab_id=ids["lab"], requested_by=ids["student"], student_id=ids["student"], kind="weekly_report", subject={"student_id": ids["student"]}, input={"week_start": "2026-09-14"}, status="succeeded", result={"outcome": "ok", "summary": "完成"})
            db.add(run); db.flush(); run_id = run.id
        proposal = m.Proposal(run_id=run_id, target_student_id=ids["student"], action_type=action, payload=payload, reason="测试", source_refs=[], base_versions=base, expires_at=m.now() + timedelta(days=1))
        db.add(proposal); db.commit()
        return proposal.id, run_id


def test_run_lifecycle(ctx):
    client, sessions, ids, auth = ctx
    body = {"kind": "weekly_report", "subject": {"student_id": ids["student"]}, "input": {"week_start": "2026-09-14"}, "client_context": {"page": "test"}}
    created = client.post("/api/v1/agent-runs", json=body, headers={**auth["student"], "Idempotency-Key": "run-a"})
    assert created.status_code == 202, created.text
    run_id = created.json()["data"]["run_id"]
    assert client.post("/api/v1/agent-runs", json=body, headers={**auth["student"], "Idempotency-Key": "run-a"}).json()["data"]["run_id"] == run_id
    assert client.get(f"/api/v1/agent-runs/{run_id}", headers=auth["peer"]).status_code == 404
    with sessions() as db:
        db.add(m.AgentRunEvent(run_id=run_id, attempt=1, event_key="started", seq=1, step="search", status="running", message="检索中")); db.commit()
    assert client.get(f"/api/v1/agent-runs/{run_id}/events", headers=auth["student"]).json()["data"]["next_seq"] == 1
    assert client.post(f"/api/v1/agent-runs/{run_id}/cancel", headers=auth["student"], json={"expected_version": 1}).json()["data"]["status"] == "cancelled"
    retry = client.post(f"/api/v1/agent-runs/{run_id}/retry", headers={**auth["student"], "Idempotency-Key": "retry-a"})
    assert retry.status_code == 202, retry.text
    assert retry.json()["data"]["retry_of"] == run_id
    invalid_paper = client.post("/api/v1/agent-runs", json={"kind": "paper_guide", "subject": {"student_id": ids["student"], "paper_id": uid()}, "input": {}, "client_context": {}}, headers={**auth["student"], "Idempotency-Key": "bad-paper"})
    assert invalid_paper.status_code == 422
    invalid_horizon = client.post("/api/v1/agent-runs", json={"kind": "risk_brief", "subject": {"student_id": ids["student"]}, "input": {"horizon_days": 31}, "client_context": {}}, headers={**auth["student"], "Idempotency-Key": "bad-risk"})
    assert invalid_horizon.status_code == 422


def test_proposals_and_actions(ctx):
    client, sessions, ids, auth = ctx
    report_payload = {"week_start": "2026-09-14", "done_items": [], "issues": [], "next_plan": [], "help_needed": []}
    pid, run_id = seed(sessions, ids, "weekly_report.draft", report_payload, [{"type": "weekly_report", "id": None, "version": 0}])
    assert client.get(f"/api/v1/proposals?run_id={run_id}", headers=auth["student"]).json()["data"]["proposals"][0]["id"] == pid
    assert client.get(f"/api/v1/proposals/{pid}", headers=auth["peer"]).status_code == 404
    assert client.get(f"/api/v1/proposals/{pid}", headers=auth["student"]).json()["data"]["can_approve"]
    assert client.post(f"/api/v1/proposals/{pid}/approve", headers={**auth["mentor"], "Idempotency-Key": "no"}, json={"expected_version": 1}).status_code == 403
    approved = client.post(f"/api/v1/proposals/{pid}/approve", headers={**auth["student"], "Idempotency-Key": "report"}, json={"expected_version": 1})
    assert approved.status_code == 200, approved.text
    assert approved.json()["data"]["execution_receipt"]["resource_type"] == "weekly_report"
    assert client.post(f"/api/v1/proposals/{pid}/approve", headers={**auth["student"], "Idempotency-Key": "report"}, json={"expected_version": 1}).status_code == 200
    with sessions() as db:
        assert db.query(m.WeeklyReport).count() == 1 and db.get(m.ProposalExecution, pid)
    rejected, _ = seed(sessions, ids, "weekly_report.draft", report_payload, [{"type": "weekly_report", "id": None, "version": 0}], run_id)
    assert client.post(f"/api/v1/proposals/{rejected}/reject", headers=auth["student"], json={"expected_version": 1, "reason": "不需要"}).json()["data"]["status"] == "rejected"
    with sessions() as db:
        stage = m.Stage(lab_id=ids["lab"], student_id=ids["student"], title="阶段", goal="目标")
        file = m.File(lab_id=ids["lab"], owner_id=ids["student"], client_upload_id=uid(), purpose="paper", object_key="dummy", sha256="a" * 64, size=1, mime="application/pdf", upload_status="uploaded", scan_status="passed")
        report = m.WeeklyReport(lab_id=ids["lab"], student_id=ids["student"], week_start=date(2026, 9, 7), status="submitted", current_revision=1, version=2, done_items=[], issues=[], next_plan=[], help_needed=[])
        db.add_all([stage, file, report]); db.flush()
        paper = m.Paper(lab_id=ids["lab"], owner_id=ids["student"], title="文献", file_id=file.id, visibility="private", ingest_status="ready")
        db.add(paper); db.flush()
        db.add(m.ReportRevision(report_id=report.id, revision=1, content={"done_items": [], "issues": [], "next_plan": [], "help_needed": []})); db.commit()
        stage_id, paper_id, report_id = stage.id, paper.id, report.id
    def apply(action, payload, base, who, key):
        proposal_id, _ = seed(sessions, ids, action, payload, base)
        response = client.post(f"/api/v1/proposals/{proposal_id}/approve", headers={**auth[who], "Idempotency-Key": key}, json={"expected_version": 1})
        assert response.status_code == 200, response.text
        return response.json()["data"]["execution_receipt"]
    tasks = [{"local_key": "a", "title": "任务一", "type": "reading", "stage_id": stage_id}, {"local_key": "b", "title": "任务二", "type": "writing", "stage_id": stage_id, "depends_on_local_keys": ["a"]}]
    receipt = apply("task.create_batch", {"tasks": tasks}, [{"type": "stage", "id": stage_id, "version": 1}], "mentor", "tasks")
    task_id = receipt["local_key_ids"]["a"]
    with sessions() as db:
        assert db.get(m.TaskDependency, (receipt["local_key_ids"]["b"], task_id))
    apply("task.reschedule_batch", {"items": [{"task_id": task_id, "new_due_at": "2026-10-01", "reason": "调整"}]}, [{"type": "task", "id": task_id, "version": 1}], "mentor", "reschedule")
    note = apply("reading_note.draft", {"paper_id": paper_id, "claims": ["结论"], "questions": [], "source_refs": []}, [{"type": "paper", "id": paper_id, "version": 1}], "student", "note")
    feedback = apply("mentor_feedback.draft", {"report_id": report_id, "report_revision": 1, "body": "补充数据"}, [{"type": "weekly_report", "id": report_id, "version": 2}], "mentor", "feedback")
    with sessions() as db:
        assert db.get(m.Task, task_id).version == 2
        assert db.get(m.ReadingNote, note["resource_ids"][0]).status == "draft"
        assert db.get(m.MentorReviewDraft, feedback["resource_ids"][0]).body == "补充数据"


def test_approval_rechecks_source_revision_and_business_version(ctx):
    client, sessions, ids, auth = ctx
    payload = {"week_start": "2026-09-14", "done_items": [], "issues": [], "next_plan": [], "help_needed": []}
    with sessions() as db:
        source = m.Source(lab_id=ids["lab"], owner_id=ids["student"], kind="experiment", entity_id=uid(), visibility="private", active_revision=2)
        db.add(source); db.flush()
        db.add_all([m.SourceRevision(source_id=source.id, revision=1, content_hash="a" * 64, locator_scheme="record_field", text_snapshot="旧内容"), m.SourceRevision(source_id=source.id, revision=2, content_hash="b" * 64, locator_scheme="record_field", text_snapshot="新内容")])
        db.commit(); source_id = source.id
    pid, _ = seed(sessions, ids, "weekly_report.draft", payload, [{"type": "weekly_report", "id": None, "version": 0}])
    with sessions() as db:
        proposal = db.get(m.Proposal, pid)
        proposal.source_refs = [{"source_id": source_id, "source_revision": 1, "locator": {"kind": "record_field", "field": "results"}, "quote": "旧内容"}]
        db.commit()
    response = client.post(f"/api/v1/proposals/{pid}/approve", headers={**auth["student"], "Idempotency-Key": "stale"}, json={"expected_version": 1})
    assert response.status_code == 409 and response.json()["data"]["error_code"] == "SOURCE_STALE"
    with sessions() as db:
        assert db.query(m.WeeklyReport).count() == 0
