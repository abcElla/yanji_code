import uuid
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, select
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool
from app import models as m
from app.database import Base, get_db
from app.main import app
from app.service import auth


@pytest.fixture
def client_db():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)
    def override():
        with sessions() as db:
            yield db
    app.dependency_overrides[get_db] = override
    try:
        with TestClient(app, raise_server_exceptions=False) as client:
            yield client, sessions
    finally:
        app.dependency_overrides.clear()
        engine.dispose()


def assert_result(response, code):
    body = response.json()
    assert set(body) == {"code", "data", "message"}
    assert body["code"] == code
    assert response.headers["X-Request-Id"]
    return body["data"]


def test_open_registration_and_login(client_db):
    client, sessions = client_db
    body = {"username": "Student_NEW", "password": "student123", "display_name": "学生甲"}
    registered = client.post("/api/v1/auth/register", json=body)
    assert registered.status_code == 201
    user_id = assert_result(registered, 0)["user_id"]
    login = client.post("/api/v1/auth/login", json={"username": "student_new", "password": body["password"], "installation_id": str(uuid.uuid4()), "device_label": "test"})
    data = assert_result(login, 0)
    assert data["user"]["id"] == user_id
    assert data["user"]["allowed_roles"] == ["student"]
    assert data["user"]["account_role"] == "student"
    me = client.get("/api/v1/me", headers={"Authorization": "Bearer " + data["access_token"]})
    me_data = assert_result(me, 0)
    assert me_data["memberships"] == []
    assert me_data["onboarding_status"] == "choose_mentor"
    assert me_data["collaboration_enabled"] is False
    with sessions() as db:
        assert db.scalar(select(m.User).where(m.User.id == user_id)).account_role == "student"
    duplicate = client.post("/api/v1/auth/register", json=body)
    assert duplicate.status_code == 409
    assert assert_result(duplicate, 40900)["error_code"] == "INVALID_STATE"


@pytest.mark.parametrize("extra", [{"invite_code": "invalid"}, {"role": "admin"}, {"mentor_id": str(uuid.uuid4())}, {"role": "student", "lab_id": str(uuid.uuid4())}])
def test_registration_cannot_assign_identity(client_db, extra):
    client, sessions = client_db
    response = client.post("/api/v1/auth/register", json={"username": "new_account", "password": "student123", "display_name": "甲", **extra})
    assert response.status_code == 422
    assert_result(response, 42200)
    with sessions() as db:
        assert db.scalar(select(m.User).where(m.User.username == "new_account")) is None


def test_self_service_mentor_registration_and_student_approval(client_db):
    client, sessions = client_db
    for username, role in (("mentor_new", "mentor"), ("student_new", "student")):
        response = client.post("/api/v1/auth/register", json={
            "username": username, "display_name": username, "password": "secret12", "role": role,
        })
        assert response.status_code == 201, response.text

    def headers(username):
        response = client.post("/api/v1/auth/login", json={
            "username": username, "password": "secret12", "installation_id": str(uuid.uuid4()), "device_label": "test",
        })
        return {"Authorization": "Bearer " + assert_result(response, 0)["access_token"]}

    mentor_headers, student_headers = headers("mentor_new"), headers("student_new")
    mentor_me = assert_result(client.get("/api/v1/me", headers=mentor_headers), 0)
    assert mentor_me["user"]["account_role"] == "mentor"
    assert mentor_me["allowed_roles"] == ["mentor"]
    assert mentor_me["onboarding_status"] == "joined"
    assert mentor_me["collaboration_enabled"] is True
    home = assert_result(client.get("/api/v1/dashboard", headers=mentor_headers), 0)
    assert home["role"] == "mentor" and home["counters"]["students_total"] == 0
    assert assert_result(client.get("/api/v1/students", headers=mentor_headers), 0)["students"] == []
    mentors = assert_result(client.get("/api/v1/mentors", headers=student_headers), 0)["mentors"]
    target = {key: mentors[0][key] for key in ("mentor_id", "lab_id")}
    assert client.post("/api/v1/mentor-applications", headers=mentor_headers, json=target).status_code == 403
    assert client.post("/api/v1/tasks", headers=student_headers, json={"student_id": str(uuid.uuid4()), "title": "越权任务"}).status_code == 403
    applied = client.post("/api/v1/mentor-applications", headers=student_headers, json=target)
    application_id = assert_result(applied, 0)["application"]["id"]
    approved = client.post(f"/api/v1/mentor-applications/{application_id}/decision", headers=mentor_headers, json={"decision": "approve"})
    assert approved.status_code == 200
    joined = assert_result(client.get("/api/v1/me", headers=student_headers), 0)
    assert joined["collaboration_enabled"] is True
    assert joined["memberships"] == [{"lab_id": target["lab_id"], "role": "student"}]
    assert joined["mentorships"][0]["mentor_id"] == target["mentor_id"]
    with sessions() as db:
        assert len(list(db.scalars(select(m.Lab)))) == 1


