"""Prepare an isolated, explicitly test-only stage with authorized rule evidence."""
import argparse
import hashlib
import json
import uuid
import io
import time
import zipfile
from datetime import timedelta
from fastapi import UploadFile
from starlette.datastructures import Headers

from sqlalchemy import select
from app import models as m
from app.database import SessionLocal
from app.service.record_sources import ensure_record_chunks
from app.service.file_source import FileSourceService
from app.service.records import RecordService
from app.schemas import PaperCreate, NoteCreate, ExperimentCreate

SYNTHETIC_TEXT = "仅用于联调的合成文献：阅读研究问题、方法和局限。对照实验输入为整数x=0至9；标签为x小于5时0，否则1。基线方法始终预测0，阈值方法在x大于等于5时预测1。比较指标是十个样本的分类准确率。理论基线准确率0.5，阈值准确率1.0；这是预设合成答案，不是真实实验结果。无需外部数据或设备，验收条件为记录两个方法的预测列表、准确率和差异解释。"


def prepare_materials(db, student_id, lab_id, ids):
    """Create real private files and confirmed records, entirely synthetic."""
    actor = db.get(m.User, student_id)
    files = FileSourceService(db, actor)
    title = "联调合成文献（仅测试） " + ids["stage_id"]
    paper = db.scalar(select(m.Paper).where(m.Paper.owner_id == student_id, m.Paper.title == title, m.Paper.revoked_at.is_(None)))
    if paper is None:
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("[Content_Types].xml", '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>')
            archive.writestr("word/document.xml", '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>'+SYNTHETIC_TEXT+'</w:t></w:r></w:p></w:body></w:document>')
        buffer.seek(0)
        uploaded = files.upload(UploadFile(file=buffer, filename="synthetic-stage.docx", headers=Headers({"content-type":"application/vnd.openxmlformats-officedocument.wordprocessingml.document"})), "paper", lab_id, str(uuid.uuid5(uuid.UUID(ids["stage_id"]), "paper-upload")), "rule-qa-"+ids["stage_id"])
        result = files.create_paper(PaperCreate(file_id=uploaded["file_id"], title=title, visibility="lab"))
        paper = db.get(m.Paper, result["paper_id"])
    paper_id = paper.id
    for _ in range(40):
        db.commit(); db.expire_all()
        paper = db.get(m.Paper, paper_id)
        if paper.ingest_status == "ready": break
        if paper.ingest_status == "failed": raise ValueError("Synthetic paper parsing failed")
        time.sleep(1)
    if paper.ingest_status != "ready": raise ValueError("Start file Worker before preparing QA materials")
    records = RecordService(db, db.get(m.User, student_id))
    note = db.scalar(select(m.ReadingNote).where(m.ReadingNote.owner_id==student_id, m.ReadingNote.paper_id==paper.id, m.ReadingNote.task_id==ids["task_id"]))
    if note is None:
        created = records.create_note(NoteCreate(paper_id=paper.id, task_id=ids["task_id"], claims=[SYNTHETIC_TEXT], questions=["如何解释基线与阈值方法的合成准确率差异？"], source_refs=[{"source_id":paper.source_id, "source_revision":1, "locator":{"kind":"docx_paragraph", "paragraph":1}, "quote":SYNTHETIC_TEXT}]))
        note = db.get(m.ReadingNote, created["id"])
    if note.status == "draft": records.confirm_note(note.id, note.version)
    experiment = db.scalar(select(m.Experiment).where(m.Experiment.owner_id==student_id, m.Experiment.task_id==ids["task_id"]))
    if experiment is None:
        created = records.create_experiment(ExperimentCreate(task_id=ids["task_id"], purpose="仅测试：定义合成对照实验输入与验收条件", parameters={"test_only":True,"inputs":list(range(10)),"labels":[0]*5+[1]*5,"baseline":"always_zero","method":"threshold_5","metric":"accuracy"}, steps=["在合成整数数据上列出两种方法的预测", "计算准确率并解释差异"], results="尚未执行；0.5与1.0是合成参考答案，不能当作真实科研结果。", reflection="仅联调使用", visibility="lab"))
        experiment = db.get(m.Experiment, created["id"])
    if experiment.status == "draft": records.confirm_experiment(experiment.id, experiment.version)
    return {"paper_id":paper.id, "paper_source_id":paper.source_id, "note_id":note.id, "experiment_id":experiment.id}


