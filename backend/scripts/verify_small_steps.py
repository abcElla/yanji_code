"""Explicit live HTTP QA using synthetic data; no manual Agent dispatch or claim."""
import argparse
import io
import json
import secrets
import time
import uuid
from datetime import timedelta, timezone
from pathlib import Path

import httpx
from pypdf import PdfWriter
from sqlalchemy import select
from app import models as m
from app.database import SessionLocal
from app.security import token_hash
from app.service.internal_agent import InternalAgentService
from scripts.seed_stage_rule_qa import prepare
from scripts.verify_async_integration import pdf_bytes, docx_bytes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run", required=True, action="store_true")
    parser.parse_args()
    uid = lambda: str(uuid.uuid4())
    suffix = uuid.uuid4().hex[:8]
    password = secrets.token_hex(6)
    evidence = {"verified_at_utc": m.now().isoformat(), "data_kind": "synthetic-only", "manual_dispatch": False,
                "manual_claim": False, "papers": [], "runs": []}
    tokens = []
    with httpx.Client(base_url="http://127.0.0.1:8000", timeout=20, trust_env=False) as client:
        def request(method, path, token=None, **kwargs):
            headers = {"Idempotency-Key": uid()}
            if token:
                headers["Authorization"] = "Bearer " + token
            response = client.request(method, "/api/v1" + path, headers=headers, **kwargs)
            if response.is_error:
                raise RuntimeError(f"{method} {path}: HTTP {response.status_code} ({response.json().get('data', {}).get('error_code')})")
            return response.json()["data"]
        try:
            actors = {}
            for role in ("student", "mentor"):
                username = f"qa_small_{role}_{suffix}"
                account = request("POST", "/auth/register", json={"username": username, "display_name": "小步改进合成测试" + role,
                                  "password": password, "role": role})
                token = request("POST", "/auth/login", json={"username": username, "password": password,
                                "installation_id": uid(), "device_label": "small-step QA"})["access_token"]
                tokens.append(token); actors[role] = (account["user_id"], token)
            student, token = actors["student"]
            mentor, mentor_token = actors["mentor"]
            lab = request("GET", "/me", mentor_token)["memberships"][0]["lab_id"]
            application = request("POST", "/mentor-applications", token, json={"mentor_id": mentor, "lab_id": lab})["application"]
            request("POST", "/mentor-applications/" + application["id"] + "/decision", mentor_token, json={"decision": "approve"})
            with SessionLocal() as db:
                fixture = prepare(db, student, mentor, lab); db.commit()
            blank = io.BytesIO(); writer = PdfWriter(); writer.add_blank_page(width=612, height=792); writer.write(blank)
            for extension, content, mime, expected in (("pdf", pdf_bytes(), "application/pdf", "ready"),
                    ("docx", docx_bytes(), "application/vnd.openxmlformats-officedocument.wordprocessingml.document", "ready"),
                    ("empty.pdf", blank.getvalue(), "application/pdf", "failed"),
                    ("damaged.pdf", b"%PDF-1.4\nnot-a-valid-pdf", "application/pdf", "failed")):
                uploaded = request("POST", "/files", token, data={"purpose": "paper", "lab_id": lab, "client_upload_id": uid()},
                                   files={"file":("qa-small."+extension,content,mime)})
                created = request("POST", "/papers", token, json={"file_id":uploaded["file_id"], "title":"合成小步验证 "+extension,"visibility":"lab"})
                for _ in range(20):
                    paper = request("GET", "/papers/"+created["paper_id"], token)
                    if paper["ingest_status"] in {"ready","failed"}: break
                    time.sleep(1)
                assert paper["ingest_status"] == expected, paper
                evidence["papers"].append({"format":extension,"paper_id":paper["id"],"file_id":uploaded["file_id"],
                    "status":paper["ingest_status"],"source_id":paper["source_id"],"error_code":paper["ingest_error_code"]})
                if extension == "pdf":
                    guide_paper = paper["id"]
                    headers = {"Authorization":"Bearer "+token}
                    download = client.get("/api/v1/files/"+uploaded["file_id"]+"/download", headers=headers)
                    assert download.status_code == 200 and download.content == content
                    evidence["minio_download_matches_upload"] = True
            experiment = request("POST", "/experiments", token, json={"task_id":fixture["task_id"],"purpose":"合成事实核验",
                "parameters":{"test_only":True,"seed":42},"steps":["记录合成输入"],"results":"仅为测试文本，不代表真实实验。","visibility":"mentors"})
            evidence["experiment_confirmation"] = request("POST", "/experiments/"+experiment["id"]+"/confirm", token, json={"expected_version":1})
            evidence["experiment_page"] = request("GET", "/experiments", mentor_token, params={"student_id":student,"limit":1})
            private = request("POST", "/experiments", token, json={"purpose":"合成私有记录","visibility":"private"})
            request("POST", "/experiments/"+private["id"]+"/confirm", token, json={"expected_version":1})
            assert client.get("/api/v1/experiments/"+private["id"], headers={"Authorization":"Bearer "+mentor_token}).status_code == 404
            evidence["mentor_private_experiment_http"] = 404
            today = m.now().astimezone(timezone(timedelta(hours=8))).date()
            week = (today - timedelta(days=today.weekday())).isoformat()
            for kind, actor_token, subject, input_data in (
                    ("paper_guide",token,{"student_id":student,"paper_id":guide_paper},{}),
                    ("research_qa",token,{"student_id":student,"stage_id":fixture["stage_id"]},{"question":"根据确认的合成事实与阶段规则分析下一步"}),
                    ("stage_plan",mentor_token,{"student_id":student,"stage_id":fixture["stage_id"]},{}),
                    ("risk_brief",mentor_token,{"student_id":student},{"horizon_days":7}),
                    ("weekly_report",token,{"student_id":student},{"week_start":week})):
                created = request("POST", "/agent-runs", actor_token, json={"kind":kind,"subject":subject,"input":input_data,"client_context":{}})
                evidence["runs"].append({"kind":kind,"id":created["run_id"],"status":created["status"]})
            time.sleep(12)
            for row in evidence["runs"]:
                detail = request("GET", "/agent-runs/"+row["id"], mentor_token)
                row.update(status=detail["status"],step=detail["step"],started_at=detail["started_at"],error_code=(detail["error"] or {}).get("code"))
                with SessionLocal() as db:
                    event = db.scalar(select(m.OutboxEvent).where(m.OutboxEvent.event_type=="agent_run.requested",
                        m.OutboxEvent.payload["run_id"].as_string()==row["id"]))
                    row["dispatch_diagnostics"] = event.payload.get("diagnostics",{}) if event else {}
            evidence["run_page"] = request("GET", "/agent-runs", token, params={"limit":2})
            sample_run_id = next(row["id"] for row in evidence["runs"] if row["kind"]=="research_qa")
            evidence["run_detail"] = request("GET", "/agent-runs/"+sample_run_id, token)
            with SessionLocal() as db:
                # A serializer sample, explicitly not an internal HTTP/lease acceptance test.
                service = InternalAgentService(db)
                context = service._snapshot(service._run(sample_run_id, lock=True),db.get(m.User,student))
                evidence["context_sample"] = {"method":"controlled-service-serialization; no claim", "data":context}
            evidence["agent_automatic_terminal_passed"] = all(row["status"] in {"succeeded","failed"} and row["started_at"] is not None for row in evidence["runs"])
            evidence["readiness_http_status"] = client.get("/health/ready").status_code
            spec = client.get("/openapi.json").json()
            target = Path(__file__).resolve().parents[1]/"docs/fastapi-openapi.json"
            target.write_text(json.dumps(spec,ensure_ascii=False,indent=2),encoding="utf-8")
        finally:
            with SessionLocal() as db:
                for token in tokens:
                    session=db.scalar(select(m.SessionToken).where(m.SessionToken.token_hash==token_hash(token)))
                    if session: session.revoked_at=m.now()
                db.commit()
            path=Path(__file__).resolve().parents[1]/"docs/小步改进真实验证-2026-10-06.json"
            path.write_text(json.dumps(evidence,ensure_ascii=False,indent=2,default=str),encoding="utf-8")
            print(json.dumps({"evidence_file":str(path),"paper_statuses":[row["status"] for row in evidence["papers"]],
                              "agent_automatic_terminal_passed":evidence.get("agent_automatic_terminal_passed")},ensure_ascii=False))


if __name__ == "__main__":
    main()
