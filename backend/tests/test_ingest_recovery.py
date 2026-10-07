import io
import zipfile
from app import models as m, worker
from app.config import settings


def test_queued_paper_recovers_missing_event_and_parses(contract_env, tmp_path, monkeypatch):
    sessions, client, ids = contract_env
    monkeypatch.setattr(settings, "storage_root", str(tmp_path))
    monkeypatch.setattr(worker, "SessionLocal", sessions)
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        archive.writestr("[Content_Types].xml", "<Types/>")
        archive.writestr("word/document.xml", '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>恢复文献解析</w:t></w:r></w:p></w:body></w:document>')
    response = client.post("/api/v1/files", headers={"Idempotency-Key": "recover-docx"}, data={"purpose":"paper","lab_id":ids["lab"],"client_upload_id":m.uid()},
                           files={"file":("recovery.docx",buffer.getvalue(),"application/vnd.openxmlformats-officedocument.wordprocessingml.document")})
    assert response.status_code == 201
    created = client.post("/api/v1/papers", json={"file_id":response.json()["data"]["file_id"],"title":"恢复测试","visibility":"private"}).json()["data"]
    with sessions() as db:
        db.query(m.OutboxEvent).filter_by(event_type="paper.ingest_requested").delete(); db.commit()
    assert worker.process_once(("paper.ingest_requested",))  # Repair missing event.
    assert worker.process_once(("paper.ingest_requested",))  # Parse it.
    assert not worker.process_once(("paper.ingest_requested",))
    with sessions() as db:
        paper = db.get(m.Paper, created["paper_id"])
        assert paper.ingest_status == "ready" and paper.source_id
        assert db.query(m.SourceRevision).count() == 1
        assert db.query(m.Chunk).count() == 1
