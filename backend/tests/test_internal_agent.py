import uuid
from datetime import timedelta

from fastapi.testclient import TestClient
from pydantic import SecretStr
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app import models as m
from app.config import settings
from app.database import Base, get_db
from app.main import app
from app.security import hasher


KEY = "test-only-internal-service-key-1234567890"


def uid():
    return str(uuid.uuid4())


def test_internal_agent_lifecycle_and_boundaries():
    original_key = settings.internal_service_key
    settings.internal_service_key = SecretStr(KEY)
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)
    def override_db():
        with sessions() as db:
            yield db
    app.dependency_overrides[get_db] = override_db
    try:
        with sessions() as db:
            lab = m.Lab(name="内部接口测试")
            student = m.User(username="internal_student", display_name="学生", password_hash=hasher.hash("password-123456"))
            db.add_all([lab, student]); db.flush()
            db.add(m.Membership(lab_id=lab.id, user_id=student.id, role="student"))
            file = m.File(lab_id=lab.id, owner_id=student.id, client_upload_id=uid(), purpose="paper", object_key="internal-test", sha256="a" * 64, size=1, mime="application/pdf", upload_status="uploaded", scan_status="passed")
            db.add(file); db.flush()
            paper = m.Paper(lab_id=lab.id, owner_id=student.id, title="检索文献", file_id=file.id, visibility="private", ingest_status="ready")
            db.add(paper); db.flush()
            source = m.Source(lab_id=lab.id, owner_id=student.id, kind="paper", entity_id=paper.id, visibility="private", active_revision=1)
            db.add(source); db.flush()
            paper.source_id = source.id
            db.add(m.SourceRevision(source_id=source.id, revision=1, content_hash="b" * 64, locator_scheme="pdf_page", file_id=file.id, text_snapshot="研究方法与结果"))
            db.add(m.Chunk(source_id=source.id, source_revision=1, chunk_id="c1", text="研究方法与结果", locator={"kind": "pdf_page", "page": 2}))
            db.commit()
            student_id, source_id = student.id, source.id
        with TestClient(app) as client:
            login = client.post("/api/v1/auth/login", json={"username": "internal_student", "password": "password-123456", "installation_id": uid(), "device_label": "test"})
            auth = {"Authorization": "Bearer " + login.json()["data"]["access_token"]}
            def new_run(key):
                response = client.post("/api/v1/agent-runs", headers={**auth, "Idempotency-Key": key}, json={"kind": "weekly_report", "subject": {"student_id": student_id}, "input": {"week_start": "2026-09-14"}, "client_context": {}})
                assert response.status_code == 202, response.text
                return response.json()["data"]["run_id"]
            run_id = new_run("internal-run-a")
            root = f"/internal/v1/runs/{run_id}"
            assert client.post(root + "/claim", json={"worker_id": "worker-a"}).status_code == 401
            service_headers = {"X-Service-Key": KEY}
            claimed = client.post(root + "/claim", headers=service_headers, json={"worker_id": "worker-a"})
            assert claimed.status_code == 200, claimed.text
            lease = claimed.json()["data"]["lease_token"]
            assert claimed.json()["data"]["attempt"] == 1
            assert client.post(root + "/claim", headers=service_headers, json={"worker_id": "worker-b"}).status_code == 409
            headers = {**service_headers, "X-Run-Lease": lease, "X-Run-Attempt": "1"}
            assert client.post(root + "/heartbeat", headers=headers, json={"attempt": 1}).status_code == 200
            context = client.get(root + "/context", headers=headers)
            assert context.status_code == 200, context.text
            assert context.json()["data"]["source_versions"] == [{"source_id": source_id, "revision": 1}]
            found = client.post(root + "/search", headers=headers, json={"query": "研究", "top_k": 3})
            assert found.status_code == 200 and found.json()["data"]["chunks"][0]["chunk_id"] == "c1"
            assert found.json()["data"]["retrieval_mode"] == "lexical"
            opened = client.get(root + f"/sources/{source_id}?revision=1", headers=headers)
            assert opened.status_code == 200 and opened.json()["data"]["excerpt"] == "研究方法与结果"
            event = {"attempt": 1, "event_key": "search-done", "step": "search", "status": "completed", "message": "完成检索"}
            posted = client.post(root + "/events", headers=headers, json=event)
            assert posted.status_code == 200, posted.text
            assert set(posted.json()) == {"code", "data", "message"}
            assert posted.json()["code"] == 0 and posted.json()["message"] == "success"
            assert client.post(root + "/events", headers=headers, json=event).json()["data"]["seq"] == posted.json()["data"]["seq"]
            assert client.post(root + "/events", headers=headers, json={**event, "message": "改写"}).status_code == 409
            draft = {"action_type": "weekly_report.draft", "target_student_id": student_id, "payload": {"week_start": "2026-09-14", "done_items": [], "issues": [], "next_plan": [], "help_needed": []}, "reason": "本周草稿", "source_refs": [], "base_versions": [{"type": "weekly_report", "id": None, "version": 0}], "expires_at": (m.now() + timedelta(days=1)).isoformat()}
            final = {"attempt": 1, "result": {"outcome": "ok", "summary": "已整理资料", "claims": [], "missing_inputs": [], "limitations": []}, "proposal_drafts": [draft]}
            wrong_action = client.post(root + "/finalize", headers=headers, json={**final, "proposal_drafts": [{**draft, "action_type": "task.create_batch"}]})
            assert wrong_action.status_code == 422
            assert set(wrong_action.json()) == {"code", "data", "message"}
            assert wrong_action.json()["code"] == 42200
            bad_ref = {"source_id": uid(), "source_revision": 1, "locator": {"kind": "pdf_page", "page": 1}, "quote": "无来源"}
            forged = client.post(root + "/finalize", headers=headers, json={**final, "result": {**final["result"], "claims": [{"text": "伪造结论", "source_refs": [bad_ref]}]}})
            assert forged.status_code == 404
            done = client.post(root + "/finalize", headers=headers, json=final)
            assert done.status_code == 200, done.text
            proposal_id = done.json()["data"]["proposal_ids"][0]
            assert client.post(root + "/finalize", headers=headers, json=final).json()["data"]["proposal_ids"] == [proposal_id]
            assert client.post(root + "/finalize", headers=headers, json={**final, "result": {**final["result"], "summary": "另一内容"}}).status_code == 409
            assert client.get(f"/api/v1/agent-runs/{run_id}", headers=auth).json()["data"]["status"] == "succeeded"
            assert client.get(f"/api/v1/proposals/{proposal_id}", headers=auth).status_code == 200
            with sessions() as db:
                assert db.get(m.AgentRun, run_id).lease_token_hash != lease
                assert db.query(m.Proposal).count() == 1
            cancelled_id = new_run("internal-run-b")
            cancelled_root = f"/internal/v1/runs/{cancelled_id}"
            active = client.post(cancelled_root + "/claim", headers=service_headers, json={"worker_id": "worker-a"}).json()["data"]
            assert client.post(cancelled_root + "/cancel", headers=auth, json={"expected_version": 2}).status_code == 404
            assert client.post(f"/api/v1/agent-runs/{cancelled_id}/cancel", headers=auth, json={"expected_version": 2}).status_code == 200
            assert client.post(cancelled_root + "/fail", headers={**service_headers, "X-Run-Lease": active["lease_token"]}, json={"attempt": 1, "code": "TIMEOUT", "message": "超时", "retryable": True}).status_code == 409
            expired_id = new_run("internal-run-c")
            expired_root = f"/internal/v1/runs/{expired_id}"
            first = client.post(expired_root + "/claim", headers=service_headers, json={"worker_id": "worker-a"}).json()["data"]
            with sessions() as db:
                run = db.get(m.AgentRun, expired_id)
                run.lease_expiry = m.now() - timedelta(seconds=1)
                db.commit()
            second = client.post(expired_root + "/claim", headers=service_headers, json={"worker_id": "worker-b"}).json()["data"]
            assert second["attempt"] == 2
            assert client.post(expired_root + "/heartbeat", headers={**service_headers, "X-Run-Lease": first["lease_token"]}, json={"attempt": 1}).status_code == 409
            failure = {"attempt": 2, "code": "MODEL_TIMEOUT", "message": "模型超时", "retryable": True}
            failed = client.post(expired_root + "/fail", headers={**service_headers, "X-Run-Lease": second["lease_token"]}, json=failure)
            assert failed.status_code == 200 and failed.json()["data"]["status"] == "failed"
            assert client.post(expired_root + "/fail", headers={**service_headers, "X-Run-Lease": second["lease_token"]}, json=failure).status_code == 200
            stale_id = new_run("internal-run-d")
            stale_root = f"/internal/v1/runs/{stale_id}"
            stale_claim = client.post(stale_root + "/claim", headers=service_headers, json={"worker_id": "worker-c"}).json()["data"]
            stale_headers = {**service_headers, "X-Run-Lease": stale_claim["lease_token"], "X-Run-Attempt": "1"}
            assert client.get(stale_root + "/context", headers=stale_headers).status_code == 200
            with sessions() as db:
                db.get(m.Source, source_id).revoked_at = m.now()
                db.commit()
            assert client.post(stale_root + "/search", headers=stale_headers, json={"query": "研究"}).status_code == 409
    finally:
        app.dependency_overrides.clear()
        settings.internal_service_key = original_key
        engine.dispose()
