import uuid
from datetime import timedelta

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from app import models as m
from app.database import Base, get_db
from app.main import app
from app.security import hasher


def new_id():
    return str(uuid.uuid4())


@pytest.fixture
def setup():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)

    def override_db():
        with sessions() as db:
            yield db

    app.dependency_overrides[get_db] = override_db
    with TestClient(app) as client:
        yield client, sessions
    app.dependency_overrides.clear()
    engine.dispose()


def seed_lab(sessions):
    with sessions() as db:
        lab = m.Lab(name="测试实验室")
        mentor = m.User(username="mentor_test", display_name="导师", password_hash=hasher.hash("mentor-password-123"), account_role="mentor")
        other = m.User(username="other_test", display_name="其他用户", password_hash=hasher.hash("other-password-123"))
        db.add_all([lab, mentor, other])
        db.flush()
        db.add(m.Membership(lab_id=lab.id, user_id=mentor.id, role="mentor"))
        db.commit()
        return lab.id, mentor.id, other.id


def login(client, username, password):
    response = client.post("/api/v1/auth/login", json={"username": username, "password": password, "installation_id": new_id(), "device_label": "Test Android"})
    assert response.status_code == 200, response.text
    return response.json()["data"]["access_token"]


def auth(token):
    return {"Authorization": f"Bearer {token}"}


def test_identity_dashboard_students_and_notifications(setup):
    client, sessions = setup
    lab_id, mentor_id, other_id = seed_lab(sessions)
    registration = client.post("/api/v1/auth/register", json={"username": "student_test", "password": "student123", "display_name": "学生"})
    assert registration.status_code == 201, registration.text
    student_id = registration.json()["data"]["user_id"]
    student_token = login(client, "student_test", "student123")
    mentor_token = login(client, "mentor_test", "mentor-password-123")
    assert client.get("/api/v1/me", headers=auth(student_token)).json()["data"]["onboarding_status"] == "choose_mentor"
    home = client.get("/api/v1/dashboard", headers=auth(student_token))
    assert home.status_code == 200
    assert home.json()["data"]["role"] == "student"
    assert home.json()["data"]["collaboration_enabled"] is False
    assert home.json()["data"]["tasks"] == []
    application = client.post("/api/v1/mentor-applications", headers=auth(student_token), json={"mentor_id": mentor_id, "lab_id": lab_id})
    assert application.status_code == 201
    application_id = application.json()["data"]["application"]["id"]
    assert client.get("/api/v1/me", headers=auth(student_token)).json()["data"]["onboarding_status"] == "pending"
    assert client.get("/api/v1/mentor-applications/pending", headers=auth(mentor_token)).json()["data"]["applications"][0]["id"] == application_id
    assert client.post(f"/api/v1/mentor-applications/{application_id}/decision", headers=auth(mentor_token), json={"decision": "approve"}).status_code == 200

    with sessions() as db:
        db.add(m.Task(lab_id=lab_id, student_id=student_id, title="逾期任务", due_at=m.now() - timedelta(days=1), created_by=mentor_id))
        private_lab = m.Lab(name="其他实验室")
        db.add(private_lab)
        db.flush()
        db.add(m.Membership(lab_id=private_lab.id, user_id=student_id, role="student"))
        db.add(m.Task(lab_id=private_lab.id, student_id=student_id, title="其他实验室任务", created_by=student_id))
        first = m.Notification(recipient_id=student_id, business_key="one", type="task_due", target={"task_id": new_id()})
        second = m.Notification(recipient_id=student_id, business_key="two", type="report_due", target={"week_start": "2026-09-14"})
        foreign = m.Notification(recipient_id=other_id, business_key="foreign", type="private", target={"secret": "hidden"})
        db.add_all([first, second, foreign])
        db.commit()
        first_id, foreign_id = first.id, foreign.id

    me = client.get("/api/v1/me", headers=auth(student_token))
    assert me.status_code == 200
    assert me.json()["data"]["allowed_roles"] == ["student"]
    assert me.json()["data"]["mentorships"][0]["mentor_id"] == mentor_id
    assert client.get("/api/v1/client-config?platform=android&build=1").status_code == 200
    sessions_response = client.get("/api/v1/auth/sessions", headers=auth(student_token))
    assert sessions_response.status_code == 200
    assert len(sessions_response.json()["data"]) == 1
    assert sessions_response.json()["data"][0]["current"] is True

    student_dashboard = client.get("/api/v1/dashboard", headers=auth(student_token))
    assert student_dashboard.json()["data"]["counters"]["tasks_overdue"] == 1
    assert len(student_dashboard.json()["data"]["risks"]) == 1
    assert client.get("/api/v1/dashboard?role=student&student_id=" + other_id, headers=auth(student_token)).status_code == 403
    assert client.get("/api/v1/students", headers=auth(student_token)).status_code == 403
    mentor_students = client.get("/api/v1/students", headers=auth(mentor_token))
    assert mentor_students.json()["data"]["students"][0]["id"] == student_id
    mentor_dashboard = client.get("/api/v1/dashboard?role=mentor&student_id=" + student_id, headers=auth(mentor_token))
    assert mentor_dashboard.json()["data"]["counters"]["tasks_total"] == 1
    assert client.get("/api/v1/dashboard?role=mentor&student_id=" + other_id, headers=auth(mentor_token)).status_code == 403

    page1 = client.get("/api/v1/notifications?limit=1", headers=auth(student_token))
    assert page1.status_code == 200
    cursor = page1.json()["data"]["next_cursor"]
    assert cursor
    page2 = client.get("/api/v1/notifications", params={"limit": 1, "cursor": cursor}, headers=auth(student_token))
    assert page2.status_code == 200
    assert page2.json()["data"]["items"][0]["id"] != page1.json()["data"]["items"][0]["id"]
    assert client.get("/api/v1/notifications?cursor=invalid", headers=auth(student_token)).status_code == 422
    assert client.post(f"/api/v1/notifications/{foreign_id}/read", headers=auth(student_token)).status_code == 404
    read = client.post(f"/api/v1/notifications/{first_id}/read", headers=auth(student_token))
    assert read.status_code == 200
    assert read.json()["data"]["notification"]["read_at"]
    assert len(client.get("/api/v1/notifications?unread_only=true", headers=auth(student_token)).json()["data"]["items"]) == 1


