"""Keep file ingestion and Agent dispatch running from the same backend directory."""
import argparse
import json
import logging
import os
import subprocess
import sys
import time
from datetime import datetime, timezone
from logging.handlers import RotatingFileHandler
from pathlib import Path

from app.config import settings
from app.agent_dispatch import validate_dispatch_config
from scripts.apply_worker_health_schema import main as migrate_health

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / "runtime"


def publish_state(children):
    state = {"supervisor_pid": os.getpid(), "workspace": str(ROOT),
             "updated_at": datetime.now(timezone.utc).isoformat(),
             "mode": settings.agent_execution_mode,
             "workers": {kind: {"pid": child.pid, "running": child.poll() is None}
                         for kind, child in children.items()}}
    temporary = RUNTIME / "workers.json.tmp"
    temporary.write_text(json.dumps(state, indent=2), encoding="utf-8")
    os.replace(temporary, RUNTIME / "workers.json")


def launch(kind):
    flags = subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0
    with (ROOT / "logs" / f"{kind}-worker-bootstrap.log").open("ab") as errors:
        return subprocess.Popen([sys.executable, "-m", "scripts.run_worker", "--only", kind],
            cwd=ROOT, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=errors,
            creationflags=flags)


def supervise(stop, launch_worker=launch, sleep=time.sleep):
    children = {}
    try:
        while not stop.exists():
            for kind in ("files", "agent"):
                child = children.get(kind)
                if child is None or child.poll() is not None:
                    if child is not None:
                        logging.warning("Restarting %s Worker after exit code %s", kind, child.returncode)
                    children[kind] = launch_worker(kind)
                    logging.info("Started %s Worker: pid=%s", kind, children[kind].pid)
            publish_state(children)
            sleep(3)
    finally:
        for child in children.values():
            if child.poll() is None:
                child.terminate()
        for child in children.values():
            try:
                child.wait(timeout=15)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait(timeout=5)
        publish_state(children)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--workspace", required=True)
    args = parser.parse_args()
    if Path(args.workspace).resolve() != ROOT:
        raise SystemExit("Workspace must match this backend directory")
    os.chdir(ROOT)
    RUNTIME.mkdir(exist_ok=True)
    logs = ROOT / "logs"
    logs.mkdir(exist_ok=True)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s",
        handlers=[RotatingFileHandler(logs / "worker-supervisor.log", maxBytes=5_000_000,
                                      backupCount=3, encoding="utf-8")])
    with (RUNTIME / "workers.lock").open("a+b") as lock:
        if os.name == "nt":
            import msvcrt
            lock.seek(0, os.SEEK_END)
            if lock.tell() == 0:
                lock.write(b"0")
                lock.flush()
            lock.seek(0)
            try:
                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
            except OSError:
                logging.info("Worker supervisor is already running")
                return
        else:
            import fcntl
            try:
                fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError:
                return
        if settings.agent_execution_mode == "external":
            validate_dispatch_config()
        migrate_health()
        supervise(RUNTIME / "workers.stop")


if __name__ == "__main__":
    main()
