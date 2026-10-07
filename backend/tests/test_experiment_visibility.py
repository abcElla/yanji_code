from app import models as m


def test_experiment_list_detail_filter_and_revocation(contract_env):
    sessions, client, ids = contract_env
    rows = []
    for visibility in ("private", "mentors", "lab"):
        response = client.post("/api/v1/experiments", json={"purpose": visibility, "results": "test", "visibility": visibility})
        assert response.status_code == 201
        row = response.json()["data"]
        assert client.post(f"/api/v1/experiments/{row['id']}/confirm", json={"expected_version": 1}).status_code == 200
        rows.append(row)
    draft = client.post("/api/v1/experiments", json={"purpose": "draft", "visibility": "mentors"}).json()["data"]
    own = client.get("/api/v1/experiments", params={"limit": 2}).json()["data"]
    assert len(own["experiments"]) == 2 and own["next_cursor"]
    assert "results" not in own["experiments"][0] and "file_ids" not in own["experiments"][0]
    next_page = client.get("/api/v1/experiments", params={"limit": 2, "cursor": own["next_cursor"]}).json()["data"]
    assert len({row["id"] for row in own["experiments"] + next_page["experiments"]}) == 4
    mentor = {"X-Test-Actor": "mentor"}
    visible = client.get("/api/v1/experiments", headers=mentor).json()["data"]["experiments"]
    assert {x["purpose"] for x in visible} == {"mentors", "lab"}
    assert client.get("/api/v1/experiments/" + rows[0]["id"], headers=mentor).status_code == 404
    assert client.get("/api/v1/experiments/" + draft["id"], headers=mentor).status_code == 404
    assert client.get("/api/v1/experiments/" + rows[1]["id"], headers=mentor).status_code == 200
    assert client.get("/api/v1/experiments/" + rows[1]["id"], headers=mentor).json()["data"]["source_revision"] == 1
    assert client.get("/api/v1/experiments/" + rows[2]["id"], headers={"X-Test-Actor": "peer"}).status_code == 404
    with sessions() as db:
        foreign = m.Task(lab_id=ids["lab"], student_id=ids["peer"], title="foreign", created_by=ids["peer"])
        db.add(foreign); db.commit(); task_id = foreign.id
    assert client.get("/api/v1/experiments", params={"task_id": task_id}).status_code == 404
    assert client.get("/api/v1/experiments", params={"cursor": "bad"}).status_code == 422
    changed = client.patch("/api/v1/experiments/" + rows[1]["id"], json={"expected_version": 2, "purpose": "changed"})
    assert changed.status_code == 200 and changed.json()["data"]["status"] == "draft"
    assert client.get("/api/v1/experiments/" + rows[1]["id"], headers=mentor).status_code == 404
    with sessions() as db:
        db.get(m.Mentorship, ids["link"]).active = False; db.commit()
    assert client.get("/api/v1/experiments", headers=mentor, params={"student_id": ids["student"]}).status_code == 403
    assert client.get("/api/v1/experiments/" + rows[2]["id"], headers=mentor).status_code == 404
