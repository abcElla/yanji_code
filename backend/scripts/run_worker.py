"""Run the outbox worker separately from the API process."""
import logging
import time
import argparse
from logging.handlers import RotatingFileHandler
from pathlib import Path

from app.config import settings
from app.worker import process_once
from app.agent_dispatch import validate_dispatch_config
from app.worker_monitor import WorkerMonitor


def setup_logging(kind):
    logs = Path(__file__).resolve().parents[1] / "logs"
    logs.mkdir(exist_ok=True)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s %(message)s",
        handlers=[RotatingFileHandler(logs / f"{kind}-worker.log", maxBytes=5_000_000,
                                      backupCount=3, encoding="utf-8"), logging.StreamHandler()])


def main():
    parser = argparse.ArgumentParser(description="Consume configured background jobs")
    parser.add_argument("--only", choices=("all", "agent", "files"), default="files")
    args = parser.parse_args()
    events = {"all": ("paper.ingest_requested", "agent_run.requested"),
              "agent": ("agent_run.requested",),
              "files": ("paper.ingest_requested",)}[args.only]
    if "agent_run.requested" in events and settings.agent_execution_mode == "external":
        validate_dispatch_config()
    setup_logging(args.only)
    logging.info("Worker started: kind=%s mode=%s", args.only, settings.agent_execution_mode)
    with WorkerMonitor(args.only):
        while True:
            try:
                processed = process_once(events)
            except Exception:
                logging.exception("Worker polling failed; retrying in 30 seconds")
                time.sleep(30)
                continue
            if not processed:
                time.sleep(max(settings.worker_poll_seconds, 0.1))


if __name__ == "__main__":
    main()