def test_mentor_search_filters_pagination_and_application(client_db):
    client, sessions = client_db
    ids = {}
    with sessions() as db:
        for name, role, status, lab_status, member_active in [
            ("张华", "mentor", "active", "active", True),
            ("张明", "mentor", "active", "active", True),
            ("李明", "mentor", "active", "active", True),
            ("100%_导师", "mentor", "active", "active", True),
            ("张学生", "student", "active", "active", True),
            ("张停用账号", "mentor", "disabled", "active", True),
            ("张停用实验室", "mentor", "active", "disabled", True),
            ("张停用成员", "mentor", "active", "active", False),
        ]:
            user = m.User(username="search_" + str(len(ids)), display_name=name,
                          password_hash="unused", account_role=role, status=status)
            lab = m.Lab(name=name + "实验室", status=lab_status)
            db.add_all([user, lab])
            db.flush()
            # Even an inconsistent mentor membership must not expose a student account.
            db.add(m.Membership(user_id=user.id, lab_id=lab.id, role="mentor", active=member_active))
            ids[name] = user.id
        db.commit()
    registered = client.post("/api/v1/auth/register", json={
        "username": "search_student", "display_name": "搜索学生", "password": "secret12", "role": "student",
    })
    assert registered.status_code == 201
    login = client.post("/api/v1/auth/login", json={
        "username": "search_student", "password": "secret12", "installation_id": str(uuid.uuid4()), "device_label": "test",
    })
    headers = {"Authorization": "Bearer " + assert_result(login, 0)["access_token"]}
    assert client.get("/api/v1/mentors").status_code == 401
    result = assert_result(client.get("/api/v1/mentors", headers=headers, params={"keyword": " 张 "}), 0)
    assert {row["display_name"] for row in result["mentors"]} == {"张华", "张明"}
    matched = assert_result(client.get("/api/v1/mentors", headers=headers, params={"keyword": ids["李明"][:12].upper()}), 0)
    assert [row["mentor_id"] for row in matched["mentors"]] == [ids["李明"]]
    for keyword in ("%", "_"):
        literal = assert_result(client.get("/api/v1/mentors", headers=headers, params={"keyword": keyword}), 0)
        assert [row["display_name"] for row in literal["mentors"]] == ["100%_导师"]
    assert assert_result(client.get("/api/v1/mentors", headers=headers, params={"keyword": "无匹配姓名"}), 0) == {"mentors": [], "next_cursor": None}
    cursor, seen = None, []
    for _ in range(5):
        params = {"limit": 1, **({"cursor": cursor} if cursor else {})}
        page = assert_result(client.get("/api/v1/mentors", headers=headers, params=params), 0)
        seen.extend(row["mentor_id"] for row in page["mentors"])
        cursor = page["next_cursor"]
        if cursor is None:
            break
    assert len(seen) == len(set(seen)) == 4
    for params in ({"cursor": "invalid"}, {"limit": 0}, {"limit": 101}, {"keyword": "x" * 101}):
        assert client.get("/api/v1/mentors", headers=headers, params=params).status_code == 422
    selected = result["mentors"][0]
    application = client.post("/api/v1/mentor-applications", headers=headers, json={
        "mentor_id": selected["mentor_id"], "lab_id": selected["lab_id"],
    })
    assert application.status_code == 201
    assert application.json()["data"]["application"]["mentor_id"] == selected["mentor_id"]


@pytest.mark.parametrize("password,display_name,expected", [
    ("a" * 5, "甲", 422), ("a" * 6, "甲", 201),
    ("a" * 12, "甲", 201), ("a" * 13, "甲", 422),
    ("abcdef", "", 422), ("abcdef", "甲" * 50, 201),
    ("abcdef", "甲" * 51, 422),
])
def test_registration_field_lengths(client_db, password, display_name, expected):
    client, _ = client_db
    response = client.post("/api/v1/auth/register", json={
        "username": "length_test", "password": password, "display_name": display_name,
    })
    assert response.status_code == expected


@pytest.mark.parametrize("new_password,expected", [
    ("a" * 5, 422), ("a" * 6, 200), ("a" * 12, 200), ("a" * 13, 422),
])
def test_new_password_length(client_db, new_password, expected):
    client, _ = client_db
    client.post("/api/v1/auth/register", json={
        "username": "password_test", "password": "initial123", "display_name": "甲",
    })
    login = client.post("/api/v1/auth/login", json={
        "username": "password_test", "password": "initial123",
        "installation_id": str(uuid.uuid4()), "device_label": "test",
    })
    token = assert_result(login, 0)["access_token"]
    response = client.post("/api/v1/auth/password", headers={"Authorization": "Bearer " + token}, json={
        "current_password": "initial123", "new_password": new_password,
    })
    assert response.status_code == expected


def test_errors_health_and_runtime_openapi(client_db, monkeypatch):
    client, sessions = client_db
    assert assert_result(client.get("/health/live"), 0) == {"status": "ok"}
    for response, status in [(client.get("/nonexistent"), 404), (client.post("/health/live"), 405),
                             (client.get("/api/v1/me"), 401),
                             (client.post("/api/v1/auth/register", content='{"username":"test",}', headers={"Content-Type": "application/json"}), 422)]:
        assert response.status_code == status
        assert_result(response, status * 100)
    def broken(*args, **kwargs):
        raise RuntimeError("private database details")
    monkeypatch.setattr(auth, "verify_password", broken)
    response = client.post("/api/v1/auth/login", json={"username": "test", "password": "student123456", "installation_id": str(uuid.uuid4()), "device_label": "test"})
    assert response.status_code == 500
    assert assert_result(response, 50000)["error_code"] == "INTERNAL_ERROR"
    assert "private database details" not in response.text
    schema = client.get("/openapi.json").json()
    request = schema["components"]["schemas"]["RegisterIn"]
    assert "invite_code" not in request["properties"]
    result = schema["paths"]["/api/v1/auth/register"]["post"]["responses"]["201"]["content"]["application/json"]["schema"]
    assert set(result["required"]) == {"code", "data", "message"}
