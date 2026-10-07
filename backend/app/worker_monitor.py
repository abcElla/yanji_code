"""Publish a heartbeat independently of slow parsing and HTTP calls."""
import logging
import os
import socket
import threading

from app import models as m
from app.config import settings
from app.database import SessionLocal
from app.service.worker_health import heartbeat


class WorkerMonitor:
    def __init__(self, kind):
        self.kind = kind
        self.id = m.uid()
        self.stop = threading.Event()
        self.thread = threading.Thread(target=self.run, name="worker-heartbeat", daemon=True)

    def run(self):
        while not self.stop.is_set():
            try:
                with SessionLocal() as db:
                    heartbeat(db, self.id, self.kind, socket.gethostname(), os.getpid())
            except Exception as exc:
                logging.getLogger(__name__).warning("Worker heartbeat unavailable: %s", type(exc).__name__)
            self.stop.wait(settings.worker_heartbeat_seconds)

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *args):
        self.stop.set()
        self.thread.join(timeout=2)
        try:
            with SessionLocal() as db:
                row = db.get(m.WorkerHeartbeat, self.id)
                if row:
                    db.delete(row)
                    db.commit()
        except Exception:
            pass
