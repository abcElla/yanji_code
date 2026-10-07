from sqlalchemy import create_engine, select
from sqlalchemy.orm import Session

from app import models as m
from app.database import Base
from scripts.apply_async_worker_schema import main


def test_scan_removal_migration_restores_only_scan_failures_and_is_idempotent(tmp_path):
    engine = create_engine(f"sqlite:///{tmp_path / 'migration.db'}")
    Base.metadata.create_all(engine)
    with Session(engine) as db:
        user = m.User(username="migration", display_name="student", password_hash="unused")
        lab = m.Lab(name="lab")
        db.add_all([user, lab]); db.flush()
        file = m.File(lab_id=lab.id, owner_id=user.id, client_upload_id=m.uid(), purpose="paper",
                      object_key="unused", sha256="a" * 64, size=1, mime="application/pdf",
                      upload_status="uploaded", scan_status="pending")
        db.add(file); db.flush()
        papers = [m.Paper(lab_id=lab.id, owner_id=user.id, file_id=file.id, title=code,
                          visibility="private", ingest_status="failed", ingest_error_code=code)
                  for code in ("SCAN_PENDING", "SCAN_FAILED", "PAPER_PARSE_FAILED")]
        db.add_all(papers)
        db.add(m.OutboxEvent(event_type="file.scan_requested", payload={"file_id": file.id}))
        db.commit()
        ids = [paper.id for paper in papers]
    main(engine)
    main(engine)
    with Session(engine) as db:
        assert db.scalar(select(m.File)).scan_status == "skipped"
        scan = db.scalar(select(m.OutboxEvent).where(m.OutboxEvent.event_type == "file.scan_requested"))
        assert scan.published_at and scan.locked_until is None
        assert all(db.get(m.Paper, id).ingest_status == "queued" for id in ids[:2])
        assert db.get(m.Paper, ids[2]).ingest_error_code == "PAPER_PARSE_FAILED"
        jobs = db.scalars(select(m.OutboxEvent).where(m.OutboxEvent.event_type == "paper.ingest_requested")).all()
        assert len(jobs) == 2
        assert {job.payload["paper_id"] for job in jobs} == set(ids[:2])
    engine.dispose()
