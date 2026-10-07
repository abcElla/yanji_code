"""Worker liveness and resource backlog, without exposing credentials or records."""
from datetime import timedelta, timezone

from sqlalchemy import func, select

from app import models as m
from app.config import settings


def age_seconds(timestamp):
    if timestamp is None:
        return 0
    if timestamp.tzinfo is None:
        timestamp = timestamp.replace(tzinfo=timezone.utc)
    return max(0, int((m.now() - timestamp).total_seconds()))


def heartbeat(db, instance_id, kind, host, pid):
    row = db.get(m.WorkerHeartbeat, instance_id)
    if row is None:
        row = m.WorkerHeartbeat(id=instance_id, kind=kind, host=host, pid=pid,
                                execution_mode=settings.agent_execution_mode)
        db.add(row)
    row.updated_at = m.now()
    db.commit()


def readiness(db):
    cutoff = m.now() - timedelta(seconds=settings.worker_stale_seconds)
    rows = db.scalars(select(m.WorkerHeartbeat).where(m.WorkerHeartbeat.updated_at >= cutoff)).all()
    workers = {}
    queues = {}
    for kind, model, statuses in (("files", m.Paper, ("queued", "parsing", "indexing")),
                                  ("agent", m.AgentRun, ("queued", "running"))):
        active = [x for x in rows if x.kind in {kind, "all"}
                  and (kind == "files" or x.execution_mode == settings.agent_execution_mode)]
        workers[kind] = {"available": bool(active), "instances": len(active),
                         "last_heartbeat_at": max((x.updated_at for x in active), default=None)}
        query = select(func.count(), func.min(model.created_at))
        if kind == "agent":
            query = query.where(model.status.in_(statuses))
        else:
            query = query.where(model.ingest_status.in_(statuses), model.revoked_at.is_(None))
        count, oldest = db.execute(query).one()
        age = age_seconds(oldest)
        queues[kind] = {"pending_resources": count, "oldest_pending_seconds": age,
                        "backlog_warning": bool(count and age >= settings.queue_warning_seconds)}
    ready = all(x["available"] for x in workers.values()) and not any(x["backlog_warning"] for x in queues.values())
    return {"status": "ready" if ready else "degraded", "database": "ok",
            "agent_execution_mode": settings.agent_execution_mode, "workers": workers, "queues": queues}
