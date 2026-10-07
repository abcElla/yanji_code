"""Add the worker heartbeat table; existing business tables are untouched."""
from app import models as m
from app.database import engine


def main():
    m.WorkerHeartbeat.__table__.create(engine, checkfirst=True)
    print("Worker heartbeat schema ready")


if __name__ == "__main__":
    main()
