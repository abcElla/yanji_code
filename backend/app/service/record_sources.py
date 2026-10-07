"""Index and open immutable record snapshots without inventing historical facts."""
import json

from sqlalchemy import select

from app import models as m
from app.errors import AppError, not_found


def record_fields(revision):
    try:
        fields = json.loads(revision.text_snapshot or "")
    except (ValueError, TypeError):
        raise AppError(422, "SOURCE_NOT_READY", "记录来源快照格式无效") from None
    if not isinstance(fields, dict):
        raise AppError(422, "SOURCE_NOT_READY", "记录来源快照格式无效")
    return fields


def field_text(value):
    return value if isinstance(value, str) else json.dumps(value, ensure_ascii=False)


def record_excerpt(revision, locator):
    if locator.get("kind") != "record_field" or revision.locator_scheme != "record_field":
        raise AppError(422, "VALIDATION_ERROR", "locator 与来源类型不符")
    fields = record_fields(revision)
    field = locator.get("field")
    if field not in fields:
        not_found()
    return field_text(fields[field])


def ensure_record_chunks(db, revision):
    """Idempotently derive field chunks from the saved source revision."""
    db.flush()  # Persist parent first for MySQL foreign keys.
    existing = set(db.scalars(select(m.Chunk.chunk_id).where(
        m.Chunk.source_id == revision.source_id,
        m.Chunk.source_revision == revision.revision)))
    added = 0
    for field, value in record_fields(revision).items():
        text = field_text(value)
        if value is None or not text.strip() or text in {"[]", "{}"}:
            continue
        for offset in range(0, len(text), 1200):
            chunk_id = f"field-{field}-{offset // 1200 + 1}"
            if chunk_id in existing:
                continue
            db.add(m.Chunk(source_id=revision.source_id, source_revision=revision.revision,
                           chunk_id=chunk_id, text=text[offset:offset + 1200],
                           locator={"kind": "record_field", "field": field},
                           index_version="record-field-v1"))
            added += 1
    return added
