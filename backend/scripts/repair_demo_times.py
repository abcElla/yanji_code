"""Repair only proven +08:00 timestamps from SQL fixture 005; default is preview."""
import argparse
import json
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

from sqlalchemy import select
from app import models as m
from app.database import SessionLocal
from app.time_utils import utc_datetime

USERS = ("student_new", "qa_student_1002", "qa_ui_1002")
STAGES = {"演示·文献调研": {"created_at": 0, "due_at": 14},
          "演示·实验验证": {"created_at": -2, "due_at": 21}}
TASKS = {"演示·阅读三篇相关论文": {"created_at": 0, "due_at": 5},
         "演示·整理实验数据": {"created_at": -1, "due_at": 3},
         "演示·补充对照实验": {"created_at": -7, "due_at": -2},
         "演示·撰写阶段小结": {"created_at": -3, "due_at": 7}}


def correction(row_id, value, days):
    if not value:
        return None
    identifier = uuid.UUID(row_id)
    if identifier.version != 1:
        return None
    generated = datetime(1582, 10, 15, tzinfo=timezone.utc) + timedelta(microseconds=identifier.time // 10)
    expected = generated + timedelta(days=days)
    # Labels alone are not proof: require the UUID generation clock and exact SQL offset.
    if abs((utc_datetime(value) - expected - timedelta(hours=8)).total_seconds()) <= 2:
        return utc_datetime(value) - timedelta(hours=8)
    return None


def repair(db):
    owner_ids = db.scalars(select(m.User.id).where(m.User.username.in_(USERS))).all()
    changes = []
    def adjust(row, field_days):
        changed_due = False
        for field, days in field_days.items():
            old = getattr(row, field)
            new = correction(row.id, old, days)
            if new is not None:
                changes.append({"table": row.__tablename__, "id": row.id, "field": field,
                                "before_storage": old.isoformat(), "after_utc": new.isoformat()})
                setattr(row, field, new)
                changed_due |= field == "due_at"
        if changed_due:
            row.version += 1  # Invalidate stale proposal baselines after correcting a deadline.
    stages = db.scalars(select(m.Stage).where(m.Stage.student_id.in_(owner_ids), m.Stage.title.in_(STAGES)).with_for_update()).all()
    tasks = db.scalars(select(m.Task).where(m.Task.student_id.in_(owner_ids), m.Task.title.in_(TASKS)).with_for_update()).all()
    task_map = {x.id: x for x in tasks}
    stage_ids = [x.id for x in stages]
    for row in stages: adjust(row, STAGES[row.title])
    for row in tasks: adjust(row, TASKS[row.title])
    for row in db.scalars(select(m.StageSubmission).where(m.StageSubmission.stage_id.in_(stage_ids))):
        if row.stage_version == 2: adjust(row, {"submitted_at": -1})
    for row in db.scalars(select(m.TaskEvent).where(m.TaskEvent.task_id.in_(task_map))):
        if row.comment == "演示数据初始化": adjust(row, {"happened_at": TASKS[task_map[row.task_id].title]["created_at"]})
    reports = db.scalars(select(m.WeeklyReport).where(m.WeeklyReport.student_id.in_(owner_ids), m.WeeklyReport.week_start == datetime(2026,9,21).date())).all()
    for row in reports: adjust(row, {"created_at": -8})
    for row in db.scalars(select(m.ReportRevision).where(m.ReportRevision.report_id.in_([x.id for x in reports]), m.ReportRevision.revision == 1)):
        adjust(row, {"submitted_at": -7})
    experiments = db.scalars(select(m.Experiment).where(m.Experiment.owner_id.in_(owner_ids), m.Experiment.task_id.in_(task_map))).all()
    for row in experiments: adjust(row, {"created_at": 0})
    for row in db.scalars(select(m.ExperimentRevision).where(m.ExperimentRevision.experiment_id.in_([x.id for x in experiments]), m.ExperimentRevision.purpose == "演示·基线实验记录")):
        adjust(row, {"created_at": 0})
    for row in db.scalars(select(m.Notification).where(m.Notification.recipient_id.in_(owner_ids), m.Notification.business_key.like("frontend-demo:%"))):
        fields = {"created_at": -3, "read_at": -1} if row.business_key.startswith("frontend-demo:task:") else {"created_at": 0}
        adjust(row, fields)
    return changes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    with SessionLocal() as db:
        changes = repair(db)
        evidence = {"applied": args.apply, "fields_changed": len(changes), "changes": changes}
        if args.apply:
            # Save the before/after manifest before committing, so failed writes cannot go unaudited.
            path = Path(__file__).resolve().parents[1] / "docs" / "演示时间修正-2026-10-05.json"
            if changes:
                path.write_text(json.dumps(evidence, ensure_ascii=False, indent=2), encoding="utf-8")
            db.commit()
        else: db.rollback()
    print(json.dumps(evidence, ensure_ascii=False))


if __name__ == "__main__":
    main()
