"""Read-only, allowlisted background diagnostics; never serialize settings or tokens."""
import json
from urllib.parse import urlsplit
from sqlalchemy import select
from app import models as m
from app.config import settings
from app.database import SessionLocal
from app.service.worker_health import readiness


def diagnose(db):
    try:
        parsed = urlsplit(settings.agent_dispatch_url)
        endpoint = f"{parsed.scheme}://{parsed.hostname}:{parsed.port or (443 if parsed.scheme == 'https' else 80)}/internal/v1/tasks" if parsed.hostname else "invalid"
    except ValueError:
        endpoint = "invalid"
    events = db.scalars(select(m.OutboxEvent).where(m.OutboxEvent.published_at.is_(None),
        m.OutboxEvent.event_type.in_(["agent_run.requested", "paper.ingest_requested"]))
        .order_by(m.OutboxEvent.created_at, m.OutboxEvent.id).limit(100))
    pending = []
    for event in events:
        kind = "run_id" if event.event_type == "agent_run.requested" else "paper_id"
        entity_id = event.payload.get(kind)
        resource = db.get(m.AgentRun if kind == "run_id" else m.Paper, entity_id) if entity_id else None
        error = resource.error.get("code") if kind == "run_id" and resource and resource.error else None
        diagnostics = event.payload.get("diagnostics", {})
        pending.append({"event_id": event.id, "event_type": event.event_type, kind: entity_id,
            "status": resource.status if kind == "run_id" and resource else resource.ingest_status if resource else "missing",
            "attempt_count": event.attempt_count, "next_attempt_at": event.next_attempt_at,
            "locked_until": event.locked_until,
            "last_error_code": diagnostics.get("last_error_code") or error or (resource.ingest_error_code if kind == "paper_id" and resource else None),
            "dispatch_attempts": diagnostics.get("dispatch_attempts"), "last_http_status": diagnostics.get("last_http_status"),
            "last_dispatch_at": diagnostics.get("last_dispatch_at")})
    return {"readiness": readiness(db), "configuration": {"agent_execution_mode": settings.agent_execution_mode,
        "agent_dispatch_url": endpoint, "receiver_key_configured": bool(settings.agent_receiver_key),
        "service_key_configured": bool(settings.internal_service_key), "storage_backend": settings.storage_backend},
        "pending_events": pending, "event_limit": 100}


def main():
    with SessionLocal() as db:
        print(json.dumps(diagnose(db), ensure_ascii=False, default=str, indent=2))


if __name__ == "__main__":
    main()
