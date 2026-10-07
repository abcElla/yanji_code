import pytest
from app import models as m
from app.errors import AppError
from app.schemas import ExperimentPatch
from app.service.internal_agent import InternalAgentService
from app.service.records import RecordService
from scripts.seed_stage_rule_qa import prepare


def test_confirmed_facts_stage_rules_and_latest_revision(contract_env):
    sessions, client, ids = contract_env
    with sessions() as db:
        stage = prepare(db, ids["student"], ids["mentor"], ids["lab"]); db.commit()
    confirmed = []
    for vis in ("private", "mentors"):
        row = client.post("/api/v1/experiments", json={"purpose": vis, "task_id": stage["task_id"],
                          "visibility": vis, "results": "准确率为0.8"}).json()["data"]
        confirmed.append(client.post(f"/api/v1/experiments/{row['id']}/confirm", json={"expected_version": 1}).json()["data"])
    client.post("/api/v1/experiments", json={"purpose": "unconfirmed", "task_id": stage["task_id"]})
    with sessions() as db:
        mentor = db.get(m.User, ids["mentor"])
        run = m.AgentRun(lab_id=ids["lab"], student_id=ids["student"], requested_by=mentor.id,
                        kind="stage_plan", subject={"student_id": ids["student"], "stage_id": stage["stage_id"]}, input={})
        db.add(run); db.commit()
        service = InternalAgentService(db)
        claim = service.claim(run.id, "facts-test")
        context = service.context(run.id, claim["attempt"], claim["lease_token"])
        facts = context["confirmed_experiments"]
        assert [row["id"] for row in facts] == [confirmed[1]["id"]]
        assert facts[0]["confirmed_at"] and facts[0]["source_revision"] == 1
        assert context["stage_rule_source"]["source_id"] == stage["source_id"]
        ref = context["stage_rule_source"]
        excerpt = service.source(run.id, claim["attempt"], claim["lease_token"], ref["source_id"], 1, ref["locator"])
        assert "授权文献" in excerpt["excerpt"]
        student = db.get(m.User, ids["student"])
        records = RecordService(db, student)
        records.patch_experiment(confirmed[1]["id"], ExperimentPatch(expected_version=2, purpose="changed"))
        with pytest.raises(AppError) as stale:
            service.context(run.id, claim["attempt"], claim["lease_token"])
        assert stale.value.code == "SOURCE_STALE"
        new_run = m.AgentRun(lab_id=ids["lab"], student_id=student.id, requested_by=mentor.id,
                            kind="research_qa", subject={"student_id": student.id, "stage_id": stage["stage_id"]}, input={"question": "新事实"})
        db.add(new_run); db.commit()
        newer = service._snapshot(new_run, mentor)
        assert newer["confirmed_experiments"] == []
        assert newer["allowed_actions"] == []
        assert confirmed[1]["source_id"] not in {row["source_id"] for row in newer["source_versions"]}


def test_stage_filters_out_other_stage_facts(contract_env):
    sessions, client, ids = contract_env
    with sessions() as db:
        fixture = prepare(db, ids["student"], ids["mentor"], ids["lab"]); db.commit()
    row = client.post("/api/v1/experiments", json={"purpose": "无阶段的个人事实", "visibility": "lab"}).json()["data"]
    client.post(f"/api/v1/experiments/{row['id']}/confirm", json={"expected_version": 1})
    with sessions() as db:
        run = m.AgentRun(lab_id=ids["lab"], student_id=ids["student"], requested_by=ids["student"],
                        kind="research_qa", subject={"student_id": ids["student"], "stage_id": fixture["stage_id"]}, input={"question": "阶段材料"})
        db.add(run); db.commit()
        service = InternalAgentService(db)
        assert service._snapshot(run, db.get(m.User, ids["student"]))["confirmed_experiments"] == []
        rule = db.get(m.StageRuleSet, fixture["rule_id"])
        rule.rules_json = {"requirements": ["修改后的规则"]}; db.commit()
        with pytest.raises(AppError) as stale:
            service._snapshot(run, db.get(m.User, ids["student"]))
        assert stale.value.code == "CONTEXT_STALE"
