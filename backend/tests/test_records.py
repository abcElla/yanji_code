import uuid
import json
from datetime import datetime, timezone, timedelta
from datetime import date

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app import models as m
from app.config import settings
from pydantic import SecretStr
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
        lab = m.Lab(name="记录测试")
        student = m.User(username="record_student", display_name="学生", password_hash=hasher.hash("password-123456"))
        mentor = m.User(username="record_mentor", display_name="导师", password_hash=hasher.hash("password-123456"))
        stranger = m.User(username="record_stranger", display_name="其他学生", password_hash=hasher.hash("password-123456"))
        db.add_all([lab, student, mentor, stranger]); db.flush()
        db.add_all([m.Membership(lab_id=lab.id, user_id=student.id, role="student"), m.Membership(lab_id=lab.id, user_id=mentor.id, role="mentor"), m.Membership(lab_id=lab.id, user_id=stranger.id, role="student"), m.Mentorship(lab_id=lab.id, mentor_id=mentor.id, student_id=student.id)])
        task = m.Task(lab_id=lab.id, student_id=student.id, title="实验任务", description="", type="experiment", priority=2, acceptance_criteria=[], dependency_ids=[], created_by=student.id)
        file = m.File(lab_id=lab.id, owner_id=student.id, client_upload_id=uid(), purpose="experiment", object_key="record-test", sha256="a" * 64, size=10, mime="image/png", upload_status="uploaded", scan_status="passed")
        paper_file = m.File(lab_id=lab.id, owner_id=student.id, client_upload_id=uid(), purpose="paper", object_key="paper-test", sha256="b" * 64, size=10, mime="application/pdf", upload_status="uploaded", scan_status="passed")
        db.add_all([task, file, paper_file]); db.flush()
        paper = m.Paper(lab_id=lab.id, owner_id=student.id, title="已解析文献", file_id=paper_file.id, visibility="private", ingest_status="ready")
        db.add(paper); db.commit()
        ids = {"lab": lab.id, "student": student.id, "mentor": mentor.id, "stranger": stranger.id, "task": task.id, "file": file.id, "paper": paper.id}
    with TestClient(app) as client:
        def login(name):
            response = client.post("/api/v1/auth/login", json={"username": name, "password": "password-123456", "installation_id": uid(), "device_label": "test"})
            assert response.status_code == 200
            return {"Authorization": "Bearer " + response.json()["data"]["access_token"]}
        auth = {"student": login("record_student"), "mentor": login("record_mentor"), "stranger": login("record_stranger")}
        yield client, sessions, ids, auth
    app.dependency_overrides.clear(); engine.dispose()


def test_experiment_and_note_revision_lifecycle(ctx):
    client, sessions, ids, auth = ctx
    experiment_body = {"task_id": ids["task"], "purpose": "验证算法", "parameters": {"lr": 0.1}, "steps": ["训练", "评估"], "results": "准确率达到90%", "reflection": "继续验证", "file_ids": [ids["file"]], "visibility": "mentors"}
    created = client.post("/api/v1/experiments", headers=auth["student"], json=experiment_body)
    assert created.status_code == 201, created.text
    experiment_id = created.json()["data"]["id"]
    assert client.get(f"/api/v1/experiments/{experiment_id}", headers=auth["mentor"]).status_code == 404
    confirmed = client.post(f"/api/v1/experiments/{experiment_id}/confirm", headers=auth["student"], json={"expected_version": 1})
    assert confirmed.status_code == 200, confirmed.text
    experiment_source = confirmed.json()["data"]["source_id"]
    assert client.get(f"/api/v1/experiments/{experiment_id}", headers=auth["mentor"]).status_code == 200
    assert client.get(f"/api/v1/experiments/{experiment_id}", headers=auth["stranger"]).status_code == 404
    editable = {key: value for key, value in experiment_body.items() if key not in {"task_id", "visibility"}}
    edited = client.patch(f"/api/v1/experiments/{experiment_id}", headers=auth["student"], json={**editable, "expected_version": 2, "results": "准确率达到92%"})
    assert edited.status_code == 200 and edited.json()["data"]["revision"] == 2
    old = client.get(f"/api/v1/experiments/{experiment_id}?revision=1", headers=auth["student"])
    assert old.json()["data"]["results"] == "准确率达到90%" and old.json()["data"]["confirmed_at"]
    reconfirmed = client.post(f"/api/v1/experiments/{experiment_id}/confirm", headers=auth["student"], json={"expected_version": 3})
    assert reconfirmed.status_code == 200 and reconfirmed.json()["data"]["source_id"] == experiment_source
    with sessions() as db:
        assert db.get(m.Source, experiment_source).active_revision == 2
        assert db.query(m.SourceRevision).filter_by(source_id=experiment_source).count() == 2

    ref = {"source_id": experiment_source, "source_revision": 2, "locator": {"kind": "record_field", "field": "results"}, "quote": "准确率达到92%"}
    note_body = {"paper_id": ids["paper"], "task_id": ids["task"], "claims": ["方法有效"], "questions": ["能否泛化"], "source_refs": [ref]}
    note = client.post("/api/v1/notes", headers=auth["student"], json=note_body)
    assert note.status_code == 201, note.text
    note_id = note.json()["data"]["id"]
    assert client.get(f"/api/v1/notes/{note_id}", headers=auth["mentor"]).status_code == 404
    note_confirmed = client.post(f"/api/v1/notes/{note_id}/confirm", headers=auth["student"], json={"expected_version": 1})
    assert note_confirmed.status_code == 200, note_confirmed.text
    note_source = note_confirmed.json()["data"]["source_id"]
    assert client.get(f"/api/v1/notes/{note_id}", headers=auth["mentor"]).status_code == 200
    note_editable = {key: value for key, value in note_body.items() if key not in {"paper_id", "task_id"}}
    patched = client.patch(f"/api/v1/notes/{note_id}", headers=auth["student"], json={**note_editable, "expected_version": 2, "claims": ["更新结论"]})
    assert patched.status_code == 200 and patched.json()["data"]["status"] == "draft"
    assert client.get(f"/api/v1/notes/{note_id}?revision=1", headers=auth["student"]).json()["data"]["claims"] == ["方法有效"]
    assert client.post(f"/api/v1/notes/{note_id}/confirm", headers=auth["student"], json={"expected_version": 3}).json()["data"]["source_id"] == note_source


