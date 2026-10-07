import uuid
from datetime import timedelta

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app import models as m
from app.database import Base, get_db
from app.main import app
from app.security import hasher


def uid():
    return str(uuid.uuid4())


@pytest.fixture
def context():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)

    def override_db():
        with sessions() as db:
            yield db

    app.dependency_overrides[get_db] = override_db
    with sessions() as db:
        lab = m.Lab(name="任务测试实验室")
        mentor = m.User(username="stage_mentor", display_name="导师", password_hash=hasher.hash("mentor-password-123"))
        student = m.User(username="stage_student", display_name="学生", password_hash=hasher.hash("student-password-123"))
        stranger = m.User(username="stage_stranger", display_name="其他学生", password_hash=hasher.hash("stranger-password-123"))
        db.add_all([lab, mentor, student, stranger])
        db.flush()
        db.add_all([
            m.Membership(lab_id=lab.id, user_id=mentor.id, role="mentor"),
            m.Membership(lab_id=lab.id, user_id=student.id, role="student"),
            m.Membership(lab_id=lab.id, user_id=stranger.id, role="student"),
            m.Mentorship(lab_id=lab.id, mentor_id=mentor.id, student_id=student.id),
        ])
        rule = m.StageRuleSet(lab_id=lab.id, revision=1, rules_json={"requirements": ["实验记录"]}, approved_by=mentor.id, effective_at=m.now() - timedelta(days=1))
        db.add(rule)
        source = m.Source(lab_id=lab.id, owner_id=student.id, kind="experiment", entity_id=uid(), visibility="private", active_revision=1)
        db.add(source)
        db.flush()
        db.add(m.SourceRevision(source_id=source.id, revision=1, content_hash="a" * 64, locator_scheme="record_field", text_snapshot="已完成基线实验。"))
        db.commit()
        ids = {"lab": lab.id, "mentor": mentor.id, "student": student.id, "stranger": stranger.id, "rule": rule.id, "source": source.id}
    with TestClient(app) as client:
        def login(name, password):
            response = client.post("/api/v1/auth/login", json={"username": name, "password": password, "installation_id": uid(), "device_label": "test"})
            assert response.status_code == 200, response.text
            return {"Authorization": "Bearer " + response.json()["data"]["access_token"]}
        headers = {
            "mentor": login("stage_mentor", "mentor-password-123"),
            "student": login("stage_student", "student-password-123"),
            "stranger": login("stage_stranger", "stranger-password-123"),
        }
        yield client, sessions, ids, headers
    app.dependency_overrides.clear()
    engine.dispose()


def create_stage(client, ids, headers, title="开题阶段"):
    response = client.post("/api/v1/stages", headers=headers["mentor"], json={"student_id": ids["student"], "lab_id": ids["lab"], "title": title, "goal": "完成开题准备", "rule_set_id": ids["rule"], "due_at": "2026-09-20"})
    assert response.status_code == 201, response.text
    return response.json()["data"]


def create_task(client, ids, headers, title, *, stage_id=None, dependency_ids=None, actor="student"):
    response = client.post("/api/v1/tasks", headers=headers[actor], json={"student_id": ids["student"], "lab_id": ids["lab"], "stage_id": stage_id, "title": title, "type": "other", "dependency_ids": dependency_ids or []})
    assert response.status_code == 201, response.text
    return response.json()["data"]


