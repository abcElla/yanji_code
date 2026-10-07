from datetime import datetime, timezone
from app import models as m


def test_history_scope_paging_redaction_and_recovery(contract_env):
    sessions, client, ids = contract_env
    with sessions() as db:
        for i in range(6):
            db.add(m.AgentRun(id=f"00000000-0000-0000-0000-{i+1:012d}", lab_id=ids["lab"],
                student_id=ids["student"], requested_by=ids["student"], kind="research_qa",
                subject={"student_id": ids["student"], "client_context": {"secret": "hidden"}},
                input={"question": "研究问题", "lease_token": "hidden", "internal_url": "hidden", "week_start": {"secret": "hidden"}},
                created_at=datetime(2026, 10, 6, tzinfo=timezone.utc)))
        db.add(m.AgentRun(lab_id=ids["lab"], student_id=ids["peer"], requested_by=ids["peer"],
                         kind="risk_brief", subject={"student_id": ids["peer"]}, input={"horizon_days": 7}))
        db.commit()
    cursor, seen = None, []
    for _ in range(3):
        response = client.get("/api/v1/agent-runs", params={"limit": 2, **({"cursor": cursor} if cursor else {})})
        assert response.status_code == 200, response.text
        data = response.json()["data"]
        assert "hidden" not in response.text
        seen.extend(item["id"] for item in data["runs"])
        cursor = data["next_cursor"]
    assert len(set(seen)) == 6 and seen == sorted(seen, reverse=True) and cursor is None
    detail = client.get("/api/v1/agent-runs/" + seen[0]).json()["data"]
    assert detail["input"] == {"question": "研究问题"} and detail["student_id"] == ids["student"]
    assert detail["created_at"].endswith("Z") or detail["created_at"].endswith("+00:00")
    assert client.get("/api/v1/agent-runs", params={"student_id": ids["peer"]}).status_code == 403
    assert client.get("/api/v1/agent-runs", params={"kind": "risk_brief"}).json()["data"]["runs"] == []
    for params in ({"cursor": "bad"}, {"kind": "unknown"}, {"limit": 101}):
        assert client.get("/api/v1/agent-runs", params=params).status_code == 422
    mentor = {"X-Test-Actor": "mentor"}
    first = client.get("/api/v1/agent-runs", headers=mentor, params={"student_id": ids["student"], "limit": 2}).json()["data"]
    assert len(first["runs"]) == 2
    assert client.get("/api/v1/agent-runs", params={"cursor": first["next_cursor"] + "!"}).status_code == 422
    with sessions() as db:
        db.get(m.Mentorship, ids["link"]).active = False; db.commit()
    assert client.get("/api/v1/agent-runs", headers=mentor, params={"student_id": ids["student"], "cursor": first["next_cursor"]}).status_code == 403
    assert client.get("/api/v1/agent-runs/" + seen[0], headers=mentor).status_code == 404


def test_runtime_openapi_has_concrete_models(contract_env):
    _, client, _ = contract_env
    spec = client.get("/openapi.json").json()
    assert "RunSummary" in spec["components"]["schemas"]
    assert "ExperimentSummary" in spec["components"]["schemas"]
    for path in ("/api/v1/agent-runs", "/api/v1/experiments"):
        assert "$ref" in spec["paths"][path]["get"]["responses"]["200"]["content"]["application/json"]["schema"]