def test_weekly_report_review_and_review_draft(ctx):
    client, sessions, ids, auth = ctx
    content = {"done_items": [{"id": uid(), "text": "完成实验", "origin": "human", "source_refs": []}], "issues": [], "next_plan": [], "help_needed": []}
    report = client.post("/api/v1/weekly-reports", headers=auth["student"], json={"week_start": "2026-09-14", **content})
    assert report.status_code == 201, report.text
    report_id = report.json()["data"]["id"]
    assert client.get(f"/api/v1/weekly-reports/{report_id}", headers=auth["mentor"]).status_code == 404
    listing = client.get(f"/api/v1/weekly-reports?student_id={ids['student']}&limit=1", headers=auth["mentor"])
    assert listing.status_code == 200 and listing.json()["data"]["reports"] == []
    edited = client.patch(f"/api/v1/weekly-reports/{report_id}", headers=auth["student"], json={"expected_version": 1, **{**content, "issues": [{"id": uid(), "text": "样本不足", "origin": "human", "source_refs": []}]}})
    assert edited.status_code == 200 and edited.json()["data"]["revision"] == 2
    submitted = client.post(f"/api/v1/weekly-reports/{report_id}/submit", headers={**auth["student"], "Idempotency-Key": "submit-report"}, json={"expected_version": 2})
    assert submitted.status_code == 200 and submitted.json()["data"]["status"] == "submitted"
    assert client.post(f"/api/v1/weekly-reports/{report_id}/submit", headers={**auth["student"], "Idempotency-Key": "submit-report"}, json={"expected_version": 2}).status_code == 200
    assert client.get(f"/api/v1/weekly-reports/{report_id}?revision=1", headers=auth["mentor"]).json()["data"]["issues"] == []
    review = client.post(f"/api/v1/weekly-reports/{report_id}/reviews", headers=auth["mentor"], json={"expected_version": 3, "report_revision": 2, "decision": "changes_requested", "body": "请补充样本"})
    assert review.status_code == 200, review.text
    assert review.json()["data"]["report"]["status"] == "changes_requested"
    changed = client.patch(f"/api/v1/weekly-reports/{report_id}", headers=auth["student"], json={"expected_version": 4, **content})
    assert changed.status_code == 200 and changed.json()["data"]["status"] == "draft"
    assert client.post(f"/api/v1/weekly-reports/{report_id}/submit", headers={**auth["student"], "Idempotency-Key": "resubmit"}, json={"expected_version": 5}).status_code == 200
    with sessions() as db:
        draft = m.MentorReviewDraft(lab_id=ids["lab"], report_id=report_id, report_revision=3, mentor_id=ids["mentor"], body="初稿", version=1)
        db.add(draft); db.commit(); draft_id = draft.id
    assert client.get(f"/api/v1/review-drafts/{draft_id}", headers=auth["student"]).status_code == 404
    assert client.get(f"/api/v1/review-drafts/{draft_id}", headers=auth["mentor"]).json()["data"]["body"] == "初稿"
    updated_draft = client.patch(f"/api/v1/review-drafts/{draft_id}", headers=auth["mentor"], json={"expected_version": 1, "body": "修改后的反馈"})
    assert updated_draft.status_code == 200 and updated_draft.json()["data"]["version"] == 2
    reviewed = client.post(f"/api/v1/weekly-reports/{report_id}/reviews", headers=auth["mentor"], json={"expected_version": 6, "report_revision": 3, "decision": "reviewed", "body": "通过"})
    assert reviewed.status_code == 200 and len(reviewed.json()["data"]["report"]["reviews"]) == 2
    stale = client.patch(f"/api/v1/review-drafts/{draft_id}", headers=auth["mentor"], json={"expected_version": 2, "body": "再次修改"})
    assert stale.status_code == 409


