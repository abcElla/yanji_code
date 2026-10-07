import uuid
import pytest
from app import storage
from test_minio_storage import FakeMinio
from pathlib import Path

from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app import models as m
from app.config import settings
from app.database import Base, get_db
from app.main import app
from app.security import hasher


def uid():
    return str(uuid.uuid4())


@pytest.mark.parametrize("backend", ["local", "minio"])
def test_file_paper_source_lifecycle(tmp_path, monkeypatch, backend):
    monkeypatch.setattr(settings, "storage_backend", backend)
    client_storage = FakeMinio()
    monkeypatch.setattr(storage, "minio_client", lambda: client_storage)
    previous_root = settings.storage_root
    settings.storage_root = str(tmp_path / "private")
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)

    def override_db():
        with sessions() as db:
            yield db

    app.dependency_overrides[get_db] = override_db
    try:
        with sessions() as db:
            lab = m.Lab(name="文件测试")
            owner = m.User(username="file_owner", display_name="文件主人", password_hash=hasher.hash("password-123456"))
            peer = m.User(username="file_peer", display_name="组员", password_hash=hasher.hash("password-123456"))
            outsider = m.User(username="file_outsider", display_name="外人", password_hash=hasher.hash("password-123456"))
            db.add_all([lab, owner, peer, outsider])
            db.flush()
            db.add_all([m.Membership(lab_id=lab.id, user_id=user.id, role="student") for user in (owner, peer)])
            db.commit()
            lab_id = lab.id
        with TestClient(app) as client:
            def auth(name):
                response = client.post("/api/v1/auth/login", json={"username": name, "password": "password-123456", "installation_id": uid(), "device_label": "test"})
                assert response.status_code == 200
                return {"Authorization": "Bearer " + response.json()["data"]["access_token"]}

            own, peer, outsider = auth("file_owner"), auth("file_peer"), auth("file_outsider")
            upload_id = uid()
            payload = b"%PDF-1.4\n1 0 obj\n<<>>\nendobj\n%%EOF\n"

            def upload(content=payload, key="one"):
                return client.post("/api/v1/files", headers={**own, "Idempotency-Key": key}, data={"purpose": "paper", "lab_id": lab_id, "client_upload_id": upload_id}, files={"file": ("paper.pdf", content, "application/pdf")})

            first = upload()
            assert first.status_code == 201, first.text
            file_id = first.json()["data"]["file_id"]
            assert first.json()["data"]["scan_status"] == "skipped"
            assert upload().json()["data"]["file_id"] == file_id
            assert upload(b"%PDF-1.4 changed", "two").status_code == 409
            assert client.get(f"/api/v1/files/{file_id}", headers=peer).status_code == 404
            downloaded = client.get(f"/api/v1/files/{file_id}/download", headers=own)
            assert downloaded.status_code == 200 and downloaded.content == payload
            assert downloaded.headers["cache-control"] == "no-store"
            assert client.get(f"/api/v1/files/{file_id}/download", headers=outsider).status_code == 404
            if backend == "local":
                assert len(list(Path(settings.storage_root).rglob("*"))) >= 2
            else:
                assert len(client_storage.objects) == 1
                assert all(not path.exists() for path in client_storage.downloads)

            created = client.post("/api/v1/papers", headers=own, json={"file_id": file_id, "title": "测试文献", "visibility": "lab"})
            assert created.status_code == 202, created.text
            paper_id = created.json()["data"]["paper_id"]
            assert client.get(f"/api/v1/papers/{paper_id}", headers=peer).status_code == 200
            assert client.get(f"/api/v1/files/{file_id}/download", headers=peer).content == payload
            with sessions() as db:
                assert not db.query(m.OutboxEvent).filter_by(event_type="file.scan_requested").count()
            assert client.get(f"/api/v1/papers/{paper_id}", headers=outsider).status_code == 404
            assert client.get("/api/v1/papers?keyword=测试", headers=peer).json()["data"]["papers"][0]["id"] == paper_id
            assert client.post(f"/api/v1/papers/{paper_id}/reingest", headers=own, json={"expected_version": 1}).status_code == 409

            with sessions() as db:
                paper = db.get(m.Paper, paper_id)
                paper.ingest_status = "ready"
                source = m.Source(lab_id=lab_id, owner_id=paper.owner_id, kind="paper", entity_id=paper.id, visibility="lab", active_revision=1)
                db.add(source)
                db.flush()
                paper.source_id = source.id
                db.add(m.SourceRevision(source_id=source.id, revision=1, content_hash="a" * 64, locator_scheme="pdf_page", file_id=file_id, text_snapshot="原文摘录"))
                db.commit()
                source_id = source.id
            assert client.get(f"/api/v1/sources/{source_id}", headers=peer).json()["data"]["excerpt"] == "原文摘录"
            assert client.get(f"/api/v1/sources/{source_id}?revision=2", headers=own).status_code == 404
            assert client.get(f"/api/v1/sources/{source_id}", headers=outsider).status_code == 404
            job = client.post(f"/api/v1/papers/{paper_id}/reingest", headers=own, json={"expected_version": 1})
            assert job.status_code == 202 and job.json()["data"]["version"] == 2
            assert client.request("DELETE", f"/api/v1/papers/{paper_id}", headers=own, json={"expected_version": 1}).status_code == 409
            assert client.request("DELETE", f"/api/v1/papers/{paper_id}", headers=peer, json={"expected_version": 2}).status_code == 404
            assert client.request("DELETE", f"/api/v1/papers/{paper_id}", headers=own, json={"expected_version": 2}).status_code == 200
            assert client.get(f"/api/v1/sources/{source_id}", headers=peer).status_code == 404
            assert client.get(f"/api/v1/papers/{paper_id}", headers=own).status_code == 404
    finally:
        app.dependency_overrides.clear()
        settings.storage_root = previous_root
        engine.dispose()
