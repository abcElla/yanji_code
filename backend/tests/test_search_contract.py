import hashlib
import json
from pathlib import Path
import pytest
from app import models as m
from app.errors import AppError
from app.internal_schemas import SearchIn
from app.service.internal_agent import InternalAgentService
from app.service.lexical_search import query_terms


def add_paper(db, ids, text, owner="student", visibility="private"):
    lab = ids["other_lab"] if owner == "outsider" else ids["lab"]
    file = m.File(lab_id=lab, owner_id=ids[owner], client_upload_id=m.uid(), purpose="paper", object_key=m.uid(),
                  sha256=hashlib.sha256(text.encode()).hexdigest(), size=len(text.encode()), mime="application/pdf",
                  upload_status="uploaded", scan_status="skipped")
    db.add(file); db.flush()
    paper = m.Paper(lab_id=lab, owner_id=ids[owner], title=text, file_id=file.id, visibility=visibility, ingest_status="ready")
    db.add(paper); db.flush()
    source = m.Source(lab_id=lab, owner_id=ids[owner], kind="paper", entity_id=paper.id, visibility=visibility, active_revision=1)
    db.add(source); db.flush(); paper.source_id = source.id
    db.add(m.SourceRevision(source_id=source.id, revision=1, locator_scheme="pdf_page", text_snapshot=text,
                           content_hash=hashlib.sha256(text.encode()).hexdigest(), file_id=file.id)); db.flush()
    db.add(m.Chunk(source_id=source.id, source_revision=1, chunk_id="page-2", text=text, locator={"kind":"pdf_page","page":2}))
    db.flush()
    return source.id


def test_twelve_chinese_queries_and_source_roundtrip(contract_env):
    sessions, _, ids = contract_env
    fixtures = json.loads((Path(__file__).parent / "fixtures/lexical_queries.json").read_text(encoding="utf-8"))
    with sessions() as db:
        sources = [add_paper(db, ids, item["text"]) for item in fixtures]
        hidden = add_paper(db, ids, "知识蒸馏", owner="peer")
        foreign = add_paper(db, ids, "知识蒸馏", owner="outsider", visibility="lab")
        run = m.AgentRun(lab_id=ids["lab"], student_id=ids["student"], requested_by=ids["student"],
                        kind="research_qa", subject={"student_id": ids["student"]}, input={"question": "材料"})
        db.add(run); db.commit()
        service = InternalAgentService(db); claim = service.claim(run.id, "search-test")
        for fixture, expected in zip(fixtures, sources):
            response = service.search(run.id, claim["attempt"], claim["lease_token"], SearchIn(query=fixture["query"], top_k=3))
            assert response["retrieval_mode"] == "lexical"
            assert expected in {item["source_id"] for item in response["chunks"]}, fixture
            assert hidden not in {item["source_id"] for item in response["chunks"]}
            assert foreign not in {item["source_id"] for item in response["chunks"]}
            item = next(x for x in response["chunks"] if x["source_id"] == expected)
            original = service.source(run.id, claim["attempt"], claim["lease_token"], expected, 1, item["locator"])
            assert item["text"] in original["excerpt"] and item["locator"]["page"] == 2
        assert all(len(term) >= 2 for term in query_terms("如何使用知识蒸馏？"))
        empty = service.search(run.id, claim["attempt"], claim["lease_token"], SearchIn(query="量子纠缠哈密顿量"))
        assert empty["chunks"] == []
        with pytest.raises(AppError):
            service.source(run.id, claim["attempt"], claim["lease_token"], sources[0], 2, None)
        later = add_paper(db, ids, "新知识蒸馏材料"); db.commit()
        response = service.search(run.id, claim["attempt"], claim["lease_token"], SearchIn(query="知识蒸馏"))
        assert later not in {x["source_id"] for x in response["chunks"]}
        with pytest.raises(AppError):
            service.search(run.id, claim["attempt"], claim["lease_token"], SearchIn(query="知识蒸馏", stage_id=m.uid()))
        db.get(m.Source, sources[0]).active_revision = 2; db.commit()
        with pytest.raises(AppError) as stale:
            service.search(run.id, claim["attempt"], claim["lease_token"], SearchIn(query="知识蒸馏"))
        assert stale.value.code == "SOURCE_STALE"


def test_mentor_search_rechecks_private_and_revoked_scope(contract_env):
    sessions, _, ids = contract_env
    with sessions() as db:
        public = add_paper(db, ids, "知识蒸馏软标签", visibility="lab")
        private = add_paper(db, ids, "知识蒸馏私有研究")
        run = m.AgentRun(lab_id=ids["lab"], student_id=ids["student"], requested_by=ids["mentor"],
                        kind="research_qa", subject={"student_id": ids["student"]}, input={"question":"知识蒸馏"})
        db.add(run); db.commit()
        service = InternalAgentService(db); claim = service.claim(run.id,"mentor-search")
        result = service.search(run.id,claim["attempt"],claim["lease_token"],SearchIn(query="知识蒸馏"))
        assert {row["source_id"] for row in result["chunks"]} == {public}
        with pytest.raises(AppError):
            service.source(run.id,claim["attempt"],claim["lease_token"],private,1,None)
        db.get(m.Mentorship,ids["link"]).active=False; db.commit()
        with pytest.raises(AppError) as denied:
            service.search(run.id,claim["attempt"],claim["lease_token"],SearchIn(query="知识蒸馏"))
        assert denied.value.code == "SCOPE_REVOKED"