def test_weekly_context_time_boundaries_sources_and_approval(ctx, monkeypatch):
    client, sessions, ids, auth = ctx
    key = "weekly-integration-test-key-" + "x" * 32
    monkeypatch.setattr(settings, "internal_service_key", SecretStr(key))
    monday = datetime(2026, 10, 4, 16, tzinfo=timezone.utc)  # Shanghai Monday 00:00
    records = []
    for index, confirmed_at in enumerate([monday - timedelta(seconds=1), monday,
                                         monday + timedelta(days=7) - timedelta(seconds=1),
                                         monday + timedelta(days=7)]):
        body = {"purpose": "边界实验", "parameters": {}, "steps": [],
                "results": f"准确率{90 + index}%\n样本数量100", "reflection": "", "file_ids": [], "visibility": "mentors"}
        created = client.post("/api/v1/experiments", headers=auth["student"], json=body).json()["data"]
        confirmed = client.post(f"/api/v1/experiments/{created['id']}/confirm", headers=auth["student"],
                                json={"expected_version": 1}).json()["data"]
        with sessions() as db:
            rev = db.query(m.ExperimentRevision).filter_by(experiment_id=created["id"], revision=1).one()
            rev.confirmed_at = confirmed_at
            db.commit()
        records.append(confirmed)
    ref = {"source_id": records[1]["source_id"], "source_revision": 1,
           "locator": {"kind": "record_field", "field": "results"}, "quote": "准确率91%\n样本数量100"}
    note = client.post("/api/v1/notes", headers=auth["student"], json={"paper_id": ids["paper"],
        "claims": ["方法稳定"], "questions": [], "source_refs": [ref]})
    assert note.status_code == 201, note.text
    note_id = note.json()["data"]["id"]
    confirmed_note = client.post(f"/api/v1/notes/{note_id}/confirm", headers=auth["student"], json={"expected_version": 1})
    assert confirmed_note.status_code == 200, confirmed_note.text
    with sessions() as db:
        db.query(m.ReadingNoteRevision).filter_by(note_id=note_id, revision=1).one().confirmed_at = monday
        db.commit()
    created_run = client.post("/api/v1/agent-runs", headers={**auth["student"], "Idempotency-Key": "weekly-context"},
        json={"kind": "weekly_report", "subject": {"student_id": ids["student"]}, "input": {"week_start": "2026-10-05"}})
    assert created_run.status_code == 202, created_run.text
    run_id = created_run.json()["data"]["run_id"]
    root = f"/internal/v1/runs/{run_id}"
    claim = client.post(root + "/claim", headers={"X-Service-Key": key}, json={"worker_id": "java-test"}).json()["data"]
    headers = {"X-Service-Key": key, "X-Run-Lease": claim["lease_token"], "X-Run-Attempt": str(claim["attempt"])}
    context = client.get(root + "/context", headers=headers).json()["data"]
    assert {x["id"] for x in context["confirmed_experiments"]} == {records[1]["id"], records[2]["id"]}
    for record in context["confirmed_experiments"] + context["confirmed_notes"]:
        assert datetime.fromisoformat(record["confirmed_at"]).tzinfo is not None
        assert {"source_id": record["source_id"], "revision": record["source_revision"]} in context["source_versions"]
    assert context["confirmed_notes"][0]["source_id"] == confirmed_note.json()["data"]["source_id"]
    assert records[0]["source_id"] not in {x["source_id"] for x in context["source_versions"]}
    assert records[3]["source_id"] not in {x["source_id"] for x in context["source_versions"]}
    chunks = client.post(root + "/search", headers=headers, json={"query": "准确率", "top_k": 10, "source_kinds": ["experiment"]}).json()["data"]["chunks"]
    assert {x["source_id"] for x in chunks} == {records[1]["source_id"], records[2]["source_id"]}
    locator = json.dumps(ref["locator"])
    opened = client.get(root + f"/sources/{ref['source_id']}", headers=headers, params={"revision": 1, "locator": locator})
    assert opened.status_code == 200 and opened.json()["data"]["excerpt"] == ref["quote"]
    public = client.get(f"/api/v1/sources/{ref['source_id']}", headers=auth["student"], params={"revision": 1, "locator": locator})
    assert public.status_code == 200 and public.json()["data"]["excerpt"] == ref["quote"]
    missing_field = client.get(root + f"/sources/{ref['source_id']}", headers=headers,
                              params={"locator": json.dumps({"kind": "record_field", "field": "missing"})})
    assert missing_field.status_code == 404
    draft = {"action_type": "weekly_report.draft", "target_student_id": ids["student"],
        "payload": {"week_start": "2026-10-05", "done_items": [{"id": uid(), "text": "本周完成实验",
            "origin": "agent", "source_refs": [ref]}], "issues": [], "next_plan": [], "help_needed": []},
        "reason": "确认记录生成草稿", "source_refs": [ref],
        "base_versions": [{"type": "weekly_report", "id": None, "version": 0}],
        "expires_at": (m.now() + timedelta(days=1)).isoformat()}
    final = client.post(root + "/finalize", headers=headers, json={"attempt": claim["attempt"],
        "result": {"outcome": "ok", "summary": "本周实验总结", "claims": [{"text": "准确率91%", "source_refs": [ref]}]},
        "proposal_drafts": [draft]})
    assert final.status_code == 200, final.text
    proposal_id = final.json()["data"]["proposal_ids"][0]
    approved = client.post(f"/api/v1/proposals/{proposal_id}/approve", headers={**auth["student"], "Idempotency-Key": "approve-weekly-context"},
                           json={"expected_version": 1})
    assert approved.status_code == 200, approved.text
    assert approved.json()["data"]["execution_receipt"]["status"] == "draft"
    with sessions() as db:
        assert db.query(m.WeeklyReport).one().status == "draft"
        db.get(m.Source, ref["source_id"]).revoked_at = m.now()
        db.commit()
    assert client.get(f"/api/v1/sources/{ref['source_id']}", headers=auth["student"]).status_code == 404
    assert client.get(root + "/context", headers=headers).status_code == 409


