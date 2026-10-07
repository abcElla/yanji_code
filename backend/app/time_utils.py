"""DATETIME columns store UTC wall time; API datetimes carry a UTC offset."""
from copy import deepcopy
from datetime import datetime, timezone
from sqlalchemy import DateTime
from sqlalchemy.types import TypeDecorator


def utc_datetime(value):
    if value is None:
        return None
    # Naive values are permitted only for existing/internal UTC storage values.
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc)


class UTCDateTime(TypeDecorator):
    impl = DateTime
    cache_ok = True

    def process_bind_param(self, value, dialect):
        value = utc_datetime(value)
        return value.replace(tzinfo=None) if value is not None else None

    def process_result_value(self, value, dialect):
        return utc_datetime(value)


def utc_iso(value):
    return utc_datetime(value).isoformat() if value is not None else None


def response_times(value):
    if isinstance(value, datetime):
        return utc_datetime(value)
    if isinstance(value, dict):
        return {key: response_times(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return [response_times(item) for item in value]
    return value


def context_times(context):
    """Normalize only known datetime fields of legacy UTC context snapshots."""
    result = deepcopy(context)
    rows = list(result.get("tasks", []))
    if result.get("stage"):
        rows.append(result["stage"])
    fields = [(row, "due_at") for row in rows]
    fields += [(row, "confirmed_at") for key in ("confirmed_experiments", "confirmed_notes")
               for row in result.get(key, [])]
    for row, key in fields:
        value = row.get(key)
        if value:
            row[key] = utc_iso(datetime.fromisoformat(value))
    return result


def task_overdue(task, at):
    return bool(task.due_at and task.status not in {"completed", "submitted"}
                and utc_datetime(task.due_at) < utc_datetime(at))
