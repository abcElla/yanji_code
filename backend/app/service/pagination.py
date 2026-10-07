import base64
import binascii
import json
from datetime import datetime, timezone
from uuid import UUID
from app.errors import AppError


def encode_cursor(at: datetime, item_id: str) -> str:
    normalized = at if at.tzinfo else at.replace(tzinfo=timezone.utc)
    raw = json.dumps([normalized.astimezone(timezone.utc).isoformat(), item_id], separators=(",", ":")).encode()
    return base64.urlsafe_b64encode(raw).decode().rstrip("=")


def decode_cursor(cursor: str | None) -> tuple[datetime | None, str | None]:
    if not cursor:
        return None, None
    try:
        if len(cursor) > 1024:
            raise ValueError("cursor too long")
        raw = base64.b64decode(cursor + "=" * (-len(cursor) % 4), altchars=b"-_", validate=True)
        payload = json.loads(raw)
        if not isinstance(payload, list) or len(payload) != 2 or not all(isinstance(item, str) for item in payload):
            raise ValueError("invalid cursor payload")
        timestamp, item_id = payload
        parsed = datetime.fromisoformat(timestamp)
        UUID(item_id)
        if parsed.tzinfo is None:
            raise ValueError("missing timezone")
        return parsed.astimezone(timezone.utc).replace(tzinfo=None), item_id
    except (ValueError, TypeError, UnicodeDecodeError, json.JSONDecodeError, binascii.Error):
        raise AppError(422, "VALIDATION_ERROR", "cursor 无效") from None
