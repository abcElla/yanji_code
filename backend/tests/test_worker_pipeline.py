import hashlib
import zipfile
from pathlib import Path
import pytest

from sqlalchemy import create_engine, select
from sqlalchemy.orm import sessionmaker

from app import models as m
from app.config import settings
from app.database import Base
from app import worker
from app import storage
from test_minio_storage import FakeMinio
from app.internal_schemas import FinalizeIn
from app.schemas import EvidenceRef
from app.errors import AppError
from app.service.stage_task import StageTaskService


@pytest.mark.parametrize("backend", ["local", "minio"])
def test_direct_ingest_and_unconfigured_agent(tmp_path, monkeypatch, backend):
    monkeypatch.setattr(settings, "storage_backend", backend)
    client_storage = FakeMinio()
    monkeypatch.setattr(storage, "minio_client", lambda: client_storage)
    monkeypatch.setattr(settings, "agent_execution_mode", "internal")
    engine = create_engine(f"sqlite:///{tmp_path / 'worker.db'}")
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)
    monkeypatch.setattr(worker, "SessionLocal", sessions)
    monkeypatch.setattr(settings, "storage_root", str(tmp_path))
    monkeypatch.setattr(settings, "agent_model_url", "")
    monkeypatch.setattr(settings, "agent_model_name", "")
    monkeypatch.setattr(settings, "agent_model_key", None)

    path = Path(settings.storage_root) / "paper.docx"
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("[Content_Types].xml", "<Types/>")
        archive.writestr("word/document.xml", '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>' + '实验观察结果' * 12000 + '文献尾部结论' + '</w:t></w:r></w:p></w:body></w:document>')
    if backend == "minio":
        storage.put_file(path.name, path, "application/vnd.openxmlformats-officedocument.wordprocessingml.document")
    with sessions() as db:
        student = m.User(username="worker_student", display_name="学生", password_hash="unused")
        lab = m.Lab(name="Worker 实验室")
        db.add_all([student, lab]); db.flush()
        db.add(m.Membership(user_id=student.id, lab_id=lab.id, role="student"))
        file = m.File(lab_id=lab.id, owner_id=student.id, client_upload_id=m.uid(),
                      purpose="paper", object_key=path.name, sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
                      size=path.stat().st_size, mime="application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                      upload_status="uploaded", scan_status="skipped")
        db.add(file); db.flush()
        paper = m.Paper(lab_id=lab.id, owner_id=student.id, title="研究材料", file_id=file.id,
                        visibility="private", ingest_status="queued")
        db.add(paper); db.flush()
        run = m.AgentRun(lab_id=lab.id, student_id=student.id, requested_by=student.id,
                         kind="research_qa", subject={"student_id": student.id}, input={"question": "结论是什么"})
        db.add(run); db.flush()
        db.add_all([m.OutboxEvent(event_type="paper.ingest_requested", payload={"paper_id": paper.id, "file_id": file.id, "revision": 1}),
                    m.OutboxEvent(event_type="agent_run.requested", payload={"run_id": run.id})])
        db.commit()
        ids = file.id, paper.id, run.id

    assert worker.process_once(("agent_run.requested",))
    with sessions() as db:
        assert db.get(m.File, ids[0]).scan_status == "skipped"
        assert db.get(m.Paper, ids[1]).ingest_status == "queued"
    assert worker.process_once(("paper.ingest_requested",))
    with sessions() as db:
        file, paper, run = db.get(m.File, ids[0]), db.get(m.Paper, ids[1]), db.get(m.AgentRun, ids[2])
        assert file.scan_status == "skipped"
        assert paper.ingest_status == "ready" and paper.source_id
        assert db.scalar(select(m.Chunk).where(m.Chunk.source_id == paper.source_id)).text.startswith("实验观察结果")
        revision = db.scalar(select(m.SourceRevision).where(m.SourceRevision.source_id == paper.source_id))
        assert len(revision.text_snapshot.encode()) > 65535
        assert revision.text_snapshot.endswith("文献尾部结论")
        ref = EvidenceRef(source_id=paper.source_id, source_revision=1,
                          locator={"kind": "docx_paragraph", "paragraph": 1}, quote="文献尾部结论")
        service = StageTaskService(db, db.get(m.User, paper.owner_id))
        service._validate_evidence([ref], paper.lab_id)
        with pytest.raises(AppError):
            service._validate_evidence([ref.model_copy(update={"quote": "编造的引用"})], paper.lab_id)
        assert run.status == "failed" and run.error["code"] == "MODEL_NOT_CONFIGURED"
        assert all(event.published_at for event in db.scalars(select(m.OutboxEvent)))

    with sessions() as db:
        old = db.get(m.AgentRun, ids[2])
        fresh = m.AgentRun(lab_id=old.lab_id, student_id=old.student_id,
                           requested_by=old.requested_by, kind="research_qa",
                           subject=old.subject, input=old.input)
        db.add(fresh); db.flush()
        db.add(m.OutboxEvent(event_type="agent_run.requested", payload={"run_id": fresh.id}))
        db.commit()
        fresh_id = fresh.id
    monkeypatch.setattr(worker, "model_result", lambda context: FinalizeIn.model_validate({
        "attempt": context["attempt"], "result": {"outcome": "insufficient_evidence",
        "summary": "当前没有足够资料", "claims": [], "missing_inputs": ["研究资料"], "limitations": []},
        "proposal_drafts": []}))
    assert worker.process_once()
    with sessions() as db:
        completed = db.get(m.AgentRun, fresh_id)
        assert completed.status == "succeeded"
        assert completed.result["outcome"] == "insufficient_evidence"
        assert db.scalar(select(m.AgentRunEvent).where(m.AgentRunEvent.run_id == fresh_id,
                                                       m.AgentRunEvent.step == "completed")) is not None


@pytest.mark.parametrize("file_status", ["skipped", "pending", "failed"])
def test_ingest_without_scanning_marks_unreadable_file(tmp_path, monkeypatch, file_status):
    engine = create_engine(f"sqlite:///{tmp_path / 'worker.db'}")
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)
    monkeypatch.setattr(worker, "SessionLocal", sessions)
    monkeypatch.setattr(settings, "storage_root", str(tmp_path))
    path = tmp_path / "invalid.pdf"
    path.write_bytes(b"%PDF-1.4\ninvalid")
    with sessions() as db:
        student, lab = m.User(username="s", display_name="student", password_hash="unused"), m.Lab(name="lab")
        db.add_all([student, lab]); db.flush()
        file = m.File(lab_id=lab.id, owner_id=student.id, client_upload_id=m.uid(), purpose="paper",
                      object_key=path.name, sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
                      size=path.stat().st_size, mime="application/pdf", upload_status="uploaded", scan_status=file_status)
        db.add(file); db.flush()
        paper = m.Paper(lab_id=lab.id, owner_id=student.id, title="invalid", file_id=file.id, visibility="private")
        db.add(paper); db.flush()
        db.add(m.OutboxEvent(event_type="paper.ingest_requested", payload={"paper_id": paper.id, "file_id": file.id, "revision": 1}))
        db.commit()
        paper_id = paper.id
    assert worker.process_once(("paper.ingest_requested",))
    with sessions() as db:
        paper = db.get(m.Paper, paper_id)
        assert paper.ingest_status == "failed" and paper.ingest_error_code == "PAPER_PARSE_FAILED"
    engine.dispose()


def test_ingest_rejects_changed_bytes(tmp_path):
    path = tmp_path / "file.pdf"
    path.write_bytes(b"changed")
    file = m.File(size=7, sha256=hashlib.sha256(b"original").hexdigest())
    with pytest.raises(worker.WorkerFailure) as error:
        worker.verify_file(path, file)
    assert error.value.code == "FILE_CHANGED"
