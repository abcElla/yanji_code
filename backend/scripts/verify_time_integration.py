"""Explicit live QA of RFC3339 output and real Java risk/stage runs."""
import argparse
import json
import secrets
import time
import uuid
from datetime import datetime, timedelta
from pathlib import Path

import httpx
from app import models as m
from app.config import settings
from app.database import SessionLocal
from app.schemas import RunCreate
from app.security import token_hash, hasher
from app.service.agent import AgentService
from app.service.internal_agent import InternalAgentService
from scripts.seed_stage_rule_qa import prepare, prepare_materials


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run", required=True, action="store_true")
    args = parser.parse_args()
    evidence = {"verified_at_utc": m.now().isoformat(), "context_type": "synthetic-only"}
    token = secrets.token_urlsafe(48)
    session_id = None
    try:
        with SessionLocal() as db:
            # A fresh lab prevents real papers, notes or experiments entering the Agent snapshot.
            suffix = uuid.uuid4().hex[:8]
            password_hash = hasher.hash(secrets.token_hex(6))
            mentor_row = m.User(username="qa_time_m_"+suffix, display_name="时间验收合成导师", account_role="mentor", password_hash=password_hash)
            student_row = m.User(username="qa_time_s_"+suffix, display_name="时间验收合成学生", password_hash=password_hash)
            lab_row = m.Lab(name="时间验收合成实验室 "+suffix)
            db.add_all([mentor_row, student_row, lab_row]); db.flush()
            student, mentor, lab = student_row.id, mentor_row.id, lab_row.id
            db.add_all([m.Membership(lab_id=lab, user_id=mentor, role="mentor"), m.Membership(lab_id=lab, user_id=student, role="student"), m.Mentorship(lab_id=lab, mentor_id=mentor, student_id=student)])
            db.flush()
            ids = prepare(db, student, mentor, lab)
            for status, days in (("in_progress", -2), ("submitted", -2), ("completed", -2), ("todo", 2)):
                db.add(m.Task(lab_id=lab, student_id=student, title="合成截止时间测试 "+status,
                    description="Synthetic QA only; no real research data.", type="reading",
                    created_by=mentor, due_at=m.now()+timedelta(days=days), status=status))
            session = m.SessionToken(user_id=mentor, token_hash=token_hash(token), installation_id=m.uid(),
                                    device_label="后端时间修复临时验证", expires_at=m.now()+timedelta(minutes=10))
            db.add(session); db.commit(); session_id = session.id
            evidence["synthetic_materials"] = prepare_materials(db, student, lab, ids)
        with httpx.Client(base_url="http://127.0.0.1:8000", timeout=15) as client:
            def public(method, path, **kwargs):
                response = client.request(method, "/api/v1"+path, headers={"Authorization": "Bearer "+token, "Idempotency-Key":m.uid()}, **kwargs)
                response.raise_for_status()
                return response.json()["data"]
            # Claim atomically before exposing outbox to the real dispatcher; then read raw HTTP JSON.
            with SessionLocal() as db:
                actor = db.get(m.User, mentor)
                diagnostic = AgentService(db, actor).create_run(RunCreate(kind="risk_brief", subject={"student_id":student}, input={"horizon_days":7}), commit=False)
                claim = InternalAgentService(db).claim(diagnostic["run_id"], "backend-time-contract-qa")
            run_id = diagnostic["run_id"]
            try:
                response = client.get(f"/internal/v1/runs/{run_id}/context", headers={
                    "X-Service-Key": settings.internal_service_key.get_secret_value(), "X-Run-Lease":claim["lease_token"], "X-Run-Attempt":str(claim["attempt"])})
                response.raise_for_status()
                context = response.json()["data"]
                checks = []
                for task in context["tasks"]:
                    if task.get("due_at"):
                        shown = public("GET", f"/tasks/{task['id']}")
                        internal = datetime.fromisoformat(task["due_at"])
                        external = datetime.fromisoformat(shown["due_at"])
                        assert internal.tzinfo is not None and internal == external
                        expected_overdue = internal < m.now() and task["status"] not in ("submitted", "completed")
                        assert shown["is_overdue"] == expected_overdue
                        checks.append({"task_id":task["id"], "internal_due_at":task["due_at"], "public_due_at":shown["due_at"], "same_instant":True})
                evidence["due_at_checks"] = checks
                assert checks
                renewed = client.post(f"/internal/v1/runs/{run_id}/heartbeat", headers={
                    "X-Service-Key":settings.internal_service_key.get_secret_value(), "X-Run-Lease":claim["lease_token"]}, json={"attempt":claim["attempt"]})
                renewed.raise_for_status()
                evidence["lease_expires_at"] = renewed.json()["data"]["lease_expires_at"]
                assert datetime.fromisoformat(evidence["lease_expires_at"]).tzinfo is not None
            finally:
                details = public("GET", f"/agent-runs/{run_id}")
                if details["status"] in ("queued", "running"):
                    public("POST", f"/agent-runs/{run_id}/cancel", json={"expected_version": details["version"]})
            # Use only the synthetic diagnostic Run to verify raw public HTTP time fields.
            data = public("GET", "/agent-runs/"+run_id)
            evidence["wire_times"] = {field:data[field] for field in ("started_at", "finished_at")}
            for value in evidence["wire_times"].values(): assert datetime.fromisoformat(value).tzinfo is not None
            # Verify real MySQL bind/read behavior without retaining dummy proposals.
            with SessionLocal() as db:
                for wire in ("2026-10-06T12:02:29.658964Z", "2026-10-06T12:02:29.658964+00:00", "2026-10-06T20:02:29.658964+08:00"):
                    value = datetime.fromisoformat(wire)
                    row = m.Proposal(run_id=run_id, target_student_id=student, action_type="weekly_report.draft", payload={}, reason="time QA rollback", source_refs=[], base_versions=[], expires_at=value)
                    db.add(row); db.flush(); db.refresh(row)
                    assert row.expires_at == value and row.expires_at.tzinfo is not None
                db.rollback()
            evidence["mysql_offset_round_trip"] = True
            evidence["rule_fixture"] = ids
            evidence["runs"] = []
            for kind in ("risk_brief", "stage_plan"):
                subject = {"student_id":student}
                if kind == "stage_plan": subject["stage_id"] = ids["stage_id"]
                created = public("POST", "/agent-runs", json={"kind":kind, "subject":subject,
                    "input":{"horizon_days":7} if kind == "risk_brief" else {}})
                new_id = created["run_id"]
                for _ in range(90):
                    details = public("GET", "/agent-runs/"+new_id)
                    if details["status"] in ("succeeded", "failed", "cancelled"): break
                    time.sleep(1)
                result = details.get("result") or {}
                row = {"id":new_id, "kind":kind, "status":details["status"], "outcome":result.get("outcome"), "error":details.get("error"), "proposal_ids":details.get("proposal_ids",[])}
                if kind == "risk_brief":
                    rendered = json.dumps(result, ensure_ascii=False)
                    row["task_overdue_reported"] = "TASK_OVERDUE" in rendered
                with SessionLocal() as db:
                    run = db.get(m.AgentRun, new_id)
                    snapshot = db.get(m.ContextSnapshot,run.snapshot_id) if run.snapshot_id else None
                    context = snapshot.authorized_scope["context"] if snapshot else {}
                    if kind == "stage_plan":
                        row["stage_rule_revision"] = context.get("stage_rule_revision")
                        row["stage_rules_present"] = bool(context.get("stage_rules"))
                        row["rule_source_pinned"] = any(x["source_id"]==ids["source_id"] for x in context.get("source_versions",[]))
                        assert row["stage_rules_present"] and row["rule_source_pinned"]
                evidence["runs"].append(row)
                if details.get("proposal_ids"):
                    proposal = public("GET", "/proposals/"+details["proposal_ids"][0])["proposal"]
                    expires = proposal["expires_at"]
                    assert datetime.fromisoformat(expires).tzinfo is not None
                    with SessionLocal() as db:
                        assert datetime.fromisoformat(expires) == db.get(m.Proposal,proposal["id"]).expires_at
                    evidence["public_proposal_expires_at"] = expires
                events = public("GET", "/agent-runs/"+new_id+"/events")["events"]
                assert events and all(datetime.fromisoformat(event["created_at"]).tzinfo is not None for event in events)
                evidence["event_times_have_timezone"] = True
                assert details["status"] == "succeeded", row
            evidence["readiness_status"] = client.get("/health/ready").status_code
            assert evidence["readiness_status"] == 200
    finally:
        if session_id:
            with SessionLocal() as db:
                session = db.get(m.SessionToken, session_id)
                if session: db.delete(session); db.commit()
        path = Path(__file__).resolve().parents[1]/"docs"/"第二轮修复验证-2026-10-05.json"
        path.write_text(json.dumps(evidence, ensure_ascii=False, indent=2), encoding="utf-8")
        print(json.dumps(evidence, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
