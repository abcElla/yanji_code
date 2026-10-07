"""Read-only implementation audit using disposable SQLite and synthetic data.

Run: python -m scripts.audit_frontend_contract
This reports observed behavior; it does not change business code or MySQL data.
"""
import json
import secrets
from datetime import timedelta
from pathlib import Path
from tempfile import TemporaryDirectory

from fastapi.testclient import TestClient
from sqlalchemy import create_engine, func, select
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app import models as m
from app.config import settings
from app.database import Base, get_db
from app.main import app
from app.security import hasher


def main():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)
    observations = {}
    original_overrides = app.dependency_overrides.copy()
    original_build, original_storage = settings.min_supported_build, settings.storage_root

    def override_db():
        with sessions() as db:
            yield db

    app.dependency_overrides[get_db] = override_db
    password = secrets.token_urlsafe(24)
    try:
        with TemporaryDirectory(prefix="yanji-audit-") as storage:
            settings.storage_root = storage
            with sessions() as db:
                lab, other_lab = m.Lab(name="Audit A"), m.Lab(name="Audit B")
                student = m.User(username="audit_student", display_name="学生", password_hash=hasher.hash(password))
                mentor = m.User(username="audit_mentor", display_name="导师", password_hash=hasher.hash(password))
                stranger = m.User(username="audit_other", display_name="其他学生", password_hash=hasher.hash(password))
                db.add_all([lab, other_lab, student, mentor, stranger]); db.flush()
                db.add_all([m.Membership(lab_id=lab.id, user_id=student.id, role="student"), m.Membership(lab_id=lab.id, user_id=mentor.id, role="mentor"), m.Membership(lab_id=other_lab.id, user_id=stranger.id, role="student"), m.Mentorship(lab_id=lab.id, mentor_id=mentor.id, student_id=student.id)])
                task = m.Task(lab_id=lab.id, student_id=student.id, title="审核任务", created_by=student.id, status="in_progress")
                teacher_task = m.Task(lab_id=lab.id, student_id=student.id, title="导师创建无阶段任务", created_by=mentor.id, status="in_progress")
                db.add_all([task, teacher_task]); db.flush()
                run = m.AgentRun(lab_id=lab.id, student_id=student.id, requested_by=student.id, kind="weekly_report", status="succeeded", subject={"student_id":student.id}, input={"week_start":"2026-09-28"})
                db.add(run); db.flush()
                proposal = m.Proposal(run_id=run.id, target_student_id=student.id, action_type="weekly_report.draft", payload={"week_start":"2026-09-28"}, reason="audit", source_refs=[], base_versions=[{"type":"weekly_report","id":None,"version":0}], expires_at=m.now()+timedelta(days=1))
                db.add(proposal)
                source = m.Source(lab_id=lab.id, owner_id=student.id, kind="experiment", entity_id=m.uid(), visibility="private", active_revision=1)
                db.add(source); db.flush()
                db.add(m.SourceRevision(source_id=source.id, revision=1, content_hash="a"*64, locator_scheme="record_field", text_snapshot='{"results":"审计证据"}'))
                db.commit()
                ids={"lab":lab.id,"student":student.id,"stranger":stranger.id,"task":task.id,"teacher_task":teacher_task.id,"run":run.id,"proposal":proposal.id,"source":source.id}
            with TestClient(app, raise_server_exceptions=False) as client:
                def login(name):
                    response=client.post("/api/v1/auth/login", json={"username":name,"password":password,"installation_id":m.uid(),"device_label":"audit"})
                    assert response.status_code == 200
                    return {"Authorization":"Bearer "+response.json()["data"]["access_token"]}
                sh, mh = login("audit_student"), login("audit_mentor")
                def pair(method, path, body, headers):
                    first=client.request(method,path,json=body,headers=headers)
                    second=client.request(method,path,json=body,headers=headers)
                    return first,second
                for label,path,headers in [("me","/api/v1/me",sh),("dashboard","/api/v1/dashboard?role=student",sh),("students","/api/v1/students",mh),("tasks","/api/v1/tasks",sh),("task_detail",f"/api/v1/tasks/{ids['task']}",sh),("events",f"/api/v1/agent-runs/{ids['run']}/events",sh)]:
                    response=client.get(path,headers=headers)
                    observations[label]={"status":response.status_code,"data":response.json().get("data")}
                first,second=pair("POST","/api/v1/experiments",{"purpose":"audit"},{**sh,"Idempotency-Key":"audit-experiment"})
                observations["experiment_retry"]={"statuses":[first.status_code,second.status_code],"same_id":first.json().get("data",{}).get("id")==second.json().get("data",{}).get("id")}
                settings.min_supported_build=2
                low=client.post("/api/v1/experiments",json={"purpose":"old build"},headers={**sh,"X-Client-Platform":"android","X-App-Build":"1","X-App-Version":"0.1.0"})
                observations["old_build_write"]={"status":low.status_code}
                settings.min_supported_build=original_build
                first,second=pair("POST",f"/api/v1/proposals/{ids['proposal']}/reject",{"expected_version":1,"reason":"audit"},{**sh,"Idempotency-Key":"audit-reject"})
                observations["reject_retry"]={"statuses":[first.status_code,second.status_code],"second_error":second.json().get("data",{}).get("error_code")}
                body={"expected_version":1,"to_status":"submitted","evidence_refs":[],"comment":"audit"}
                first,second=pair("POST",f"/api/v1/tasks/{ids['task']}/transition",body,{**sh,"Idempotency-Key":"audit-submit"})
                observations["task_submit_retry"]={"statuses":[first.status_code,second.status_code],"same_data":first.json().get("data")==second.json().get("data")}
                conflict=client.post(f"/api/v1/tasks/{ids['task']}/transition",json={**body,"comment":"changed"},headers={**sh,"Idempotency-Key":"audit-submit"})
                observations["changed_body_same_key"]={"status":conflict.status_code,"code":conflict.json().get("data",{}).get("error_code")}
                foreign=client.get(f"/api/v1/tasks?student_id={ids['stranger']}",headers=sh)
                observations["other_student_access"]={"status":foreign.status_code}
                version=client.patch(f"/api/v1/tasks/{ids['task']}",json={"expected_version":99,"title":"stale"},headers=sh)
                observations["version_conflict"]={"status":version.status_code,"error":version.json().get("data")}
                completed=client.post(f"/api/v1/tasks/{ids['teacher_task']}/transition",json={"expected_version":1,"to_status":"completed"},headers={**sh,"Idempotency-Key":"audit-complete"})
                observations["complete_mentor_created_task"]={"status":completed.status_code}
                uploaded=client.post("/api/v1/files",files={"file":("audit.pdf",b"%PDF-1.4\naudit","application/pdf")},data={"purpose":"paper","lab_id":ids["lab"],"client_upload_id":m.uid()},headers={**sh,"Idempotency-Key":"audit-file"})
                observations["upload"]={"status":uploaded.status_code,"data":uploaded.json().get("data")}
                file_id=uploaded.json()["data"]["file_id"]
                first,second=pair("POST","/api/v1/papers",{"file_id":file_id,"title":"audit","visibility":"private"},{**sh,"Idempotency-Key":"audit-paper"})
                observations["paper_retry"]={"statuses":[first.status_code,second.status_code],"first_data":first.json().get("data"),"second_error":second.json().get("data",{}).get("error_code")}
                paper_id=first.json()["data"]["paper_id"]
                paper=client.get(f"/api/v1/papers/{paper_id}",headers=sh)
                observations["paper_detail"]={"data":paper.json()["data"]}
                source=client.get(f"/api/v1/sources/{ids['source']}?revision=1&locator_kind=record_field&field=results",headers=sh)
                observations["source_position"]={"status":source.status_code,"data":source.json().get("data")}
                ref={"source_id":ids["source"],"source_revision":1,"locator":{"kind":"record_field","field":"results"},"quote":"审计证据"}
                report=client.post("/api/v1/weekly-reports",json={"week_start":"2026-09-28","done_items":[{"id":m.uid(),"text":"audit","origin":"agent","source_refs":[ref]}]},headers=sh).json()["data"]
                report_id=report["id"]
                hidden=client.get(f"/api/v1/weekly-reports/{report_id}",headers=mh)
                observations["mentor_private_draft"]={"status":hidden.status_code}
                submit=client.post(f"/api/v1/weekly-reports/{report_id}/submit",json={"expected_version":1},headers={**sh,"Idempotency-Key":"audit-report-submit"})
                assert submit.status_code == 200
                review_body={"expected_version":2,"report_revision":1,"decision":"reviewed","body":"audit feedback"}
                first,second=pair("POST",f"/api/v1/weekly-reports/{report_id}/reviews",review_body,{**mh,"Idempotency-Key":"audit-review"})
                with sessions() as db:
                    count=db.scalar(select(func.count()).select_from(m.Notification))
                    db.get(m.Source,ids["source"]).revoked_at=m.now(); db.commit()
                observations["review_retry_and_notification"]={"statuses":[first.status_code,second.status_code],"notification_count":count}
                revoked=client.get(f"/api/v1/sources/{ids['source']}?revision=1",headers=sh)
                report_after=client.get(f"/api/v1/weekly-reports/{report_id}",headers=sh)
                observations["revoked_reference"]={"source_status":revoked.status_code,"source_code":revoked.json().get("data",{}).get("error_code"),"report_still_returns_quote":"审计证据" in report_after.text}
                run=client.get(f"/api/v1/agent-runs/{ids['run']}",headers=sh)
                observations["run_datetime"]={"expires_at_from_login_or_session":client.get("/api/v1/auth/sessions",headers=sh).json()["data"][0]["expires_at"],"run_data":run.json()["data"]}
                missing=client.get("/api/v1/does-not-exist",headers=sh)
                observations["unknown_route_error"]={"status":missing.status_code,"body":missing.json()}
                first,second=pair("POST","/api/v1/auth/logout",None,{**sh,"Idempotency-Key":"audit-logout"})
                observations["logout_retry"]={"statuses":[first.status_code,second.status_code]}
            runtime=app.openapi()
            contract=json.loads(Path("contracts/apifox-openapi.json").read_text(encoding="utf-8"))
            methods={"get","post","patch","delete"}
            expected={(method,path) for path,item in contract["paths"].items() for method in item if method in methods}
            actual={(method,path) for path,item in runtime["paths"].items() for method in item if method in methods}
            observations["route_coverage"]={"contract":len(expected),"actual_contract_routes":len(expected & actual),"missing":sorted(expected-actual)}
            docs=Path("docs"); docs.mkdir(exist_ok=True)
            (docs/"联调检查实测结果.json").write_text(json.dumps(observations,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
            (docs/"fastapi-openapi.json").write_text(json.dumps(runtime,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
            print(json.dumps(observations,ensure_ascii=True,indent=2))
    finally:
        app.dependency_overrides.clear(); app.dependency_overrides.update(original_overrides)
        settings.min_supported_build,settings.storage_root=original_build,original_storage
        engine.dispose()


if __name__ == "__main__":
    main()
