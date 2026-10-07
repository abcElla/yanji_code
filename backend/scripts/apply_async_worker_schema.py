"""Upgrade worker schema and restore ingestion after removing security scanning."""
from sqlalchemy import inspect, select, text, update
from sqlalchemy.orm import Session

from app import models as m
from app.database import engine


def main(bind=engine):
    with bind.begin() as connection:
        columns = {column["name"] for column in inspect(connection).get_columns("outbox_events")}
        for name in ("next_attempt_at", "locked_until"):
            if name not in columns:
                kind = "DATETIME(6)" if connection.dialect.name == "mysql" else "DATETIME"
                connection.execute(text(f"ALTER TABLE outbox_events ADD COLUMN {name} {kind} NULL"))
        if connection.dialect.name == "mysql":
            snapshot = next(c for c in inspect(connection).get_columns("source_revisions")
                            if c["name"] == "text_snapshot")
            if str(snapshot["type"]).upper() != "LONGTEXT":
                connection.execute(text("ALTER TABLE source_revisions MODIFY COLUMN text_snapshot LONGTEXT NULL"))
    with Session(bind) as db:
        db.execute(update(m.File).values(scan_status="skipped"))
        db.execute(update(m.OutboxEvent).where(
            m.OutboxEvent.event_type == "file.scan_requested",
            m.OutboxEvent.published_at.is_(None)).values(
                published_at=m.now(), locked_until=None, next_attempt_at=None))
        existing = {event.payload.get("paper_id"): event for event in db.scalars(
            select(m.OutboxEvent).where(m.OutboxEvent.event_type == "paper.ingest_requested",
                                       m.OutboxEvent.published_at.is_(None)))}
        recovered = 0
        queued = 0
        for paper in db.scalars(select(m.Paper).where(m.Paper.revoked_at.is_(None))):
            if paper.ingest_status == "failed" and paper.ingest_error_code in {
                    "SCAN_PENDING", "SCAN_FAILED", "SCANNER_NOT_CONFIGURED", "SCANNER_UNAVAILABLE"}:
                paper.ingest_status, paper.ingest_error_code = "queued", None
                recovered += 1
            if paper.ingest_status not in {"queued", "parsing", "indexing"}:
                continue
            if paper.id not in existing:
                source = db.get(m.Source, paper.source_id) if paper.source_id else None
                db.add(m.OutboxEvent(event_type="paper.ingest_requested", payload={
                    "paper_id": paper.id, "file_id": paper.file_id,
                    "revision": source.active_revision + 1 if source else 1}))
                queued += 1
            else:
                event = existing[paper.id]
                event.next_attempt_at, event.locked_until = None, None
        db.commit()
    print(f"Worker schema ready; queued {queued} missing ingest jobs; recovered {recovered} waiting papers; scanning skipped")


if __name__ == "__main__":
    main()