def prepare(db, student_id, mentor_id, lab_id):
    link = db.scalar(select(m.Mentorship).where(m.Mentorship.student_id == student_id,
        m.Mentorship.mentor_id == mentor_id, m.Mentorship.lab_id == lab_id, m.Mentorship.active.is_(True)))
    members = db.scalars(select(m.Membership).where(m.Membership.lab_id == lab_id,
                                                  m.Membership.active.is_(True))).all()
    if not link or not any(x.user_id == mentor_id and x.role == "mentor" for x in members) or not any(x.user_id == student_id and x.role == "student" for x in members):
        raise ValueError("An active, authorized mentor/student relationship is required")
    lab = db.get(m.Lab, lab_id)
    if not lab or lab.status != "active" or any(not db.get(m.User, key) or db.get(m.User, key).status != "active" for key in (student_id, mentor_id)):
        raise ValueError("Lab and both users must be active")
    def key(kind):
        return str(uuid.uuid5(uuid.NAMESPACE_URL, f"yanji:stage-rule-qa-v1:{lab_id}:{student_id}:{kind}"))
    ids = {kind + "_id": key(kind) for kind in ("stage", "rule", "source", "task")}
    existing = db.get(m.Stage, ids["stage_id"])
    if existing:
        if existing.rule_set_id != ids["rule_id"] or not db.get(m.Source, ids["source_id"]):
            raise ValueError("QA fixture was changed; inspect before reuse")
        return ids
    rules = {"test_only": True, "title": "联调验收规则（仅测试）", "requirements": [
        "阅读一篇授权文献，记录研究问题、方法和局限，并提供可回查的来源引用。",
        "制定一个可执行的对照实验任务，写明目标、输入、验收条件与截止时间。"]}
    rule = m.StageRuleSet(id=ids["rule_id"], lab_id=lab_id, revision=1, rules_json=rules,
                         approved_by=mentor_id, effective_at=m.now() - timedelta(minutes=1))
    db.add(rule); db.flush()
    stage = m.Stage(id=ids["stage_id"], lab_id=lab_id, student_id=student_id,
                    title="联调验收阶段（仅测试）", goal="验证规则上下文、来源回查和阶段规划；不作为真实导师要求。",
                    due_at=m.now() + timedelta(days=7), rule_set_id=rule.id)
    source = m.Source(id=ids["source_id"], lab_id=lab_id, owner_id=mentor_id, kind="rule",
                      entity_id=rule.id, visibility="lab", active_revision=1)
    db.add_all([stage, source]); db.flush()
    content = json.dumps(rules, ensure_ascii=False)
    revision = m.SourceRevision(source_id=source.id, revision=1,
        content_hash=hashlib.sha256(content.encode()).hexdigest(), locator_scheme="record_field", text_snapshot=content)
    db.add(revision); ensure_record_chunks(db, revision)
    db.add(m.Task(id=ids["task_id"], lab_id=lab_id, student_id=student_id, stage_id=stage.id,
        title="联调验收：整理规则与文献阅读计划", description="仅测试任务，按授权规则提出计划。",
        type="reading", due_at=m.now()+timedelta(days=3), status="todo", priority=2,
        acceptance_criteria=["计划条目引用上述测试规则"], dependency_ids=[], origin="human", created_by=mentor_id))
    db.flush()
    return ids


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--student-id", required=True, type=uuid.UUID)
    parser.add_argument("--mentor-id", required=True, type=uuid.UUID)
    parser.add_argument("--lab-id", required=True, type=uuid.UUID)
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--with-materials", action="store_true", help="Also upload synthetic DOCX and confirm test records; requires --apply and file Worker")
    args = parser.parse_args()
    if args.with_materials and not args.apply: parser.error("--with-materials requires --apply")
    with SessionLocal() as db:
        ids = prepare(db, str(args.student_id), str(args.mentor_id), str(args.lab_id))
        if args.apply:
            db.commit()
            if args.with_materials:
                ids.update(prepare_materials(db, str(args.student_id), str(args.lab_id), ids))
        else: db.rollback()
    print(json.dumps({"applied": args.apply, **ids}, ensure_ascii=False))


if __name__ == "__main__":
    main()