def test_record_chunk_backfill_is_idempotent_and_preserves_confirmation(ctx):
    from scripts.backfill_record_chunks import backfill
    client, sessions, ids, auth = ctx
    created = client.post("/api/v1/experiments", headers=auth["student"], json={"purpose": "测试",
        "parameters": {}, "steps": [], "results": "可追溯结果", "reflection": "", "file_ids": []}).json()["data"]
    confirmed = client.post(f"/api/v1/experiments/{created['id']}/confirm", headers=auth["student"], json={"expected_version": 1}).json()["data"]
    with sessions() as db:
        rev = db.query(m.ExperimentRevision).filter_by(experiment_id=created["id"]).one()
        original_time = rev.confirmed_at
        original_snapshot = db.query(m.SourceRevision).filter_by(source_id=confirmed["source_id"]).one().text_snapshot
        db.query(m.Chunk).filter_by(source_id=confirmed["source_id"]).delete()
        db.commit()
        assert backfill(db) > 0
        db.commit()
        assert backfill(db) == 0
        assert rev.confirmed_at == original_time
        assert db.query(m.SourceRevision).filter_by(source_id=confirmed["source_id"]).one().text_snapshot == original_snapshot


def test_context_preserves_missing_time_and_uses_actual_source_revision(ctx):
    from app.service.internal_agent import InternalAgentService
    client, sessions, ids, auth = ctx
    created = client.post("/api/v1/experiments", headers=auth["student"], json={"purpose": "历史记录",
        "parameters": {}, "steps": [], "results": "已保存事实", "reflection": "", "file_ids": []}).json()["data"]
    confirmed = client.post(f"/api/v1/experiments/{created['id']}/confirm", headers=auth["student"], json={"expected_version": 1}).json()["data"]
    with sessions() as db:
        db.query(m.ExperimentRevision).filter_by(experiment_id=created["id"]).one().confirmed_at = None
        source = db.get(m.Source, confirmed["source_id"])
        saved = db.query(m.SourceRevision).filter_by(source_id=source.id, revision=1).one()
        db.add(m.SourceRevision(source_id=source.id, revision=7, content_hash=saved.content_hash,
            locator_scheme=saved.locator_scheme, text_snapshot=saved.text_snapshot))
        source.active_revision = 7
        run = m.AgentRun(lab_id=ids["lab"], student_id=ids["student"], requested_by=ids["student"],
            kind="weekly_report", subject={"student_id": ids["student"]}, input={"week_start": "2026-10-05"})
        db.add(run); db.commit()
        service = InternalAgentService(db)
        claim = service.claim(run.id, "metadata-test")
        context = service.context(run.id, claim["attempt"], claim["lease_token"])
        record = context["confirmed_experiments"][0]
        assert record["confirmed_at"] is None
        assert record["revision"] == 1 and record["source_revision"] == 7
        assert {"source_id": source.id, "revision": 7} in context["source_versions"]