def test_stage_create_list_detail_edit_submit_review(context):
    client, sessions, ids, headers = context
    stage = create_stage(client, ids, headers)
    assert stage["due_at"].startswith("2026-09-20T15:59:59")
    assert client.post("/api/v1/stages", headers=headers["student"], json={"student_id": ids["student"], "title": "越权", "goal": "x"}).status_code == 403
    create_stage(client, ids, headers, "第二阶段")
    page1 = client.get("/api/v1/stages?limit=1", headers=headers["student"])
    assert page1.status_code == 200
    assert len(page1.json()["data"]["stages"]) == 1
    cursor = page1.json()["data"]["next_cursor"]
    assert len(client.get("/api/v1/stages", params={"limit": 1, "cursor": cursor}, headers=headers["student"]).json()["data"]["stages"]) == 1
    assert client.get("/api/v1/stages?cursor=invalid", headers=headers["student"]).status_code == 422
    detail = client.get(f"/api/v1/stages/{stage['id']}", headers=headers["student"])
    assert detail.json()["data"]["requirements"] == ["实验记录"]
    assert client.get(f"/api/v1/stages/{stage['id']}", headers=headers["stranger"]).status_code == 404
    assert client.patch(f"/api/v1/stages/{stage['id']}", headers=headers["student"], json={"expected_version": 1, "title": "学生修改"}).status_code == 403
    edited = client.patch(f"/api/v1/stages/{stage['id']}", headers=headers["mentor"], json={"expected_version": 1, "title": "开题新版"})
    assert edited.status_code == 200
    assert edited.json()["data"]["version"] == 2
    assert client.patch(f"/api/v1/stages/{stage['id']}", headers=headers["mentor"], json={"expected_version": 1, "title": "旧版本"}).status_code == 409
    evidence = {"source_id": ids["source"], "source_revision": 1, "locator": {"kind": "record_field", "field": "results"}, "quote": "已完成基线实验。"}
    key = uid()
    submitted = client.post(f"/api/v1/stages/{stage['id']}/submit", headers={**headers["student"], "Idempotency-Key": key}, json={"expected_version": 2, "evidence_refs": [evidence]})
    assert submitted.status_code == 200, submitted.text
    assert submitted.json()["data"]["status"] == "submitted"
    replay = client.post(f"/api/v1/stages/{stage['id']}/submit", headers={**headers["student"], "Idempotency-Key": key}, json={"expected_version": 2, "evidence_refs": [evidence]})
    assert replay.status_code == 200
    assert replay.json()["data"]["version"] == 3
    assert client.post(f"/api/v1/stages/{stage['id']}/review", headers=headers["student"], json={"expected_version": 3, "decision": "accept"}).status_code == 403
    reviewed = client.post(f"/api/v1/stages/{stage['id']}/review", headers=headers["mentor"], json={"expected_version": 3, "decision": "accept", "comment": "通过"})
    assert reviewed.status_code == 200
    assert reviewed.json()["data"]["status"] == "accepted"
    detail = client.get(f"/api/v1/stages/{stage['id']}", headers=headers["student"]).json()["data"]
    assert detail["submission"]["review_decision"] == "accept"
    assert client.patch(f"/api/v1/stages/{stage['id']}", headers=headers["mentor"], json={"expected_version": 4, "title": "不可修改"}).status_code == 400


def test_task_dependencies_transitions_events_and_permissions(context):
    client, sessions, ids, headers = context
    stage = create_stage(client, ids, headers)
    assert client.post("/api/v1/tasks", headers=headers["student"], json={"student_id": ids["student"], "stage_id": stage["id"], "title": "越权阶段任务"}).status_code == 403
    dependency = create_task(client, ids, headers, "先修任务")
    task = create_task(client, ids, headers, "阶段任务", stage_id=stage["id"], dependency_ids=[dependency["id"]], actor="mentor")
    assert task["blocking_reason"] == "依赖任务尚未完成"
    assert client.get(f"/api/v1/tasks/{task['id']}", headers=headers["stranger"]).status_code == 404
    assert client.patch(f"/api/v1/tasks/{task['id']}", headers=headers["student"], json={"expected_version": 1, "due_at": "2026-09-21"}).status_code == 403
    assert client.patch(f"/api/v1/tasks/{dependency['id']}", headers=headers["student"], json={"expected_version": 1, "dependency_ids": [task["id"]]}).status_code == 409
    page = client.get("/api/v1/tasks", params={"stage_id": stage["id"], "limit": 1}, headers=headers["student"])
    assert page.status_code == 200
    assert [item["id"] for item in page.json()["data"]["tasks"]] == [task["id"]]
    assert client.get("/api/v1/tasks?status=unknown", headers=headers["student"]).status_code == 422
    assert client.get("/api/v1/tasks?due_before=bad", headers=headers["student"]).status_code == 422
    assert client.get(f"/api/v1/tasks/{task['id']}", headers=headers["student"]).json()["data"]["dependency_ids"] == [dependency["id"]]

    def transition(task_id, version, status, actor="student", key=None):
        return client.post(f"/api/v1/tasks/{task_id}/transition", headers={**headers[actor], "Idempotency-Key": key or uid()}, json={"expected_version": version, "to_status": status})

    assert transition(task["id"], 1, "completed").status_code == 403
    assert transition(task["id"], 1, "in_progress").status_code == 200
    assert transition(task["id"], 2, "submitted").status_code == 400
    completed_dependency = transition(dependency["id"], 1, "completed")
    assert completed_dependency.status_code == 200
    assert completed_dependency.json()["data"]["status"] == "completed"
    assert transition(task["id"], 2, "submitted").status_code == 200
    assert transition(task["id"], 3, "completed").status_code == 403
    key = uid()
    accepted = transition(task["id"], 3, "completed", actor="mentor", key=key)
    assert accepted.status_code == 200
    assert accepted.json()["data"]["version"] == 4
    assert transition(task["id"], 3, "completed", actor="mentor", key=key).status_code == 200
    assert transition(task["id"], 3, "completed", actor="mentor").status_code == 409
    events = client.get(f"/api/v1/tasks/{task['id']}/events?limit=1", headers=headers["student"])
    assert events.status_code == 200
    assert events.json()["data"]["events"][0]["to_status"] == "completed"
    assert events.json()["data"]["next_cursor"]
    assert client.get(f"/api/v1/tasks/{task['id']}/events?cursor=invalid", headers=headers["student"]).status_code == 422
