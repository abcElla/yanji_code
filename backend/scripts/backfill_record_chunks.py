"""Derive missing field chunks from saved snapshots; never change confirmation dates."""
import argparse

from sqlalchemy import select

from app import models as m
from app.database import SessionLocal
from app.service.record_sources import ensure_record_chunks


def backfill(db):
    added = 0
    revisions = db.scalars(select(m.SourceRevision).join(m.Source).where(
        m.Source.kind.in_(["experiment", "note", "reading_note"]),
        m.SourceRevision.locator_scheme == "record_field"))
    for revision in revisions:
        added += ensure_record_chunks(db, revision)
    return added


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="Commit changes; default is a rolled-back preview")
    args = parser.parse_args()
    with SessionLocal() as db:
        added = backfill(db)
        if args.apply:
            db.commit()
        else:
            db.rollback()
    print(f"Record chunks: {added} {'added' if args.apply else 'would be added (preview only)'}")


if __name__ == "__main__":
    main()
