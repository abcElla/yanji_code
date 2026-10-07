"""Build Apifox-compatible OpenAPI 3.0 from the reviewed interface contract."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
contract = (ROOT.parent / "02-接口与数据契约.md").read_text(encoding="utf-8")
paths = {}
implemented = {
    "POST /auth/register", "POST /auth/login", "POST /auth/logout", "GET /auth/sessions",
    "DELETE /auth/sessions/{id}", "POST /auth/password", "GET /me", "GET /mentors",
    "POST /mentor-applications", "GET /mentor-applications/me", "GET /mentor-applications/pending",
    "POST /mentor-applications/{id}/decision",
    "GET /client-config", "GET /dashboard", "GET /students", "GET /notifications",
    "POST /notifications/{id}/read", "POST /stages", "GET /stages",
    "GET /stages/{id}", "PATCH /stages/{id}", "POST /stages/{id}/submit", "POST /stages/{id}/review",
    "GET /tasks", "POST /tasks", "GET /tasks/{id}", "PATCH /tasks/{id}",
    "POST /tasks/{id}/transition", "GET /tasks/{id}/events", "GET /weekly-reports",
    "POST /weekly-reports", "GET /weekly-reports/{id}", "PATCH /weekly-reports/{id}",
    "POST /weekly-reports/{id}/submit", "POST /weekly-reports/{id}/reviews",
    "POST /experiments", "GET /experiments/{id}", "PATCH /experiments/{id}",
    "POST /experiments/{id}/confirm", "POST /notes", "GET /notes/{id}",
    "PATCH /notes/{id}", "POST /notes/{id}/confirm", "GET /review-drafts/{id}",
    "PATCH /review-drafts/{id}",
    "POST /agent-runs", "GET /agent-runs/{id}",
    "GET /agent-runs/{id}/events", "POST /agent-runs/{id}/cancel", "POST /agent-runs/{id}/retry",
    "GET /proposals", "GET /proposals/{id}", "POST /proposals/{id}/approve", "POST /proposals/{id}/reject",
    "POST /files", "GET /files/{id}", "GET /files/{id}/download",
    "POST /papers", "GET /papers", "GET /papers/{id}", "DELETE /papers/{id}",
    "POST /papers/{id}/reingest", "GET /sources/{id}",
}
names = {
    "POST /auth/register": "注册账号", "POST /auth/login": "登录", "POST /auth/logout": "退出登录",
    "GET /auth/sessions": "会话列表", "DELETE /auth/sessions/{id}": "撤销会话",
    "POST /auth/password": "修改密码", "GET /me": "我的信息", "GET /mentors": "可选导师列表",
    "POST /mentor-applications": "申请导师", "GET /mentor-applications/me": "我的导师申请",
    "GET /mentor-applications/pending": "待审批导师申请", "POST /mentor-applications/{id}/decision": "审批导师申请",
    "GET /client-config": "客户端配置", "GET /dashboard": "工作总览", "GET /students": "学生列表",
    "GET /notifications": "消息列表", "POST /notifications/{id}/read": "标记已读",
    "POST /stages": "创建阶段", "GET /stages": "阶段列表", "GET /stages/{id}": "阶段详情",
    "PATCH /stages/{id}": "编辑阶段", "POST /stages/{id}/submit": "提交阶段",
    "POST /stages/{id}/review": "审阅阶段", "GET /tasks": "任务列表",
    "POST /tasks": "创建任务", "GET /tasks/{id}": "任务详情", "PATCH /tasks/{id}": "编辑任务",
    "POST /tasks/{id}/transition": "变更任务状态", "GET /tasks/{id}/events": "任务动态",
    "POST /files": "上传文件", "GET /files/{id}": "文件详情", "GET /files/{id}/download": "下载文件",
    "POST /papers": "导入文献", "GET /papers": "文献列表", "GET /papers/{id}": "文献详情",
    "POST /papers/{id}/reingest": "重新解析", "GET /sources/{id}": "查看来源",
    "DELETE /papers/{id}": "撤销文献", "POST /experiments": "创建实验",
    "GET /experiments/{id}": "实验详情", "PATCH /experiments/{id}": "编辑实验",
    "POST /experiments/{id}/confirm": "确认实验", "POST /notes": "创建笔记",
    "GET /notes/{id}": "笔记详情", "PATCH /notes/{id}": "编辑笔记",
    "POST /notes/{id}/confirm": "确认笔记", "GET /weekly-reports": "周报列表",
    "POST /weekly-reports": "创建周报", "GET /weekly-reports/{id}": "周报详情",
    "PATCH /weekly-reports/{id}": "编辑周报", "POST /weekly-reports/{id}/submit": "提交周报",
    "POST /weekly-reports/{id}/reviews": "审阅周报", "GET /review-drafts/{id}": "反馈草稿详情",
    "PATCH /review-drafts/{id}": "编辑反馈草稿", "POST /agent-runs": "发起智能任务",
    "GET /agent-runs/{id}": "智能任务详情", "GET /agent-runs/{id}/events": "智能任务进度",
    "POST /agent-runs/{id}/cancel": "取消智能任务", "POST /agent-runs/{id}/retry": "重试智能任务",
    "GET /proposals": "建议列表", "GET /proposals/{id}": "建议详情",
    "POST /proposals/{id}/approve": "采纳建议", "POST /proposals/{id}/reject": "拒绝建议",
    "POST /internal/v1/runs/{id}/claim": "认领任务", "POST /internal/v1/runs/{id}/heartbeat": "续期租约",
    "GET /internal/v1/runs/{id}/context": "获取上下文", "POST /internal/v1/runs/{id}/search": "检索证据",
    "GET /internal/v1/runs/{id}/sources/{source_id}": "读取来源",
    "POST /internal/v1/runs/{id}/events": "上报进度",
    "POST /internal/v1/runs/{id}/finalize": "提交结果", "POST /internal/v1/runs/{id}/fail": "上报失败",
}
S = {"type": "string"}
U = {"type": "string", "format": "uuid"}
I = {"type": "integer"}
DT = {"type": "string", "format": "date-time"}
arr = lambda schema: {"type": "array", "items": schema}
obj = lambda fields, required=(): {"type": "object", "properties": fields, "required": list(required)}
ref = lambda name: {"$ref": "#/components/schemas/" + name}
schemas = {
    "MentorApplication": obj({"id": U, "student_id": U, "mentor_id": U, "lab_id": U, "status": {"type": "string", "enum": ["pending", "approved", "rejected"]}, "rejection_reason": {"type": "string", "nullable": True}, "created_at": DT, "decided_at": {"type": "string", "format": "date-time", "nullable": True}}, ["id", "student_id", "mentor_id", "lab_id", "status", "created_at"]),
    "Error": obj({"code": {"type": "integer", "minimum": 1}, "data": obj({"error_code": S, "retryable": {"type": "boolean"}, "details": {"type": "object"}}, ["error_code", "retryable", "details"]), "message": S}, ["code", "data", "message"]),
    "EvidenceLocator": obj({"kind": {"type": "string", "enum": ["pdf_page", "docx_paragraph", "record_field"]}, "page": I, "paragraph": I, "field": S}, ["kind"]),
    "EvidenceRef": obj({"source_id": U, "source_revision": I, "chunk_id": S, "locator": ref("EvidenceLocator"), "quote": {"type": "string", "maxLength": 300}}, ["source_id", "source_revision", "locator", "quote"]),
    "ReportItem": obj({"id": U, "text": S, "origin": {"type": "string", "enum": ["human", "agent", "human_edited"]}, "source_refs": arr(ref("EvidenceRef"))}, ["id", "text", "origin", "source_refs"]),
    "Task": obj({"id": U, "lab_id": U, "student_id": U, "stage_id": U, "title": S, "description": S, "type": {"type": "string", "enum": ["reading", "experiment", "writing", "other"]}, "due_at": DT, "status": {"type": "string", "enum": ["todo", "in_progress", "blocked", "submitted", "completed"]}, "priority": {"type": "integer", "minimum": 1, "maximum": 3}, "dependency_ids": arr(U), "acceptance_criteria": arr(S), "origin": {"type": "string", "enum": ["human", "agent_approved"]}, "created_by": U, "version": I, "is_overdue": {"type": "boolean"}, "blocking_reason": S}, ["id", "student_id", "title", "status", "version"]),
    "Stage": obj({"id": U, "lab_id": U, "student_id": U, "title": S, "goal": S, "due_at": DT, "status": S, "rule_set_id": U, "version": I}, ["id", "student_id", "title", "goal", "status", "version"]),
    "WeeklyReport": obj({"id": U, "lab_id": U, "student_id": U, "week_start": {"type": "string", "format": "date"}, "status": {"type": "string", "enum": ["draft", "submitted", "reviewed", "changes_requested"]}, "current_revision": I, "version": I, "done_items": arr(ref("ReportItem")), "issues": arr(ref("ReportItem")), "next_plan": arr(ref("ReportItem")), "help_needed": arr(ref("ReportItem"))}, ["id", "student_id", "week_start", "status", "version"]),
    "AgentResult": obj({"outcome": {"type": "string", "enum": ["ok", "insufficient_evidence", "needs_input"]}, "summary": S, "claims": arr(obj({"text": S, "source_refs": arr(ref("EvidenceRef"))})), "missing_inputs": arr(S), "proposal_ids": arr(U), "limitations": arr(S)}, ["outcome", "summary"]),
    "Run": obj({"id": U, "kind": S, "status": {"type": "string", "enum": ["queued", "running", "succeeded", "failed", "cancelled"]}, "step": S, "started_at": DT, "finished_at": DT, "result": ref("AgentResult"), "error": {"type": "object"}, "proposal_ids": arr(U), "version": I, "queue": {"type": "object", "nullable": True, "properties": {"waiting_seconds": I, "delayed": {"type": "boolean"}, "message": S}, "description": "queued 时返回排队时长、积压标记与可展示提示；其他状态为 null"}}, ["id", "kind", "status"]),
    "Proposal": obj({"id": U, "run_id": U, "action_type": {"type": "string", "enum": ["task.create_batch", "task.reschedule_batch", "weekly_report.draft", "reading_note.draft", "mentor_feedback.draft"]}, "target_student_id": U, "payload": {"type": "object"}, "reason": S, "source_refs": arr(ref("EvidenceRef")), "base_versions": arr(obj({"type": S, "id": U, "version": I})), "status": {"type": "string", "enum": ["pending", "applied", "rejected", "expired"]}, "version": I, "expires_at": DT, "execution_receipt": {"type": "object"}}, ["id", "run_id", "action_type", "status", "version"]),
}

# Detailed request and response shapes for the cross-team workflows.
shapes = {
    "POST /auth/register": (obj({"username": {"type": "string", "pattern": "^[A-Za-z0-9_]{4,32}$"}, "password": {"type": "string", "minLength": 6, "maxLength": 12}, "display_name": {"type": "string", "minLength": 1, "maxLength": 50}, "role": {"type": "string", "enum": ["student", "mentor"], "default": "student"}}, ["username", "password", "display_name"]), obj({"user_id": U})),
    "POST /auth/login": (obj({"username": S, "password": S, "installation_id": U, "device_label": S}, ["username", "password", "installation_id", "device_label"]), obj({"access_token": S, "token_type": S, "expires_at": DT, "session_id": U, "user": obj({"id": U, "display_name": S, "account_role": S, "allowed_roles": arr(S)})})),
    "POST /auth/logout": (None, obj({"ok": {"type": "boolean"}}, ["ok"])),
    "GET /auth/sessions": (None, arr(obj({"id": U, "device_label": S, "last_seen_at": DT, "expires_at": DT, "current": {"type": "boolean"}}, ["id", "device_label", "last_seen_at", "expires_at", "current"]))),
    "DELETE /auth/sessions/{id}": (None, obj({"ok": {"type": "boolean"}}, ["ok"])),
    "GET /me": (None, obj({"user": {"type": "object"}, "allowed_roles": arr(S), "collaboration_enabled": {"type": "boolean"}, "onboarding_status": {"type": "string", "enum": ["choose_mentor", "pending", "joined"]}, "memberships": arr(obj({"lab_id": U, "role": S})), "mentorships": arr(obj({"lab_id": U, "mentor_id": U, "student_id": U}))})),
    "GET /students": (None, obj({"students": arr(obj({"id": U, "display_name": S, "lab_id": U}, ["id", "display_name", "lab_id"]))}, ["students"])),
    "GET /dashboard": (None, obj({"role": S, "collaboration_enabled": {"type": "boolean"}, "onboarding_status": S, "counters": obj({"students_total": I, "tasks_total": I, "tasks_completed": I, "tasks_overdue": I, "reports_submitted": I, "pending_proposals": I}), "tasks": arr(ref("Task")), "risks": arr(obj({"type": S, "task_id": U, "student_id": U, "due_at": DT, "reason": S})), "pending_proposals": arr(obj({"id": U, "run_id": U, "action_type": S, "target_student_id": U, "status": S}))}, ["role", "collaboration_enabled", "onboarding_status", "counters", "tasks", "risks", "pending_proposals"])),
    "GET /notifications": (None, obj({"items": arr(obj({"id": U, "type": S, "target": {"type": "object"}, "read_at": DT, "closed_at": DT, "created_at": DT}, ["id", "type", "target", "created_at"]))}, ["items"])),
    "POST /notifications/{id}/read": (None, obj({"notification": obj({"id": U, "type": S, "target": {"type": "object"}, "read_at": DT, "closed_at": DT, "created_at": DT}, ["id", "type", "target", "read_at"])}, ["notification"])),
    "POST /stages": (obj({"student_id": U, "lab_id": U, "title": S, "goal": S, "due_at": DT, "rule_set_id": U}, ["student_id", "title", "goal"]), ref("Stage")),
    "GET /stages": (None, obj({"stages": arr(ref("Stage"))}, ["stages"])),
    "GET /stages/{id}": (None, obj({"stage": ref("Stage"), "requirements": arr({}), "tasks": arr(ref("Task")), "submission": {"type": "object"}}, ["stage", "requirements", "tasks"])),
    "PATCH /stages/{id}": (obj({"expected_version": I, "title": S, "goal": S, "due_at": DT}, ["expected_version"]), ref("Stage")),
    "GET /tasks": (None, obj({"tasks": arr(ref("Task"))}, ["tasks"])),
    "POST /tasks": (obj({"student_id": U, "lab_id": U, "stage_id": U, "title": S, "description": S, "type": S, "due_at": DT, "priority": I, "acceptance_criteria": arr(S), "dependency_ids": arr(U)}, ["student_id", "title"]), ref("Task")),
    "GET /tasks/{id}": (None, obj({**schemas["Task"]["properties"], "evidence_refs": arr(ref("EvidenceRef"))}, schemas["Task"]["required"])),
    "PATCH /tasks/{id}": (obj({"expected_version": I, "title": S, "description": S, "due_at": DT, "priority": I, "acceptance_criteria": arr(S), "dependency_ids": arr(U)}, ["expected_version"]), ref("Task")),
    "GET /tasks/{id}/events": (None, obj({"events": arr(obj({"id": U, "task_id": U, "actor_id": U, "from_status": S, "to_status": S, "evidence_refs": arr(ref("EvidenceRef")), "comment": S, "happened_at": DT}))}, ["events"])),
    "POST /tasks/{id}/transition": (obj({"expected_version": I, "to_status": S, "evidence_refs": arr(ref("EvidenceRef")), "comment": S}, ["expected_version", "to_status"]), ref("Task")),
    "GET /weekly-reports": (None, obj({"reports": arr(ref("WeeklyReport"))}, ["reports"])),
    "POST /weekly-reports": (obj({"week_start": {"type": "string", "format": "date"}, "done_items": arr(ref("ReportItem")), "issues": arr(ref("ReportItem")), "next_plan": arr(ref("ReportItem")), "help_needed": arr(ref("ReportItem"))}, ["week_start"]), ref("WeeklyReport")),
    "GET /weekly-reports/{id}": (None, obj({**schemas["WeeklyReport"]["properties"], "revision": I, "submitted_at": DT, "reviews": arr({"type": "object"})}, schemas["WeeklyReport"]["required"])),
    "PATCH /weekly-reports/{id}": (obj({"expected_version": I, "done_items": arr(ref("ReportItem")), "issues": arr(ref("ReportItem")), "next_plan": arr(ref("ReportItem")), "help_needed": arr(ref("ReportItem"))}, ["expected_version", "done_items", "issues", "next_plan", "help_needed"]), ref("WeeklyReport")),
    "POST /weekly-reports/{id}/submit": (obj({"expected_version": I}, ["expected_version"]), ref("WeeklyReport")),
    "POST /weekly-reports/{id}/reviews": (obj({"expected_version": I, "report_revision": I, "decision": {"type": "string", "enum": ["reviewed", "changes_requested"]}, "body": S}, ["expected_version", "report_revision", "decision", "body"]), obj({"review": {"type": "object"}, "report": ref("WeeklyReport")})),
    "POST /agent-runs": (obj({"kind": {"type": "string", "enum": ["stage_plan", "paper_guide", "weekly_report", "research_qa", "risk_brief"]}, "subject": obj({"student_id": U, "stage_id": U, "task_id": U, "paper_id": U}, ["student_id"]), "input": {"type": "object"}, "client_context": {"type": "object"}}, ["kind", "subject", "input"]), obj({"run_id": U, "status": S})),
    "GET /agent-runs/{id}": (None, ref("Run")),
    "GET /agent-runs/{id}/events": (None, obj({"events": arr(obj({"seq": I, "step": S, "status": S, "message": S, "created_at": DT})), "next_seq": I}, ["events", "next_seq"])),
    "POST /agent-runs/{id}/retry": (None, obj({"run_id": U, "retry_of": U, "status": S}, ["run_id", "retry_of", "status"])),
    "GET /proposals": (None, obj({"proposals": arr(ref("Proposal"))}, ["proposals"])),
    "POST /proposals/{id}/approve": (obj({"expected_version": I}, ["expected_version"]), obj({"proposal": ref("Proposal"), "execution_receipt": {"type": "object"}})),
    "POST /auth/password": (obj({"current_password": S, "new_password": {"type": "string", "minLength": 6, "maxLength": 12}}, ["current_password", "new_password"]), obj({"ok": {"type": "boolean"}})),
    "GET /mentors": (None, obj({"mentors": arr(obj({"mentor_id": U, "display_name": S, "lab_id": U, "lab_name": S})), "next_cursor": {"type": "string", "nullable": True}}, ["mentors", "next_cursor"])),
    "POST /mentor-applications": (obj({"mentor_id": U, "lab_id": U}, ["mentor_id", "lab_id"]), obj({"application": ref("MentorApplication")}, ["application"])),
    "GET /mentor-applications/me": (None, obj({"application": {"anyOf": [ref("MentorApplication"), {"type": "null"}]}}, ["application"])),
    "GET /mentor-applications/pending": (None, obj({"applications": arr(ref("MentorApplication"))}, ["applications"])),
    "POST /mentor-applications/{id}/decision": (obj({"decision": {"type": "string", "enum": ["approve", "reject"]}, "reason": {"type": "string", "maxLength": 500, "nullable": True}}, ["decision"]), obj({"application": ref("MentorApplication")}, ["application"])),
    "GET /client-config": (None, obj({"api_contract": S, "min_supported_build": I, "latest_build": I, "update_url": S})),
    "POST /stages/{id}/submit": (obj({"expected_version": I, "evidence_refs": arr(ref("EvidenceRef"))}, ["expected_version"]), ref("Stage")),
    "POST /stages/{id}/review": (obj({"expected_version": I, "decision": {"type": "string", "enum": ["accept", "return"]}, "comment": S}, ["expected_version", "decision"]), ref("Stage")),
    "POST /papers": (obj({"file_id": U, "title": S, "visibility": {"type": "string", "enum": ["private", "lab"]}}, ["file_id", "title", "visibility"]), obj({"paper_id": U, "ingest_status": S})),
    "POST /files": (None, obj({"file_id": U, "upload_status": S, "scan_status": {"type": "string", "description": "兼容字段：skipped 表示未扫描，不作为解析或下载条件", "example": "skipped"}}, ["file_id", "upload_status", "scan_status"])),
    "GET /files/{id}": (None, obj({"id": U, "lab_id": U, "owner_id": U, "client_upload_id": U, "purpose": S, "sha256": S, "size": I, "mime": S, "upload_status": S, "scan_status": {"type": "string", "description": "兼容字段：skipped 表示未扫描，不作为解析或下载条件", "example": "skipped"}, "created_at": DT})),
    "GET /papers": (None, obj({"papers": arr(obj({"id": U, "title": S, "visibility": S, "ingest_status": S, "source_id": U, "version": I}))}, ["papers"])),
    "GET /papers/{id}": (None, obj({"id": U, "title": S, "authors": arr(S), "publication_year": I, "doi": S, "file_id": U, "visibility": S, "ingest_status": S, "ingest_error_code": S, "source_id": U, "version": I})),
    "GET /sources/{id}": (None, obj({"id": U, "kind": S, "title": S, "revision": I, "excerpt": S, "locator": {"type": "object"}, "locator_scheme": S, "file_id": U, "content_hash": S})),
    "POST /papers/{id}/reingest": (obj({"expected_version": I}, ["expected_version"]), obj({"ingest_job_id": U})),
    "DELETE /papers/{id}": (obj({"expected_version": I}, ["expected_version"]), obj({"revoked_at": DT})),
    "POST /experiments": (obj({"task_id": U, "visibility": {"type": "string", "enum": ["private", "lab", "mentors"]}, "purpose": S, "parameters": {"type": "object"}, "steps": arr(S), "results": S, "reflection": S, "file_ids": arr(U)}, ["purpose"]), obj({"id": U, "status": S, "current_revision": I, "version": I})),
    "GET /experiments/{id}": (None, obj({"id": U, "lab_id": U, "owner_id": U, "task_id": U, "status": S, "visibility": S, "current_revision": I, "version": I, "revision": I, "purpose": S, "parameters": {"type": "object"}, "steps": arr(S), "results": S, "reflection": S, "file_ids": arr(U), "confirmed_at": DT})),
    "PATCH /experiments/{id}": (obj({"expected_version": I, "purpose": S, "parameters": {"type": "object"}, "steps": arr(S), "results": S, "file_ids": arr(U)}, ["expected_version"]), obj({"id": U, "status": S, "current_revision": I, "version": I})),
    "POST /experiments/{id}/confirm": (obj({"expected_version": I}, ["expected_version"]), obj({"id": U, "status": S, "source_id": U})),
    "POST /notes": (obj({"paper_id": U, "task_id": U, "claims": arr(S), "questions": arr(S), "source_refs": arr(ref("EvidenceRef"))}, ["paper_id"]), obj({"id": U, "status": S, "current_revision": I, "version": I})),
    "GET /notes/{id}": (None, obj({"id": U, "lab_id": U, "owner_id": U, "paper_id": U, "task_id": U, "status": S, "current_revision": I, "version": I, "revision": I, "claims": arr(S), "questions": arr(S), "source_refs": arr(ref("EvidenceRef")), "confirmed_at": DT})),
    "PATCH /notes/{id}": (obj({"expected_version": I, "claims": arr(S), "questions": arr(S), "source_refs": arr(ref("EvidenceRef"))}, ["expected_version"]), obj({"id": U, "status": S, "version": I})),
    "POST /notes/{id}/confirm": (obj({"expected_version": I}, ["expected_version"]), obj({"id": U, "status": S, "source_id": U})),
    "POST /agent-runs/{id}/cancel": (obj({"expected_version": I}, ["expected_version"]), ref("Run")),
    "GET /proposals/{id}": (None, obj({"proposal": ref("Proposal"), "can_approve": {"type": "boolean"}})),
    "POST /proposals/{id}/reject": (obj({"expected_version": I, "reason": S}, ["expected_version", "reason"]), ref("Proposal")),
    "GET /review-drafts/{id}": (None, obj({"id": U, "lab_id": U, "report_id": U, "report_revision": I, "mentor_id": U, "body": S, "version": I, "created_at": DT})),
    "PATCH /review-drafts/{id}": (obj({"expected_version": I, "body": S}, ["expected_version", "body"]), obj({"id": U, "lab_id": U, "report_id": U, "report_revision": I, "mentor_id": U, "body": S, "version": I, "created_at": DT})),
}

for page_key in ['GET /notifications', 'GET /papers', 'GET /stages', 'GET /students', 'GET /tasks', 'GET /tasks/{id}/events', 'GET /weekly-reports']:
    shapes[page_key][1]["properties"]["next_cursor"] = {"type": "string", "nullable": True}
    shapes[page_key][1].setdefault("required", []).append("next_cursor")

error_responses = {str(code): {"description": label, "content": {"application/json": {"schema": ref("Error")}}} for code, label in [(400, "业务状态无效"), (401, "会话无效"), (403, "无权访问"), (404, "对象不可见"), (405, "方法不允许"), (409, "版本或幂等冲突"), (413, "文件过大"), (415, "文件类型不支持"), (422, "参数或来源未就绪"), (426, "客户端需要升级"), (429, "配额超限"), (500, "服务器内部错误"), (503, "服务不可用")]}

section = "身份与总览"
for line in contract.splitlines():
    heading = re.match(r"### 4\.([1-5]) (.+)", line)
    if heading:
        section = heading.group(2)
    columns = [x.strip() for x in line.strip().split("|")]
    if len(columns) < 6:
        continue
    found = re.match(r"(GET|POST|PATCH|DELETE) (/[\w/{}/-]+)$", columns[1])
    if not found:
        continue
    method, path = found.groups()
    key = method + " " + path
    request_schema, response_schema = shapes.get(key, (None, None))
    if response_schema is None:
        response_schema = {"type": "object", "description": columns[3]}
    success = 202 if key in ("POST /agent-runs", "POST /agent-runs/{id}/retry", "POST /papers", "POST /papers/{id}/reingest") else 201 if key in ("POST /auth/register", "POST /mentor-applications", "POST /stages", "POST /tasks", "POST /weekly-reports", "POST /experiments", "POST /notes", "POST /files") else 200
    operation = {"tags": [section], "summary": names[key], "description": f"请求重点：{columns[2]}。响应重点：{columns[3]}。业务与权限：{columns[4]}。", "operationId": method.lower() + path.replace("/", "_").replace("{", "").replace("}", ""), "x-implementation-status": "implemented" if key in implemented else "contract-only", "parameters": [], "responses": {str(success): {"description": "成功；统一 Result<T>", "content": {"application/json": {"schema": obj({"code": {"type": "integer", "enum": [0]}, "data": response_schema, "message": {"type": "string", "enum": ["success"]}}, ["code", "data", "message"])}}}, **error_responses}}
    for name in re.findall(r"{(\w+)}", path):
        operation["parameters"].append({"name": name, "in": "path", "required": True, "schema": U})
    if key in {"POST /agent-runs", "POST /agent-runs/{id}/retry", "POST /proposals/{id}/approve", "POST /weekly-reports/{id}/submit", "POST /stages/{id}/submit", "POST /tasks/{id}/transition", "POST /files"}:
        operation["parameters"].append({"name": "Idempotency-Key", "in": "header", "required": True, "schema": S, "description": "同请求重试使用相同键和正文"})
    if request_schema:
        operation["requestBody"] = {"required": True, "content": {"application/json": {"schema": request_schema}}}
    if key == "POST /files":
        operation["requestBody"] = {"required": True, "content": {"multipart/form-data": {"schema": obj({"file": {"type": "string", "format": "binary"}, "purpose": {"type": "string", "enum": ["paper", "experiment", "report"]}, "lab_id": U, "client_upload_id": U}, ["file", "purpose", "lab_id", "client_upload_id"])}}}
    if key == "GET /files/{id}/download":
        operation["responses"]["200"] = {"description": "鉴权后的私有文件流，Cache-Control: no-store", "content": {"application/octet-stream": {"schema": {"type": "string", "format": "binary"}}}}
    query_fields = {
        "GET /mentors": [("keyword", {"type": "string", "maxLength": 100, "default": ""}), ("cursor", U), ("limit", {"type": "integer", "minimum": 1, "maximum": 100, "default": 20})],
        "GET /tasks": [("student_id", U), ("stage_id", U), ("status", S), ("due_before", DT), ("cursor", S), ("limit", I)],
        "GET /stages": [("student_id", U), ("cursor", S), ("limit", I)], "GET /tasks/{id}/events": [("cursor", S), ("limit", I)], "GET /weekly-reports": [("student_id", U), ("week_start", {"type": "string", "format": "date"}), ("status", S), ("cursor", S), ("limit", I)],
        "GET /agent-runs/{id}/events": [("after_seq", I), ("limit", I)], "GET /proposals": [("run_id", U), ("status", S), ("student_id", U)],
        "GET /papers": [("keyword", S), ("task_id", U), ("cursor", S), ("limit", I)], "GET /notifications": [("cursor", S), ("unread_only", {"type": "boolean"})],
        "GET /client-config": [("platform", S), ("build", I)], "GET /dashboard": [("role", S), ("student_id", U)],
        "GET /experiments/{id}": [("revision", I)], "GET /notes/{id}": [("revision", I)], "GET /weekly-reports/{id}": [("revision", I)],
        "GET /sources/{id}": [("revision", I), ("locator", S)],
    }
    operation["parameters"].extend({"name": name, "in": "query", "required": False, "schema": schema} for name, schema in query_fields.get(key, []))
    if key not in {"POST /auth/register", "POST /auth/login", "GET /client-config"}:
        operation["security"] = [{"BearerAuth": []}]
    paths.setdefault("/api/v1" + path, {})[method.lower()] = operation

# Agent Worker internal contract is documented for the team's private network.
internal_shapes = {
    "POST /internal/v1/runs/{id}/claim": (obj({"worker_id": S}, ["worker_id"]), obj({"run_id": U, "status": S, "attempt": I, "lease_token": S, "lease_expires_at": DT, "worker_id": S}, ["run_id", "status", "attempt"])),
    "POST /internal/v1/runs/{id}/heartbeat": (obj({"attempt": I}, ["attempt"]), obj({"run_id": U, "attempt": I, "lease_expires_at": DT}, ["run_id", "attempt", "lease_expires_at"])),
    "GET /internal/v1/runs/{id}/context": (None, obj({"schema_version": I, "snapshot_id": U, "run_id": U, "requested_by": U, "student_id": U, "lab_id": U, "kind": S, "subject": {"type": "object"}, "input": {"type": "object"}, "allowed_actions": arr(S), "stage": {"type": "object"}, "paper": {"type": "object"}, "stage_rule_revision": I, "stage_rules": {"type": "object"}, "tasks": arr({"type": "object"}), "confirmed_experiments": arr({"type": "object"}), "confirmed_notes": arr({"type": "object"}), "source_versions": arr({"type": "object"}), "business_versions": arr({"type": "object"}), "limits": {"type": "object"}}, ["schema_version", "snapshot_id", "run_id", "student_id"])),
    "POST /internal/v1/runs/{id}/search": (obj({"query": S, "stage_id": U, "source_kinds": arr(S), "top_k": {"type": "integer", "minimum": 1, "maximum": 10}}, ["query"]), obj({"chunks": arr(obj({"source_id": U, "source_revision": I, "chunk_id": S, "text": S, "locator": {"type": "object"}, "score": I})), "retrieval_mode": S}, ["chunks", "retrieval_mode"])),
    "GET /internal/v1/runs/{id}/sources/{source_id}": (None, obj({"source_id": U, "source_revision": I, "title": S, "kind": S, "excerpt": S, "locator": {"type": "object"}, "file_id": U, "content_hash": S}, ["source_id", "source_revision", "excerpt"])),
    "POST /internal/v1/runs/{id}/events": (obj({"attempt": I, "event_key": S, "step": S, "status": S, "message": S}, ["attempt", "event_key", "step", "status"]), obj({"seq": I, "run_id": U}, ["seq", "run_id"])),
    "POST /internal/v1/runs/{id}/finalize": (obj({"attempt": I, "result": ref("AgentResult"), "proposal_drafts": arr(obj({"action_type": S, "target_student_id": U, "target": {"type": "object"}, "payload": {"type": "object"}, "reason": S, "source_refs": arr(ref("EvidenceRef")), "base_versions": arr({"type": "object"}), "expires_at": DT}, ["action_type", "target_student_id", "payload", "reason", "base_versions", "expires_at"]))}, ["attempt", "result"]), obj({"run_id": U, "status": S, "proposal_ids": arr(U), "version": I}, ["run_id", "status", "proposal_ids", "version"])),
    "POST /internal/v1/runs/{id}/fail": (obj({"attempt": I, "code": S, "message": S, "retryable": {"type": "boolean"}}, ["attempt", "code", "message"]), obj({"run_id": U, "status": S, "error": {"type": "object"}, "version": I}, ["run_id", "status", "error", "version"])),
}
for line in contract.splitlines():
    columns = [x.strip() for x in line.strip().split("|")]
    if len(columns) < 5:
        continue
    found = re.match(r"(GET|POST) (/internal/v1/[\w/{}/-]+)$", columns[1])
    if not found:
        continue
    method, path = found.groups()
    request_schema, response_schema = internal_shapes[method + " " + path]
    if path.endswith("/context"):
        for collection in ("confirmed_experiments", "confirmed_notes"):
            response_schema["properties"][collection]["items"] = obj({
                "id": U, "revision": I, "version": I, "confirmed_at": {**DT, "nullable": True},
                "source_id": U, "source_revision": I,
                **({"purpose": S, "parameters": {"type": "object"}, "steps": arr(S), "results": S}
                   if collection == "confirmed_experiments" else {"paper_id": U, "claims": arr(S), "questions": arr(S)})
            }, ["id", "revision", "version", "confirmed_at", "source_id", "source_revision"])
    operation = {"tags": ["Agent 内部接口"], "summary": names[method + " " + path], "description": columns[3] + "。仅私有网络可访问；需服务身份和有效 run 租约。", "operationId": method.lower() + path.replace("/", "_").replace("{", "").replace("}", ""), "x-implementation-status": "implemented", "security": [{"ServiceAuth": []}], "parameters": [{"name": name, "in": "path", "required": True, "schema": U} for name in re.findall(r"{(\w+)}", path)], "responses": {"200": {"description": "成功", "content": {"application/json": {"schema": obj({"code": {"type": "integer", "enum": [0]}, "data": response_schema, "message": {"type": "string", "enum": ["success"]}}, ["code", "data", "message"])}}}, **error_responses}}
    if request_schema:
        operation["requestBody"] = {"required": True, "content": {"application/json": {"schema": request_schema}}}
    if path.endswith("/claim") is False:
        operation["parameters"].append({"name": "X-Run-Lease", "in": "header", "required": True, "schema": S})
    if method == "GET" or path.endswith("/search"):
        operation["parameters"].append({"name": "X-Run-Attempt", "in": "header", "required": True, "schema": I})
    if path.endswith("/sources/{source_id}"):
        operation["parameters"].extend([{"name": "revision", "in": "query", "required": False, "schema": I}, {"name": "locator", "in": "query", "required": False, "schema": S}])
    paths.setdefault(path, {})[method.lower()] = operation

for item in paths.values():
    for operation in item.values():
        for response in operation["responses"].values():
            response["headers"] = {"X-Request-Id": {"description": "本次请求追踪 UUID", "schema": U}}

def openapi30(value):
    if isinstance(value, list):
        return [openapi30(item) for item in value]
    if not isinstance(value, dict):
        return value
    value = {key: openapi30(item) for key, item in value.items()}
    variants = value.get("anyOf", [])
    non_null = [item for item in variants if item.get("type") != "null"]
    if variants and len(non_null) == len(variants) - 1 and len(non_null) == 1:
        result = non_null[0]
        result = {"allOf": [result]} if "$ref" in result else dict(result)
        return {**result, "nullable": True}
    return value


# New concrete responses are exported from the runtime models, not copied by hand.
from app.main import app
live = app.openapi()
schemas.update(openapi30(live["components"]["schemas"]))
for path, methods in {"/api/v1/agent-runs": ["get"], "/api/v1/agent-runs/{id}": ["get"],
                      "/api/v1/experiments": ["get", "post"], "/api/v1/experiments/{id}": ["get", "patch"],
                      "/api/v1/experiments/{id}/confirm": ["post"]}.items():
    for method in methods:
        operation = openapi30(live["paths"][path][method])
        operation.update({"security": [{"BearerAuth": []}], "x-implementation-status": "implemented"})
        if path.endswith("agent-runs") and method == "get":
            operation["summary"] = "运行历史列表"
        if path.endswith("experiments") and method == "get":
            operation["summary"] = "实验列表"
        paths.setdefault(path, {})[method] = operation

paths["/internal/v1/runs/{id}/context"]["get"]["responses"]["200"]["content"]["application/json"]["schema"]["properties"]["data"]["properties"]["stage_rule_source"] = {
    "type": "object", "nullable": True, "properties": {"source_id": U, "source_revision": I, "locator": {"type": "object"}}}
spec = {"openapi": "3.0.3", "info": {"title": "研迹 Android 业务与 Agent 接口契约", "version": "3.3.0", "description": "新增运行历史与实验列表、具体响应模型；统一 Result<T>，文件下载成功响应除外。"}, "servers": [{"url": "http://127.0.0.1:8000", "description": "本地开发；Apifox 环境可替换"}], "paths": paths, "components": {"schemas": schemas, "securitySchemes": {"BearerAuth": {"type": "http", "scheme": "bearer"}, "ServiceAuth": {"type": "apiKey", "in": "header", "name": "X-Service-Key"}}}}
target = ROOT / "contracts" / "apifox-openapi.json"
target.parent.mkdir(exist_ok=True)
target.write_text(json.dumps(spec, ensure_ascii=False, indent=2), encoding="utf-8")
print(f"{target}: {sum(len(x) for x in paths.values())} operations")