def test_session_revocation_password_change_and_login_limit(setup):
    client, sessions = setup
    seed_lab(sessions)
    first = login(client, "mentor_test", "mentor-password-123")
    second = login(client, "mentor_test", "mentor-password-123")
    sessions_data = client.get("/api/v1/auth/sessions", headers=auth(first)).json()["data"]
    current_id = next(item["id"] for item in sessions_data if item["current"])
    other_id = next(item["id"] for item in sessions_data if not item["current"])
    assert client.delete(f"/api/v1/auth/sessions/{other_id}", headers=auth(first)).status_code == 200
    assert client.get("/api/v1/me", headers=auth(second)).status_code == 401
    assert client.post("/api/v1/auth/password", headers=auth(first), json={"current_password": "mentor-password-123", "new_password": "newmentor12"}).status_code == 200
    assert client.get("/api/v1/me", headers=auth(first)).status_code == 401
    third = login(client, "mentor_test", "newmentor12")
    assert client.post("/api/v1/auth/logout", headers=auth(third)).status_code == 200
    assert client.get("/api/v1/me", headers=auth(third)).status_code == 401
    for _ in range(5):
        assert client.post("/api/v1/auth/login", json={"username": "missing_test", "password": "wrong-password", "installation_id": new_id(), "device_label": "test"}).status_code == 401
    assert client.post("/api/v1/auth/login", json={"username": "missing_test", "password": "wrong-password", "installation_id": new_id(), "device_label": "test"}).status_code == 429


def test_mentor_application_rejection_and_retry(setup):
    client, sessions = setup
    lab_id, mentor_id, _ = seed_lab(sessions)
    assert client.post("/api/v1/auth/register", json={"username": "applicant", "password": "secret12", "display_name": "申请者"}).status_code == 201
    student_token = login(client, "applicant", "secret12")
    mentor_token = login(client, "mentor_test", "mentor-password-123")
    student_headers, mentor_headers = auth(student_token), auth(mentor_token)
    mentors = client.get("/api/v1/mentors", headers=student_headers).json()["data"]["mentors"]
    assert {"mentor_id": mentor_id, "lab_id": lab_id, "display_name": "导师", "lab_name": "测试实验室"} in mentors
    body = {"mentor_id": mentor_id, "lab_id": lab_id}
    first = client.post("/api/v1/mentor-applications", headers=student_headers, json=body)
    first_id = first.json()["data"]["application"]["id"]
    assert client.post("/api/v1/mentor-applications", headers=student_headers, json=body).status_code == 409
    assert client.post(f"/api/v1/mentor-applications/{first_id}/decision", headers=student_headers, json={"decision": "approve"}).status_code == 404
    assert client.post(f"/api/v1/mentor-applications/{first_id}/decision", headers=mentor_headers, json={"decision": "reject"}).status_code == 422
    rejected = client.post(f"/api/v1/mentor-applications/{first_id}/decision", headers=mentor_headers, json={"decision": "reject", "reason": "名额已满"})
    assert rejected.status_code == 200
    latest = client.get("/api/v1/mentor-applications/me", headers=student_headers).json()["data"]["application"]
    assert latest["status"] == "rejected" and latest["rejection_reason"] == "名额已满"
    assert client.get("/api/v1/me", headers=student_headers).json()["data"]["onboarding_status"] == "choose_mentor"
    second = client.post("/api/v1/mentor-applications", headers=student_headers, json=body)
    assert second.status_code == 201
    second_id = second.json()["data"]["application"]["id"]
    assert second_id != first_id
    assert client.post(f"/api/v1/mentor-applications/{second_id}/decision", headers=mentor_headers, json={"decision": "approve"}).status_code == 200
    assert client.get("/api/v1/me", headers=student_headers).json()["data"]["onboarding_status"] == "joined"
    assert client.post("/api/v1/mentor-applications", headers=student_headers, json=body).status_code == 409
