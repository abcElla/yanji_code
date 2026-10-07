"""Generate the reviewed Chinese API manual from runtime inputs and curated behavior."""
import json
import re
from collections import OrderedDict
from pathlib import Path

from app.main import app

ROOT = Path(__file__).resolve().parents[1]
LIVE = app.openapi()
SPEC = json.loads((ROOT / "contracts/apifox-openapi.json").read_text(encoding="utf-8"))
SCHEMAS = dict(SPEC["components"]["schemas"])
REQUEST_SCHEMAS = LIVE["components"]["schemas"]
S = {"type": "string"}
U = {"type": "string", "format": "uuid"}
I = {"type": "integer"}
B = {"type": "boolean"}
DT = {"type": "string", "format": "date-time"}
def obj(fields): return {"type": "object", "properties": fields}
def arr(item): return {"type": "array", "items": item}
def ref(name): return {"$ref": "#/components/schemas/" + name}
def nullable(schema): return {"anyOf": [schema, {"type": "null"}]}

SCHEMAS["Stage"] = obj({"id": U, "lab_id": U, "student_id": U, "title": S, "goal": S, "due_at": nullable(DT), "status": {"type":"string","enum":["active","submitted","accepted"]}, "rule_set_id": nullable(U), "version": I})
SCHEMAS["Task"]["properties"]["stage_id"] = nullable(U)
SCHEMAS["Task"]["properties"]["due_at"] = nullable(DT)
SCHEMAS["Task"]["properties"]["blocking_reason"] = nullable(S)
SCHEMAS["TaskEvent"] = obj({"id": U, "task_id": U, "actor_id": U, "from_status": S, "to_status": S, "evidence_refs": arr(ref("EvidenceRef")), "comment": S, "happened_at": DT})
SCHEMAS["Experiment"] = obj({"id": U, "lab_id": U, "owner_id": U, "task_id": nullable(U), "status": {"type":"string","enum":["draft","confirmed"]}, "visibility": {"type":"string","enum":["private","lab","mentors"]}, "current_revision": I, "version": I, "created_at": DT, "revision": I, "purpose": S, "parameters": obj({}), "steps": arr(S), "results": S, "reflection": S, "file_ids": arr(U), "confirmed_at": nullable(DT)})
SCHEMAS["Note"] = obj({"id": U, "lab_id": U, "owner_id": U, "paper_id": U, "task_id": nullable(U), "status": {"type":"string","enum":["draft","confirmed"]}, "current_revision": I, "version": I, "created_at": DT, "revision": I, "claims": arr(S), "questions": arr(S), "source_refs": arr(ref("EvidenceRef")), "confirmed_at": nullable(DT)})
SCHEMAS["WeeklyReport"]["properties"].update({"created_at": DT, "revision": I, "submitted_at": nullable(DT)})
SCHEMAS["Review"] = obj({"id": U, "report_revision": I, "mentor_id": U, "decision": {"type":"string","enum":["reviewed","changes_requested"]}, "body": S, "created_at": DT})
SCHEMAS["ReportDetail"] = obj({**SCHEMAS["WeeklyReport"]["properties"], "reviews": arr(ref("Review"))})
SCHEMAS["ReviewDraft"] = obj({"id": U, "lab_id": U, "report_id": U, "report_revision": I, "mentor_id": U, "body": S, "version": I, "created_at": DT})
SCHEMAS["File"] = obj({"id": U, "lab_id": U, "owner_id": U, "client_upload_id": U, "purpose": S, "sha256": S, "size": I, "mime": S, "upload_status": S, "scan_status": S, "created_at": DT})
SCHEMAS["Paper"] = obj({"id": U, "lab_id": U, "owner_id": U, "title": S, "authors": nullable(arr(S)), "publication_year": nullable(I), "doi": nullable(S), "file_id": U, "visibility": S, "ingest_status": S, "ingest_error_code": nullable(S), "source_id": nullable(U), "version": I, "created_at": DT})
SCHEMAS["Notification"] = obj({"id": U, "type": S, "target": obj({}), "read_at": nullable(DT), "closed_at": nullable(DT), "created_at": DT})
SCHEMAS["Run"]["properties"].update({"step": nullable(S), "started_at": nullable(DT), "finished_at": nullable(DT), "result": nullable(ref("AgentResult")), "error": nullable(obj({}))})
SCHEMAS["Proposal"]["properties"].update({"target": nullable(obj({})), "execution_receipt": nullable(obj({}))})
SCHEMAS["BaseVersion"] = obj({"type": S, "id": nullable(U), "version": I})
SCHEMAS["EvidenceRef"]["properties"]["chunk_id"] = nullable(S)
SCHEMAS["EvidenceLocator"]["properties"].update({"page": nullable(I), "paragraph": nullable(I), "field": nullable(S)})

# Endpoint behavior is deliberately curated from services, rather than copied from desired examples.
# Values: authorization, data schema, implementation notes.
META = {
"POST /auth/register": ("公开；学生或导师自助注册", obj({"user_id": U}), "账号转小写后唯一；4～32 位 ASCII 字母、数字及下划线，密码 6～12 字符，display_name 1～50 字符。role 可为 student 或 mentor，省略默认 student。导师注册时同事务自动创建实验室及导师成员关系；学生注册后选择导师并申请。不能指定 lab_id、mentor_id 或邀请码。"),
"POST /auth/login": ("公开", obj({"access_token": S, "token_type": S, "expires_at": DT, "session_id": U, "user": obj({"id": U, "display_name": S, "account_role": S, "allowed_roles": arr(S)})}), "错误账号和密码统一 401 INVALID_CREDENTIALS；账号/IP 维度 15 分钟内 5 次失败后限速。token 为不透明随机值，默认固定 7 天；仅保存哈希。当前限速为单进程内存。"),
"POST /auth/logout": ("当前登录用户", obj({"ok": B}), "只撤销当前会话；当前接口先校验有效会话，因此已过期或重复退出会返回 401。未实现 Idempotency-Key 重放。"),
"GET /auth/sessions": ("本人", arr(obj({"id": U,"device_label":S,"last_seen_at":DT,"expires_at":DT,"current":B})), "仅返回本人未撤销且未过期会话，不返回 token。注意 data 直接为数组。"),
"DELETE /auth/sessions/{id}": ("本人", obj({"ok": B}), "撤销指定本人会话；其他用户会话返回 404。对已经撤销的本人会话可再次调用。"),
"POST /auth/password": ("本人", obj({"ok": B}), "必须校验 current_password；新密码 6～12 字符。成功后撤销全部会话，客户端重新登录。"),
"GET /me": ("当前登录用户", obj({"user":obj({"id":U,"display_name":S,"account_role":S,"allowed_roles":arr(S)}),"allowed_roles":arr(S),"onboarding_status":S,"collaboration_enabled":B,"memberships":arr(obj({"lab_id":U,"role":S})),"mentorships":arr(obj({"lab_id":U,"mentor_id":U,"student_id":U}))}), "account_role 为注册身份；allowed_roles 包含账号身份及有效实验室身份，用于首页及已有双身份视图切换。未入组学生 allowed_roles=[student]，collaboration_enabled=false；choose_mentor 显示选择导师，pending 显示等待确认，joined 为已加入。导师注册后即可进入导师首页。科研权限仍由后端成员及师生关系校验。"),
"GET /mentors": ("当前登录用户", obj({"mentors":arr(obj({"mentor_id":U,"display_name":S,"lab_id":U,"lab_name":S})),"next_cursor":nullable(S)}), "keyword 按导师姓名或账号 UUID 做不区分大小写的部分匹配，去除首尾空白，最长100字符；省略或空白时列出全部。% 和 _ 作为普通字符。仅列出账号类型为mentor且账号、实验室、导师成员关系均有效的记录。limit 默认20，范围1～100；next_cursor 为 null 表示末页，翻页保留同一keyword并传回游标。一位导师有多个实验室时可返回多行；前端选择该行的mentor_id和lab_id提交申请，不能通过姓名指定导师。"),
"POST /mentor-applications": ("未绑定导师的学生", obj({"application":ref("MentorApplication")}), "选择导师和实验室；已有待审批申请或有效导师绑定返回409。"),
"GET /mentor-applications/me": ("当前登录用户", obj({"application":nullable(ref("MentorApplication"))}), "返回最近一次申请；拒绝后包含 rejection_reason，可重新申请。"),
"GET /mentor-applications/pending": ("有效导师", obj({"applications":arr(ref("MentorApplication"))}), "仅返回当前导师在有效实验室的待审批申请。"),
"POST /mentor-applications/{id}/decision": ("被申请导师", obj({"application":ref("MentorApplication")}), "approve 在同事务中建立学生成员关系和师生关系；reject 必须填写原因。已处理申请返回409。"),
"GET /client-config": ("公开", obj({"api_contract":S,"min_supported_build":I,"latest_build":I,"update_url":nullable(S)}), "platform 只允许 android；build 默认 1，最小 0。当前配置缺省为 3.2/1/1，update_url 未配置返回 null；尚无 426 写入拦截。"),
"GET /dashboard": ("学生本人；导师查看有效绑定学生", obj({"role":S,"onboarding_status":S,"collaboration_enabled":B,"counters":obj({"students_total":I,"tasks_total":I,"tasks_completed":I,"tasks_overdue":I,"reports_submitted":I,"pending_proposals":I}),"tasks":arr(ref("Task")),"risks":arr(obj({"type":S,"task_id":U,"student_id":U,"due_at":DT,"reason":S})),"pending_proposals":arr(obj({"id":U,"run_id":U,"action_type":S,"target_student_id":U,"status":S}))}), "role 为 student/mentor；不传时优先有效学生成员身份，否则按注册账号身份。未入组学生返回空首页数据，collaboration_enabled=false；导师无学生时返回空学生范围。导师不传 student_id 时汇总全部绑定范围；学生不能查询别人。规则风险当前仅任务逾期，无 AI 风险解释、today_todo 或 pending_reviews 等新说明字段。"),
"GET /students": ("有效导师", obj({"students":arr(obj({"id":U,"display_name":S,"lab_id":U}))}), "仅返回当前有效绑定学生，不接受 mentor_id 指定操作者。字段暂无 stage/progress/risk_summary/pending_report_count；当前分页 cursor 与排序键不一致，见第 11 节。"),
"GET /notifications": ("本人", obj({"items":arr(ref("Notification"))}), "游标分页；unread_only 默认 false。只返回本人未关闭消息；暂无 title/body，审阅自动产生消息尚未实现。"),
"POST /notifications/{id}/read": ("消息接收者本人", obj({"notification":ref("Notification")}), "第一次写 read_at；重复调用保留原 read_at。无权消息返回 404；未接公共幂等缓存。"),
"POST /stages": ("绑定导师", ref("Stage"), "目标必须为有效学生；lab_id 可选，未传由有效绑定关系选择。rule_set_id 必须同实验室且已生效，初始 active/version=1。"),
"GET /stages": ("学生本人或绑定导师", obj({"stages":arr(ref("Stage"))}), "支持 student_id、cursor、limit；省略 student_id 返回当前可访问范围。按 created_at/id 倒序稳定分页。"),
"GET /stages/{id}": ("学生本人或绑定导师", obj({"stage":ref("Stage"),"requirements":arr({}),"tasks":arr(ref("Task")),"submission":nullable(obj({"id":U,"evidence_refs":arr(ref("EvidenceRef")),"submitted_at":DT,"review_decision":nullable(S),"review_comment":nullable(S)}))}), "返回规则 requirements、阶段任务和最近提交记录，无提交时 submission=null。"),
"PATCH /stages/{id}": ("绑定导师", ref("Stage"), "expected_version 必填，至少传一个变更字段；accepted 阶段不可编辑。只修改允许字段，不修改 student_id、lab_id 或规则绑定。"),
"POST /stages/{id}/submit": ("阶段所属学生本人", ref("Stage"), "仅 active 可提交，校验来源，保存独立提交记录；status=submitted，version+1。必须有 Idempotency-Key。"),
"POST /stages/{id}/review": ("绑定导师", ref("Stage"), "仅 submitted 可审阅。decision=accept 变为 accepted，return 变为 active；保存导师和审阅记录，version+1。当前未接幂等缓存。"),
"GET /tasks": ("学生本人或绑定导师", obj({"tasks":arr(ref("Task"))}), "支持 student_id/stage_id/status/due_before/cursor/limit。当前导师可省略 student_id 查看授权集合；按 created_at/id 倒序。返回 data.tasks，非 data.items。"),
"POST /tasks": ("绑定导师或本人个人任务", ref("Task"), "stage_id 非空只能由绑定导师创建；阶段须 active。无阶段允许学生本人创建。依赖同实验室同学生且不得成环；初始 todo/version=1，保存创建事件。没有创建幂等缓存。"),
"GET /tasks/{id}": ("学生本人或绑定导师", obj({**SCHEMAS["Task"]["properties"],"evidence_refs":arr(ref("EvidenceRef"))}), "当前 data 平铺 Task，并附最近 submitted 事件 evidence_refs；未返回 dependencies/related_papers/related_experiments/latest_events 集合。不可见对象统一 404。"),
"PATCH /tasks/{id}": ("学生本人或绑定导师", ref("Task"), "至少传一个变更字段；submitted/completed 不可编辑。学生不能修改培养任务 due_at、acceptance_criteria、dependency_ids；依赖变更检查环，保存编辑事件。"),
"POST /tasks/{id}/transition": ("所属学生；验收/退回由绑定导师", ref("Task"), "状态规则见 2.3；依赖未完成不能 submitted/completed。培养任务 completed 只由导师从 submitted 验收。无阶段任务当前允许所属学生完成，未额外核对 created_by。data 平铺更新后 Task；同键重试返回原 data。"),
"GET /tasks/{id}/events": ("学生本人或绑定导师", obj({"events":arr(ref("TaskEvent"))}), "按 happened_at/id 倒序分页，包含创建、编辑、流转事件及来源。"),
"POST /files": ("有效实验室成员", obj({"file_id":U,"upload_status":S,"scan_status":S}), "multipart/form-data；purpose=paper/report 允许 PDF/DOCX 20MiB，experiment 允许 PNG/JPEG 10MiB。联合校验扩展名、MIME、文件头及大小；client_upload_id 同文件重试复用原 ID，不同内容 409。初始 uploaded/skipped；不进行安全扫描，创建文献后直接由文件 Worker 解析。"),
"GET /files/{id}": ("文件本人或授权共享文献访问者", ref("File"), "返回元数据，不返回对象存储路径。其他用户必须有可见的关联文献；仅师生绑定不会自动授权全部附件。"),
"GET /files/{id}/download": ("与文件详情相同", None, "成功返回二进制流，Content-Disposition 使用 file_id 扩展名；Cache-Control:no-store、X-Content-Type-Options:nosniff。错误为 JSON；存储不存在返回 503 STORAGE_UNAVAILABLE。"),
"POST /papers": ("上传者本人", obj({"paper_id":U,"ingest_status":S,"ingest_job_id":U}), "file 必须为本人 purpose=paper。创建文献和 paper.ingest_requested outbox，返回 202/queued；同文件已有未撤销文献返回 409 PAPER_EXISTS，没有请求幂等重放，也不返回 version。"),
"GET /papers": ("本人私有文献或有效实验室共享成员", obj({"papers":arr(ref("Paper"))}), "支持 keyword/task_id/cursor/limit；task_id 通过关联阅读笔记筛选。当前年份字段 publication_year，authors 可为 null。"),
"GET /papers/{id}": ("与文献列表相同", ref("Paper"), "包含解析状态和 ingest_error_code；暂无错误正文和 retryable 标志。已撤销或无权限返回 404。"),
"DELETE /papers/{id}": ("文献所有者", obj({"revoked_at":DT}), "JSON 正文带 expected_version；软撤销文献及已关联来源并写 paper.revoked outbox。保留历史数据，后续查询返回 404。"),
"POST /papers/{id}/reingest": ("文献所有者", obj({"ingest_job_id":U,"ingest_status":S,"version":I}), "queued/parsing/indexing 返回 409 INGEST_IN_PROGRESS；其他状态重置 queued/version+1，并请求新来源 revision。"),
"GET /sources/{id}": ("按来源 visibility 和当前关系授权", obj({"id":U,"kind":S,"title":S,"revision":I,"excerpt":S,"locator":nullable(obj({})),"locator_scheme":S,"file_id":nullable(U),"content_hash":S}), "revision 省略使用 active_revision；locator 是 JSON 字符串，经 URL 编码发送，需与 locator_scheme 同 kind。当前仅回显位置并返回快照前 1000 字符，未按页/字段裁剪；没有 can_download，撤销返回 NOT_FOUND。"),
"POST /experiments": ("有效学生本人", ref("Experiment"), "parameters 为 JSON 对象，steps 为字符串数组；不能发送联调旧样例中的字符串。task 可为空或同实验室本人任务；附件为本人实验用途已上传文件。创建 draft/revision=1/version=1，无幂等去重。"),
"GET /experiments/{id}": ("本人；确认后的记录允许绑定导师", ref("Experiment"), "可传 revision 读取历史；导师只在容器当前 confirmed 时能读取。visibility 控制生成来源的可见性，与记录详情权限存在差异。"),
"PATCH /experiments/{id}": ("实验所有者", ref("Experiment"), "内容保存为新 revision，version+1/status=draft，历史确认不覆盖。此 PATCH 是整份内容保存：purpose 必填，未传其他字段会采用默认空内容；不能修改 task_id/visibility。"),
"POST /experiments/{id}/confirm": ("实验所有者", obj({**SCHEMAS["Experiment"]["properties"],"source_id":U}), "仅 draft 可确认；固化当前内容 revision，记录 confirmed_at，生成或更新来源与 SourceRevision/outbox；version+1，内容 revision 不因确认再增加。当前无幂等重放。"),
"POST /notes": ("有效学生本人", ref("Note"), "paper_id 必须同实验室、可访问且 ready；task 为本人任务。引用检查权限、修订与原文；创建 draft/revision=1。"),
"GET /notes/{id}": ("本人；确认后的笔记允许绑定导师", ref("Note"), "支持历史 revision；笔记有独立读取权限，不能仅因文献共享就读取他人私人笔记。"),
"PATCH /notes/{id}": ("笔记所有者", ref("Note"), "保存新 revision/version，status=draft；claims/questions/source_refs 未传默认空数组，客户端应发送完整内容。paper_id/task_id 不可在此修改。"),
"POST /notes/{id}/confirm": ("笔记所有者", obj({**SCHEMAS["Note"]["properties"],"source_id":U}), "确认当前 revision 并生成 note 来源；来源 visibility=mentors，历史 SourceRevision 保留。当前无幂等重放。"),
"GET /weekly-reports": ("学生本人；绑定导师仅非私有草稿", obj({"reports":arr(ref("WeeklyReport"))}), "按 student_id/week_start/status/cursor/limit 筛选。data.reports；导师不见当前 draft 容器，按创建时间/id 倒序。"),
"POST /weekly-reports": ("有效学生本人", ref("WeeklyReport"), "week_start 必须周一；本人每周一个容器，已存在返回原容器，不覆盖本次传入内容。新建 draft/revision=1/version=1；AI 条目要求来源。"),
"GET /weekly-reports/{id}": ("学生本人；绑定导师仅非草稿", ref("ReportDetail"), "revision 省略取当前内容且返回全部 reviews；指定 revision 返回历史内容和该修订 reviews。status/version/current_revision 仍是容器当前状态，submitted_at 属读取的 revision。"),
"PATCH /weekly-reports/{id}": ("周报所属学生", ref("WeeklyReport"), "仅 draft/changes_requested 可修改；四组数组全部必填。新增 revision，version+1，status=draft；保留已提交历史。当前未自动把修改后的 agent 条目标为 human_edited。"),
"POST /weekly-reports/{id}/submit": ("周报所属学生", ref("WeeklyReport"), "仅 draft 可提交；复核来源并冻结当前 revision 的 submitted_at，status=submitted/version+1，写 outbox；支持 Idempotency-Key。"),
"POST /weekly-reports/{id}/reviews": ("有效绑定导师", obj({"review":ref("Review"),"report":ref("ReportDetail")}), "仅 submitted 当前修订可审阅；decision=reviewed/changes_requested。保存独立 Review/version+1；当前无通知生成、审阅行锁和幂等重放。"),
"GET /review-drafts/{id}": ("草稿起草导师本人且仍有效绑定", ref("ReviewDraft"), "由采纳 mentor_feedback.draft 建议产生；读取不等于发布审阅，学生无权读取。"),
"PATCH /review-drafts/{id}": ("草稿起草导师本人且仍有效绑定", ref("ReviewDraft"), "必须匹配草稿 version 和报告 revision；报告状态须 submitted/changes_requested。只更新 body/version，正式发布仍调用 reviews。"),
"POST /agent-runs": ("学生本人或有效绑定导师", obj({"run_id":U,"status":S}), "校验 kind 输入约束（8.0），创建 queued Run 与 outbox，同事务保存幂等结果；client_context 不作为权限依据。没有 Worker 时持续 queued。"),
"GET /agent-runs/{id}": ("目标学生本人或有效绑定导师", ref("Run"), "重新验证运行所属实验室和学生范围；result/error 可以为空。查询不执行模型、不因页面离开取消 Run。"),
"GET /agent-runs/{id}/events": ("与运行详情相同", obj({"events":arr(obj({"seq":I,"step":S,"status":S,"message":nullable(S),"created_at":DT})),"next_seq":I}), "返回 seq>after_seq，按 seq 升序，最多 limit 条；next_seq 为最后已读 seq，空页为原 after_seq。下次直接使用 next_seq，不能额外+1。data.events，非 items。"),
"POST /agent-runs/{id}/cancel": ("运行发起者", ref("Run"), "仅 queued/running，检查 expected_version；撤销租约并设置 cancelled/finished_at/version+1，后续 Worker 不能覆盖终态。"),
"POST /agent-runs/{id}/retry": ("原运行发起者", obj({"run_id":U,"retry_of":U,"status":S}), "仅 failed/cancelled；重新验证原 subject/input，创建新 queued Run，原记录保留。无 JSON 正文，使用新的 Idempotency-Key。"),
"GET /proposals": ("目标学生本人或有效绑定导师", obj({"proposals":arr(ref("Proposal"))}), "按 run_id/status/student_id 筛选；当前固定最多 100 条，无 cursor/limit。列表暂无 can_approve 字段。"),
"GET /proposals/{id}": ("与建议列表相同", obj({"proposal":ref("Proposal"),"can_approve":B}), "can_approve 位于 data 外层而非 proposal 内层；目前检查待处理、有效期与角色动作，正式批准还会核对运行、基线和来源。"),
"POST /proposals/{id}/approve": ("按动作允许的学生/绑定导师", obj({"proposal":ref("Proposal"),"execution_receipt":obj({"resource_type":S,"resource_ids":arr(U),"status":S})}), "只提交 expected_version，不接受修改 payload。事务锁建议、校验 pending/有效期/succeeded/base_versions/来源，白名单写业务、保存唯一回执、applied/version+1；同键重试复用回执。采纳草稿不会自动提交。"),
"POST /proposals/{id}/reject": ("与该建议可批准角色相同", ref("Proposal"), "必须 pending 且未过期，记录 reason 到 outbox，status=rejected/version+1；没有领域对象写入。当前未接 Idempotency-Key，重复原请求返回 409。"),
"POST /internal/v1/runs/{id}/claim": ("服务密钥；原请求范围仍有效", obj({"run_id":U,"status":S,"attempt":I,"lease_token":S,"lease_expires_at":DT,"worker_id":S}), "行锁认领，attempt+1，租约 90 秒；已有有效租约返回 RUN_BUSY。终态只返回 run_id/status/attempt，不返回 lease_token。"),
"POST /internal/v1/runs/{id}/heartbeat": ("服务密钥+当前租约+正文 attempt", obj({"run_id":U,"attempt":I,"lease_expires_at":DT}), "租约必须 running 且未过期；续期至当前时间+90秒。建议每30秒续期；旧 attempt 不可续期。"),
"GET /internal/v1/runs/{id}/context": ("服务密钥+租约+X-Run-Attempt", None, "授权快照仅包含允许的业务对象、确认记录、来源版本和动作白名单；运行前必须获取。再次读取会检查快照授权与来源有效性。"),
"POST /internal/v1/runs/{id}/search": ("服务密钥+租约+X-Run-Attempt", obj({"chunks":arr(obj({"source_id":U,"source_revision":I,"chunk_id":S,"text":S,"locator":obj({}),"score":{"type":"number"}})),"retrieval_mode":S}), "当前 lexical 词面检索，先按快照授权过滤已有 chunks；不是 Embedding 查询，top_k 默认6，上限10。"),
"GET /internal/v1/runs/{id}/sources/{source_id}": ("服务密钥+租约+X-Run-Attempt", obj({"source_id":U,"source_revision":I,"title":S,"kind":S,"excerpt":S,"locator":nullable(obj({})),"file_id":nullable(U),"content_hash":S}), "仅读取运行授权快照中的来源版本；再次验证来源及原请求者访问权。locator 为 JSON 字符串。"),
"POST /internal/v1/runs/{id}/events": ("服务密钥+租约+正文 attempt", obj({"seq":I,"run_id":U}), "按 run_id/attempt/event_key 去重；相同事件内容重试返回同一 seq，不同内容发生幂等冲突；仅运行中允许上报。"),
"POST /internal/v1/runs/{id}/finalize": ("服务密钥+租约+正文 attempt", obj({"run_id":U,"status":S,"proposal_ids":arr(U),"version":I}), "先取 context，验证结果引用与建议白名单/基线；同事务保存 succeeded、result、建议和终态事件。非 ok outcome 不允许 proposal_drafts；同 attempt 同正文重放，已取消/旧租约不能覆盖。"),
"POST /internal/v1/runs/{id}/fail": ("服务密钥+租约+正文 attempt", obj({"run_id":U,"status":S,"version":I}), "保存 failed/finished_at/error及终态事件；同 attempt 同正文重放。重试通过公开 retry 创建新 Run，不能把原终态改回 running。"),
}

META["GET /internal/v1/runs/{id}/context"] = (META["GET /internal/v1/runs/{id}/context"][0], SPEC["paths"]["/internal/v1/runs/{id}/context"]["get"]["responses"]["200"]["content"]["application/json"]["schema"]["properties"]["data"], META["GET /internal/v1/runs/{id}/context"][2])
context_fields={"schema_version":I,"snapshot_id":U,"run_id":U,"requested_by":U,"student_id":U,"lab_id":U,"kind":S,"subject":obj({"student_id":U,"stage_id":nullable(U),"task_id":nullable(U),"paper_id":nullable(U)}),"input":obj({}),"allowed_actions":arr(S),"stage_rule_revision":nullable(I),"stage":nullable(obj({})),"stage_rules":nullable(obj({})),"paper":nullable(obj({})),"tasks":arr(obj({"id":U,"stage_id":nullable(U),"title":S,"description":S,"status":S,"due_at":nullable(DT),"version":I})),"confirmed_experiments":arr(obj({"id":U,"revision":I,"purpose":S,"parameters":obj({}),"steps":arr(S),"results":nullable(S),"version":I})),"confirmed_notes":arr(obj({"id":U,"paper_id":U,"revision":I,"claims":arr(S),"questions":arr(S),"version":I})),"existing_report_version":I,"source_versions":arr(obj({"source_id":U,"revision":I})),"business_versions":arr(ref("BaseVersion")),"limits":obj({"search_top_k":I,"max_proposals":I})}
context_key="GET /internal/v1/runs/{id}/context"
for collection in ("confirmed_experiments", "confirmed_notes"):
    context_fields[collection]["items"]["properties"].update({
        "confirmed_at": nullable(DT), "source_id": U, "source_revision": I})
META[context_key]=(META[context_key][0],obj(context_fields),META[context_key][2])
source_key = "GET /sources/{id}"
META[source_key] = (META[source_key][0], META[source_key][1],
    "revision省略使用active_revision；locator是URL编码的JSON。record_field按保存快照的实际字段返回摘录；其他来源仍返回快照前1000字符。没有can_download，撤销返回NOT_FOUND。")
META[context_key] = (META[context_key][0], META[context_key][1], META[context_key][2] +
    "确认记录包含confirmed_at/source_id/source_revision；周报按上海周一边界筛选，历史缺失确认时间保留null。旧快照不自动升级。")
fail_key="POST /internal/v1/runs/{id}/fail"
META[fail_key]=(META[fail_key][0],obj({"run_id":U,"status":S,"error":obj({"code":S,"message":S,"retryable":B}),"version":I}),META[fail_key][2])
META["POST /internal/v1/runs/{id}/search"][1]["properties"]["chunks"]["items"]["properties"]["score"]=I

for page_key in ['GET /notifications', 'GET /papers', 'GET /stages', 'GET /students', 'GET /tasks', 'GET /tasks/{id}/events', 'GET /weekly-reports']:
    META[page_key][1]["properties"]["next_cursor"] = nullable(S)

# 3.3 list/detail schemas are taken from the same models used by FastAPI.
SCHEMAS.update(LIVE["components"]["schemas"])
META["GET /agent-runs"] = ("学生本人或当前绑定导师", ref("RunPage"),
    "支持 student_id/kind/cursor/limit（默认20最大100）；先按有效师生范围授权，再按created_at/id稳定倒序分页。input仅公开question/week_start/horizon_days，撤权后游标不赋权。")
META["GET /agent-runs/{id}"] = (META["GET /agent-runs/{id}"][0], ref("RunDetail"),
    META["GET /agent-runs/{id}"][2] + "兼容增加student_id/subject/input/created_at以恢复历史；不返回租约或内部快照。")
META["GET /experiments"] = ("学生本人或当前绑定导师", ref("ExperimentPage"),
    "支持student_id/task_id/cursor/limit；导师只见confirmed且visibility为lab/mentors。列表只返回概要；task_id需属于授权学生。")
for key in ("POST /experiments", "GET /experiments/{id}", "PATCH /experiments/{id}", "POST /experiments/{id}/confirm"):
    META[key] = (META[key][0], ref("ExperimentDetail"), META[key][2] +
                 "导师不可读private或draft实验；确认响应含source_id/source_revision，创建及编辑时这两项为空。")
context_fields["stage_rule_source"] = nullable(obj({"source_id": U, "source_revision": I, "locator": obj({})}))
META[context_key][1]["properties"]["stage_rule_source"] = context_fields["stage_rule_source"]
SCHEMAS["Run"]["properties"].update({"student_id": U, "subject": ref("Subject"), "input": obj({}), "created_at": DT})

FIELD_HELP = {
"id":"对象 UUID；路径 id 对应当前资源", "lab_id":"实验室 UUID；服务端复核归属", "student_id":"目标学生 UUID，不表示操作者身份", "owner_id":"记录所有者 UUID", "actor_id":"事件操作者 UUID", "created_by":"创建者 UUID", "mentor_id":"导师 UUID", "version":"容器当前乐观锁版本", "expected_version":"提交当前已读取版本；不匹配返回 409", "revision":"内容修订号，与 version 不同", "current_revision":"容器当前内容修订号", "created_at":"创建时间", "submitted_at":"指定内容修订的提交时间，未提交为空", "confirmed_at":"指定修订确认时间，草稿为空", "due_at":"带时区截止时间；日期转换为上海当天23:59:59", "week_start":"业务周周一，YYYY-MM-DD", "cursor":"服务端返回的游标；首次省略", "limit":"默认20，范围1～100；非通用到所有接口", "source_refs":"EvidenceRef 数组，保留原文、定位及来源版本", "evidence_refs":"本次提交/流转的 EvidenceRef 数组", "source_id":"可引用的来源 UUID", "source_revision":"来源修订号", "chunk_id":"可选检索切片标识", "locator":"EvidenceLocator；查询参数时需序列化为JSON字符串", "locator_scheme":"来源定位方案，与 locator.kind 匹配", "quote":"来源原文，1～300字符", "parameters":"实验参数 JSON 对象", "steps":"步骤字符串数组", "results":"实验结果正文", "reflection":"实验反思正文", "file_ids":"已上传附件 UUID 数组", "task_id":"关联任务 UUID", "paper_id":"文献 UUID", "file_id":"文件 UUID", "client_upload_id":"同一次上传重试保持不变的 UUID", "upload_status":"当前创建后为 uploaded", "scan_status":"兼容字段，当前为 skipped（未扫描）；不作为解析或下载条件", "sha256":"实际字节摘要", "size":"文件字节数", "mime":"文件 MIME", "publication_year":"当前 wire 年份字段，可能为空", "ingest_error_code":"解析失败码，可能为空", "ingest_status":"queued/parsing/indexing/ready/failed", "excerpt":"来源摘录；公开读取目前是快照前1000字符", "visibility":"private/lab/mentors，具体可用枚举依接口", "installation_id":"安装实例随机UUID，不是硬件标识", "device_label":"设备展示名称", "username":"账号；注册时ASCII格式限制", "password":"密码，仅请求使用，不在响应或日志保存", "new_password":"新密码6～12字符", "current_password":"当前密码", "display_name":"用户展示名称", "code":"错误代码或业务枚举，依接口上下文", "origin":"human/agent/human_edited；任务为human/agent_approved", "reason":"建议理由或拒绝原因", "payload":"固定动作数据对象，结构见8.0", "base_versions":"业务对象版本基线数组", "expires_at":"会话/建议到期时间", "access_token":"不透明随机Bearer token；使用安全存储", "token_type":"Bearer", "session_id":"本次登录会话UUID", "allowed_roles":"服务器返回可展示身份数组；科研权限仍校验成员及师生关系", "read_at":"已读时间，未读为空", "closed_at":"关闭时间，未关闭为空", "target":"通知或建议业务定位对象", "dependency_ids":"依赖任务UUID数组", "acceptance_criteria":"验收条件字符串数组", "priority":"1～3，1最高", "is_overdue":"服务端按截止时间及状态计算", "blocking_reason":"当前只根据未完成依赖计算，可能为空", "done_items":"完成事项 ReportItem 数组", "issues":"问题 ReportItem 数组", "next_plan":"下周计划 ReportItem 数组", "help_needed":"需要帮助 ReportItem 数组", "claims":"笔记为字符串数组；结果为带来源的断言数组", "questions":"阅读问题字符串数组", "report_revision":"反馈针对的周报修订号", "report_id":"周报容器UUID", "body":"导师反馈正文", "decision":"阶段accept/return，周报reviewed/changes_requested", "worker_id":"Worker实例展示标识", "attempt":"本次认领序号，必须匹配有效租约", "lease_token":"认领返回的秘密租约，仅Worker保存", "lease_expires_at":"租约截止时间", "event_key":"同次attempt内事件去重键", "seq":"服务端单调事件序号", "next_seq":"最后已读seq，下次作为after_seq", "after_seq":"仅返回seq大于该值的事件，默认0", "step":"执行步骤名称", "message":"用户可读说明，部分事件为空", "top_k":"检索结果数量，默认6，1～10", "query":"检索问题，1～500字符", "source_kinds":"可选来源类型过滤数组", "retrieval_mode":"当前内部查询固定 lexical", "outcome":"ok/insufficient_evidence/needs_input", "missing_inputs":"缺少输入说明数组", "limitations":"结果限制说明数组", "result":"结构化AI运行结果，未完成为空", "proposal_drafts":"待确认建议草稿，最多20项", "proposal_ids":"本次运行实际保存的建议UUID数组", "execution_receipt":"批准成功后的唯一业务执行回执", "retryable":"是否允许安全重试；部分错误默认false", "api_contract":"接口契约配置，当前默认3.2", "min_supported_build":"最低支持构建号，目前仅返回配置", "latest_build":"最新构建号", "update_url":"下载页面地址，未配置为null", "platform":"android", "build":"客户端构建号", "unread_only":"仅未读，默认false", "keyword":"导师姓名或账号ID片段；文献接口为标题检索词", "role":"展示角色student/mentor，不改变授权", "to_status":"目标任务状态", "comment":"任务或阶段操作说明", "goal":"阶段目标", "rule_set_id":"同实验室且已生效的规则集UUID", "type":"业务类型，枚举依结构定义", "kind":"运行/来源/定位类型，枚举依上下文", "status":"资源当前状态，详见对应状态表", "summary":"结果摘要", "retry_of":"重试来源Run UUID", "started_at":"运行开始时间，尚未启动为空", "finished_at":"运行结束时间，未结束为空", "title":"业务标题", "text":"周报条目或检索正文", "field":"record_field 定位字段名", "page":"pdf_page 页码，从1开始", "paragraph":"docx_paragraph 段落号，从1开始", "content_hash":"来源快照摘要", "resource_type":"业务回执的资源类型", "resource_ids":"本次写入的业务对象UUID数组", "can_approve":"建议详情外层的服务器审批能力判断", "error":"运行失败对象，成功或未失败为空", "revoked_at":"软撤销时间", "ingest_job_id":"解析请求outbox事件UUID", "authors":"作者数组，未解析时可能为空", "doi":"DOI，可能为空", "happened_at":"任务事件时间", "from_status":"变更前任务状态，创建事件为空字符串", "from":"不使用该字段", "name":"展示名称"
}

FIELD_HELP.update({
    "role": "注册时选择student或mentor；业务查询时仅选择已有身份的视图",
    "account_role": "注册账号身份student或mentor，登录后不能由前端修改",
    "allowed_roles": "后端返回可展示身份数组；科研权限仍校验成员及师生关系",
    "collaboration_enabled": "是否已具备实验室科研协作身份，未入组学生为false",
    "onboarding_status": "choose_mentor选择导师；pending等待确认；joined已加入",
})

UID = "10000000-0000-4000-8000-000000000001"
def resolve(schema, bank=SCHEMAS):
    if "$ref" in schema: return bank[schema["$ref"].split("/")[-1]]
    return schema

def type_name(schema, bank=SCHEMAS):
    if "$ref" in schema: return schema["$ref"].split("/")[-1]
    if "anyOf" in schema: return " / ".join(type_name(x,bank) for x in schema["anyOf"])
    if schema.get("type") == "array": return "array<"+type_name(schema.get("items",{}),bank)+">"
    return schema.get("format") or schema.get("type","any")

def constraints(schema):
    pieces=[]
    for key,label in [("enum","枚举"),("default","默认"),("minimum","最小"),("maximum","最大"),("minLength","最短"),("maxLength","最长"),("minItems","最少项"),("maxItems","最多项"),("pattern","格式")]:
        if key in schema: pieces.append(label+":"+json.dumps(schema[key],ensure_ascii=False))
    return "；".join(pieces)

def field_table(schema, bank=SCHEMAS, request=False):
    schema=resolve(schema,bank)
    if schema.get("type")=="array":
        return "`data` 为 "+type_name(schema,bank)+"；数组元素字段如下：\n\n"+field_table(schema.get("items",{}),bank,request)
    props=schema.get("properties",{})
    if not props: return "对象内容依业务结果；当前类型允许动态字段。\n"
    required=set(schema.get("required",[]))
    lines=["| 字段 | 类型 | "+("必填" if request else "说明")+" | "+("约束 / 说明" if request else "取值 / 约束")+" |","| --- | --- | --- | --- |"]
    for name,item in props.items():
        desc=FIELD_HELP.get(name,"业务字段，按当前返回读取")
        rule=constraints(item)
        if request: lines.append(f"| `{name}` | {type_name(item,bank)} | {'是' if name in required else '否'} | {rule+'；' if rule else ''}{desc} |")
        else: lines.append(f"| `{name}` | {type_name(item,bank)} | {desc} | {rule or '—'} |")
    return "\n".join(lines)+"\n"

def sample(schema, name="", bank=SCHEMAS):
    schema=resolve(schema,bank)
    if "anyOf" in schema:
        if any(x.get("type")=="null" for x in schema["anyOf"]): return None
        return sample(schema["anyOf"][0],name,bank)
    if "default" in schema: return schema["default"]
    if schema.get("enum"): return schema["enum"][0]
    typ=schema.get("type")
    if typ=="object": return {k:sample(v,k,bank) for k,v in schema.get("properties",{}).items()}
    if typ=="array": return []
    if typ=="boolean": return True
    if typ in {"integer","number"}: return schema.get("minimum",1)
    if schema.get("format")=="uuid": return UID
    if schema.get("format")=="date": return "2026-09-28"
    if schema.get("format")=="date-time": return "2026-10-02T09:30:00+08:00"
    return {"username":"demo_student","password":"<用户输入的密码>","new_password":"<用户输入的6至12字符新密码>","current_password":"<当前密码>","access_token":"<登录返回的不透明token>","token_type":"Bearer","display_name":"演示学生","device_label":"Android 调试设备","purpose":"复现实验基线","title":"完成基线实验","goal":"完成开题准备","query":"本周实验结果","question":"如何验证实验结论","worker_id":"worker-dev-01","event_key":"load-records-1","step":"load_confirmed_records","summary":"已读取本周确认记录","body":"请补充实验结果","reason":"本周资料暂不完整","reflection":"需要增加重复实验","results":"记录本次结果","comment":"提交导师验收","text":"完成了实验记录","quote":"来源中实际存在的原文","status":"queued","upload_status":"uploaded","scan_status":"pending","ingest_status":"queued","type":"task_due","kind":"experiment","mime":"application/pdf","sha256":"a"*64,"content_hash":"b"*64,"field":"results","retrieval_mode":"lexical","api_contract":"3.2","expires_at":"2026-10-09T09:30:00+08:00","lease_token":"<仅Worker保存的租约token>"}.get(name,"示例内容")

REQUEST_OVERRIDES = {
"POST /auth/register":{"username":"student_new","password":"<用户输入的6至12字符密码>","display_name":"学生甲","role":"student"},
"POST /mentor-applications":{"mentor_id":UID,"lab_id":UID},
"POST /mentor-applications/{id}/decision":{"decision":"approve"},
"POST /stages":{"student_id":UID,"title":"开题准备","goal":"完成相关工作综述","due_at":"2026-10-31T23:59:59+08:00"},
"PATCH /stages/{id}":{"expected_version":1,"title":"开题准备更新"},
"POST /stages/{id}/review":{"expected_version":2,"decision":"accept","comment":"通过阶段验收"},
"POST /tasks":{"student_id":UID,"title":"完成基线实验","description":"记录参数与结果","type":"experiment","due_at":"2026-10-09T23:59:59+08:00","priority":2,"acceptance_criteria":["结果可复现"],"dependency_ids":[]},
"PATCH /tasks/{id}":{"expected_version":1,"title":"补充基线实验记录"},
"POST /tasks/{id}/transition":{"expected_version":2,"to_status":"submitted","evidence_refs":[],"comment":"提交导师验收"},
"POST /papers":{"file_id":UID,"title":"多模态检索综述","visibility":"private"},
"POST /experiments":{"task_id":UID,"visibility":"mentors","purpose":"复现实验基线","parameters":{"batch_size":64,"seed":42},"steps":["固定数据划分","运行训练并记录结果"],"results":"Recall@10=71.4%","reflection":"仍需重复验证","file_ids":[]},
"PATCH /experiments/{id}":{"expected_version":1,"purpose":"复现实验基线","parameters":{"batch_size":64,"seed":43},"steps":["运行第二个随机种子"],"results":"Recall@10=71.8%","reflection":"汇总均值和方差","file_ids":[]},
"POST /notes":{"paper_id":UID,"task_id":None,"claims":["记录人工阅读结论"],"questions":["指标如何定义？"],"source_refs":[]},
"PATCH /notes/{id}":{"expected_version":1,"claims":["补充人工阅读结论"],"questions":[],"source_refs":[]},
"POST /weekly-reports":{"week_start":"2026-09-28","done_items":[{"id":UID,"text":"完成基线环境搭建","origin":"human","source_refs":[]}],"issues":[],"next_plan":[],"help_needed":[]},
"PATCH /weekly-reports/{id}":{"expected_version":1,"done_items":[{"id":UID,"text":"完成基线环境搭建与验证","origin":"human","source_refs":[]}],"issues":[],"next_plan":[],"help_needed":[]},
"POST /weekly-reports/{id}/reviews":{"expected_version":3,"report_revision":2,"decision":"changes_requested","body":"请补充消融实验"},
"POST /agent-runs":{"kind":"weekly_report","subject":{"student_id":UID},"input":{"week_start":"2026-09-28"},"client_context":{"page":"weekly-report-edit"}},
"POST /internal/v1/runs/{id}/events":{"attempt":1,"event_key":"load-records-1","step":"load_confirmed_records","status":"completed","message":"已读取本周确认记录"},
"POST /internal/v1/runs/{id}/finalize":{"attempt":1,"result":{"outcome":"insufficient_evidence","summary":"本周确认记录不足","claims":[],"missing_inputs":["已确认的实验记录"],"limitations":["未生成可执行建议"]},"proposal_drafts":[]},
"POST /internal/v1/runs/{id}/fail":{"attempt":1,"code":"MODEL_TIMEOUT","message":"模型请求超时","retryable":True},
}

IDEMPOTENT={"POST /stages/{id}/submit","POST /tasks/{id}/transition","POST /weekly-reports/{id}/submit","POST /agent-runs","POST /agent-runs/{id}/retry","POST /proposals/{id}/approve","POST /files"}

INTRO = """# 研迹项目接口文档

文档版本：1.2（当前实现说明）
更新日期：2026-10-05  
业务契约版本：配置默认 `3.2`；Apifox 文件版本 `3.2.0`；配置可被已有 .env 覆盖。
适用范围：Flutter/Android 客户端、业务后端和 Agent Worker。

本文参考所提供接口文档的编排方式，按接入约定、权限范围、模块汇总、参数、示例和业务规则组织。内容依据本项目当前 Controller、Service、Pydantic 模型及接口契约核对；示例为合成数据，不包含真实密码、token 或服务密钥。示例 UUID 必须替换为当前环境实际对象，不能直接用于联调。

**本文描述当前接口，不把目标需求写成已实现承诺。** 接口路径全部存在；部分联调要求仍未实现，均在对应接口和第 11 节注明。修改业务约定时，以根目录《02-接口与数据契约.md》及经确认的兼容方案为准。

## 目录

1. [接入约定](#1-接入约定)
2. [身份权限与业务状态](#2-身份权限与业务状态)
3. [共享数据结构](#3-共享数据结构)
4. [身份与总览及导师申请：17 个接口](#4-身份与总览13-个接口)
5. [阶段与任务：12 个接口](#5-阶段与任务12-个接口)
6. [文件与来源：9 个接口](#6-文件与来源9-个接口)
7. [实验、笔记、周报：16 个接口](#7-实验笔记周报16-个接口)
8. [AI 与建议：9 个接口](#8-ai-与建议9-个接口)
9. [Agent 内部接口：8 个接口](#9-agent-内部接口8-个接口)
10. [启动与典型调用流程](#10-启动与典型调用流程)
11. [当前实现限制与兼容说明](#11-当前实现限制与兼容说明)
12. [文件索引与维护](#12-文件索引与维护)
13. [Agent 端与前后端对接（独立 Java Agent 联调）](#13-agent-端与前后端对接独立-java-agent-联调)

## 1. 接入约定

### 1.1 地址和内容类型

| 环境 | 基础地址 | 使用方式 |
| --- | --- | --- |
| 本机开发 | `http://127.0.0.1:8000` | 仅本机使用 |
| 当前 EasyTier 调试网络 | `http://192.168.8.230:8000` | 以实际虚拟IP为准，需启动外部监听并放行防火墙 |
| 正式部署 | `https://<服务域名>` | 由部署环境提供 |

公开接口统一前缀 `/api/v1`，Worker 接口前缀 `/internal/v1`。前端 `API_BASE_URL` 只填写协议、主机和端口，统一网络层再拼接公开前缀。`/docs` 是 Swagger 调试页，`/openapi.json` 是运行时接口定义。

JSON 请求使用 `Content-Type: application/json`；文件上传使用 `multipart/form-data`，由客户端库生成 boundary；下载成功返回二进制流。即使 DELETE 文献也需要 JSON 正文 expected_version。没有请求体的接口不要提交额外业务 JSON。

### 1.2 认证与请求头

公开无需登录接口：注册、登录、客户端配置。其他公开业务接口使用服务端会话 token：

```http
Authorization: Bearer <access_token>
X-Client-Platform: android
X-App-Version: 0.1.0
X-App-Build: 1
X-Installation-Id: <安装实例UUID>
```

身份以 Bearer 会话与服务器关系决定；请求里的 role、student_id、lab_id 和安装标识不授予权限。客户端头用于版本和安装信息，当前版本头未实现低版本写拦截。token 默认有效7天、每次登录独立创建，没有 refresh 接口；保存于客户端安全存储。

需要请求去重的接口额外发送 `Idempotency-Key`，当前实现要求非空且最多100字符，建议使用UUID。同一次未知结果重试保留原键和原正文。字段变更表示新意图，生成新键。具体哪些接口已支持见各模块汇总表。

Worker 使用 `X-Service-Key`；除认领外还需 `X-Run-Lease`。context/search/source 使用头 `X-Run-Attempt`；heartbeat/events/finalize/fail 使用正文 attempt。Worker 接口不使用 App Bearer token，密钥不得写入 APK 或发给前端。部署环境限制内部前缀访问。

### 1.3 字段、时间、分页和版本

- 字段为 snake_case，业务对象ID为UUID字符串；文件摘要和事件key不是UUID。
- 时间目标为带时区RFC3339，日期为YYYY-MM-DD，业务周按Asia/Shanghai周一开始；当前部分直接序列化时间存在无时区缺口。
- due_at 可传带时区时间，或日期；日期转换为上海当天23:59:59，数据库存UTC。
- 一般列表默认limit=20、最大100，按cursor分页；学生列表及Proposal有已知例外，见各接口。
- version 为对象当前状态/编辑版本；revision 为内容修订号。确认/提交可能只增加version，不增加内容revision。
- PATCH 是否局部修改依接口确定：阶段/任务使用传入字段局部更新，实验/笔记/周报使用完整内容保存。
- 请求模型拒绝未知 JSON 字段；未知查询参数通常不会报错，不代表后端已经支持该筛选。

### 1.4 成功与错误格式

除二进制下载成功外，成功响应统一如下。各接口的“data字段”表描述实际 data 内容，不是额外一层包装：

```json
{
  "code": 0,
  "data": {
    "id": "10000000-0000-4000-8000-000000000001",
    "version": 1
  },
  "message": "success"
}
```

列表容器目前分别为 tasks/students/papers/reports/proposals/events/items，不要统一假设 items。会话列表为 data 数组。data.next_cursor 为空表示当前结果没有下一页；X-Request-Id 每次请求重新生成，并在 X-Request-Id 响应头返回。

```json
{
  "code": 40900,
  "data": {
    "error_code": "VERSION_CONFLICT",
    "retryable": false,
    "details": {
      "current_version": 4
    }
  },
  "message": "内容已更新，请刷新后重试"
}
```

| HTTP | 当前常见错误码 | 含义 |
| --- | --- | --- |
| 400 | INVALID_STATE、INVALID_PERIOD | 状态或业务周不合法 |
| 401 | INVALID_CREDENTIALS、SESSION_EXPIRED、SESSION_REVOKED | 登录或会话失效 |
| 403 | FORBIDDEN | 身份/师生关系/实验室范围不允许 |
| 404 | NOT_FOUND | 不存在或当前不可见 |
| 409 | VERSION_CONFLICT、IDEMPOTENCY_CONFLICT、DEPENDENCY_CYCLE、PAPER_EXISTS、INGEST_IN_PROGRESS、SOURCE_STALE、INVALID_STATE | 版本、依赖、重试或状态冲突 |
| 413 | FILE_TOO_LARGE | 超出文件限额 |
| 415 | UNSUPPORTED_FILE_TYPE | 当前代码实际返回值；目标契约为FILE_TYPE_UNSUPPORTED |
| 422 | VALIDATION_ERROR、SOURCE_NOT_READY | 字段无效、来源未就绪 |
| 429 | QUOTA_EXCEEDED | 登录失败限速，details.retry_after 表示秒数 |
| 503 | STORAGE_UNAVAILABLE、SERVICE_NOT_CONFIGURED | 存储缺失或内部服务密钥未配置；目标通用码为SERVICE_UNAVAILABLE |

内部接口另有 SERVICE_UNAUTHORIZED、SCOPE_REVOKED、RUN_BUSY、LEASE_INVALID、LEASE_EXPIRED、CONTEXT_REQUIRED 等业务码。业务异常、参数验证、未知路径/方法和未捕获异常均使用 Result。426 CLIENT_UPGRADE_REQUIRED、SOURCE_REVOKED 占位属于待补要求。

## 2. 身份权限与业务状态

### 2.1 角色与实验室范围

本项目采用实验室成员与师生关系，不提供通用角色/权限目录管理HTTP接口。成员角色为 student/mentor；同一账号可在有效成员范围拥有多个身份，allowed_roles由服务器计算。

| 身份 | 允许范围 |
| --- | --- |
| 学生 | 本人任务、本人实验/笔记、本人周报和允许采纳的建议 |
| 导师 | 有效绑定学生的阶段/任务；已确认记录；非草稿周报；导师动作建议 |
| 实验室成员 | visibility=lab 的共享文献与来源 |
| Agent Worker | 有效服务身份、租约和运行授权快照内的对象 |

操作者不从请求body推导。无权对象常返回404；修改student_id或lab_id不能越权。阶段建立和培养任务规则维护由绑定导师操作。公开注册可选择学生或导师账号；导师注册时自动创建实验室。学生账号可进入学生首页，导师审批后才加入实验室并开放科研协作功能。allowed_roles仅表示可展示身份，科研写入仍校验实验室成员和师生关系。

来源visibility：private仅所有者；lab为有效实验室成员；mentors为所有者或有效绑定导师。实验详情和生成来源的权限目前并不完全一致，且部分owner分支未复核成员撤销，见第11节。

### 2.2 会话与密码

密码使用Argon2哈希，token只保存SHA-256摘要。错误账号/密码统一提示；修改密码撤销所有会话，退出只撤销当前会话；撤销其他会话只允许本人。服务端没有客户端可选择的“导师登录”权限提升入口。

### 2.3 状态转换

| 资源 | 状态与操作 |
| --- | --- |
| 阶段 | active → submitted → accepted；导师return回active |
| 任务 | todo → in_progress/blocked；in_progress → blocked/submitted；blocked → in_progress/submitted；submitted → completed/in_progress |
| 个人任务 | 当前无stage_id且属于本人可明确completed；未额外检查创建者 |
| 实验/笔记 | 创建draft，编辑新增revision并回draft，confirm固化当前revision为confirmed |
| 周报 | draft → submitted → reviewed/changes_requested；退回后保存新修订回draft |
| 文献解析 | queued → parsing → indexing → ready，失败failed；独立文件Worker直接解析，不需要安全扫描 |
| Run | queued → running → succeeded/failed；queued/running可cancelled；重试新建Run |
| Proposal | pending → applied/rejected；到期禁止批准，当前未自动维护expired状态 |

任务依赖未完成不能提交/完成；学生可保存真实实验，即使关联任务blocked。培养任务完成需导师验收。AI建议获采纳只生成草稿，不会替用户确认实验、确认笔记或提交周报。

## 3. 共享数据结构

以下结构描述当前响应字段及嵌套输入。模型里的 nullable 字段可以返回null；数组示例为空只表示没有记录。参数表的“必填”指字段必须存在，是否可为null另看类型。
"""

EXTRAS = {
5:"""### 5.0 阶段与任务规则

依赖写入TaskDependency关系表并检查环；阶段提交保存StageSubmission历史；任务创建、编辑和流转记录TaskEvent。期限与验收标准不能通过学生培养任务PATCH绕过导师权限。
""",
6:"""### 6.0 文件格式与来源查询

| purpose | 扩展名 | MIME | 最大字节数 |
| --- | --- | --- | --- |
| paper/report | .pdf | application/pdf | 20 × 1024 × 1024 |
| paper/report | .docx | application/vnd.openxmlformats-officedocument.wordprocessingml.document | 20 × 1024 × 1024 |
| experiment | .png | image/png | 10 × 1024 × 1024 |
| experiment | .jpg/.jpeg | image/jpeg | 10 × 1024 × 1024 |

文件名不作为存储路径；不提供任意URL抓取或分片续传。下载前检查HTTP和Content-Type，不能把401 JSON保存成PDF。扫描和解析属于后续异步流程，上传成功不代表文献ready。

来源定位查询使用如下参数表达，客户端库应执行URL编码：

```text
GET /api/v1/sources/{id}?revision=1&locator={"kind":"record_field","field":"results"}
```

目前该定位仅校验类型并回显，不保证摘录就是指定字段/页；当前不支持locator_kind/page分离参数。
""",
7:"""### 7.0 修订与内容保存

实验参数为对象，步骤为数组；实验/笔记PATCH不是任意字段局部修改。客户端应先GET取得整份内容和version，再提交完整内容。周报PATCH必须发送四组内容数组。确认时source_id用于后续EvidenceRef；历史revision保留，不能把容器version当作来源revision。

ReportItem.origin=human可无来源；agent必须至少一个来源。用户改写AI文字应使用human_edited；当前服务端尚未自动推导转换。
""",
8:"""### 8.0 运行输入与建议动作

| kind | 必填输入与校验 |
| --- | --- |
| stage_plan | subject.student_id和stage_id；阶段在目标学生范围；input.goal可选 |
| paper_guide | subject.paper_id；文献可访问且ready；input.question可选 |
| weekly_report | input.week_start为业务周周一 |
| research_qa | input.question非空；conversation_id可选 |
| risk_brief | input.horizon_days为整数1～30 |

当前未保存client_context作为运行字段；仅允许其作为请求入口数据，不用于权限。Worker finalize可将资料不足记为status=succeeded、outcome=insufficient_evidence。

| action_type | 允许确认者 | payload与回执 |
| --- | --- | --- |
| task.create_batch | 培养任务绑定导师；无阶段个人任务学生本人 | tasks每批1～20项；local_key/title/type/stage_id?/due_at?/acceptance_criteria/depends_on_local_keys/existing_dependency_ids。回执resource_type=task，附local_key_ids |
| task.reschedule_batch | 绑定导师 | items每批1～20项，task_id/new_due_at/reason?；回执task/rescheduled |
| weekly_report.draft | 目标学生 | week_start及四组ReportItem数组；回执weekly_report/draft |
| reading_note.draft | 目标学生 | paper_id/task_id?/claims/questions/source_refs；回执reading_note/draft |
| mentor_feedback.draft | 绑定导师 | report_id/report_revision/body；回执mentor_review_draft/draft |

base_versions为type/id/version数组，审批前锁定目标并比较。新建周报基线允许type=weekly_report、id=null、version=0；其他对象需实际ID。客户端审批只提交expected_version，不能传临时改过的payload。一个建议创建批次中若混合不同确认角色动作，应由Worker拆分，不能借混合payload扩大权限。
""",
9:"""### 9.0 Worker 调用规则

1. claim取得attempt、lease_token和90秒租约。
2. context使用X-Run-Attempt与X-Run-Lease获取授权快照。
3. search/source只读取授权快照内有效来源；根据实际检索结果构造引用。
4. 每30秒heartbeat，进度用event_key去重上报。
5. 成功finalize或失败fail；旧attempt、过期租约或已取消Run不能覆盖终态。

X-Service-Key为所有内部调用必填，必须配置至少32字符的服务密钥。X-Run-Lease在路由绑定中可省略，但业务校验会拒绝缺失值。终态回调可按原attempt和正文重放。当前检索返回retrieval_mode=lexical。
"""
}

ENDING = """## 10. 启动与典型调用流程

### 10.1 启动

在backend目录、已配置.env和已有MySQL表的情况下：

```powershell
conda activate yanji-backend
python -m scripts.check_db
python -m uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```

已有配置不要重复用.env.example覆盖.env；已有表无需再次初始化。打开/docs调试，/openapi.json下载运行时定义。EasyTier同学使用服务器实际虚拟IP；本机127.0.0.1不能作为他人设备的服务器地址。

### 10.2 登录与任务

登录 → 保存token → /me取得真实角色与ID → /tasks → /tasks/{id} → 携带expected_version和Idempotency-Key流转 → 重新读取真实状态。401重新登录，409读取最新版本后由用户决定新操作。

### 10.3 上传与阅读

上传files保留client_upload_id → 创建papers → 轮询ingest_status → ready后创建阅读笔记/发起paper_guide → 引用点击sources。须启动独立文件Worker（python -m scripts.run_worker --only files），无需ClamAV或Docker；未运行时文献保持queued，不能用上传成功替代ready判断。

### 10.4 实验与周报

创建实验草稿 → 完整内容PATCH → confirm取得source_id及revision → 人工创建周报或发起weekly_report Run → 轮询events → 获取并批准Proposal → 得到draft → 用户PATCH → 用户submit → 导师reviews。

前端读取next_seq后原样作为after_seq；退出页面不重新创建Run。Task/Proposal审批和周报提交遇到未知结果时保留原请求键。当前其他写接口没有全部支持此恢复行为，应按照已知限制处理。

### 10.5 运维存活检查（目录外额外接口）

```http
GET /health/live
```

无需登录，200返回 `{"code":0,"data":{"status":"ok"},"message":"success"}`，只代表进程存活，不代表MySQL、存储或Worker已就绪。该接口不计入71个业务/内部契约接口。

`GET /health/ready` 检查数据库、文件和Agent消费者心跳及待处理资源数量。正常返回200，`data`包含 `status/database/agent_execution_mode/workers/queues`；消费者缺失、心跳过期或任务超过积压阈值返回503，`data.error_code=BACKGROUND_NOT_READY`，同样指标位于 `data.details`；数据库或心跳表不可用返回 `READINESS_UNAVAILABLE`。心跳默认5秒一次、60秒过期，积压阈值默认300秒。该检查不计入71个业务/内部契约接口，不代表模型结果质量验收。

## 11. 当前实现限制与兼容说明

| 项目 | 当前实现 | 目标要求或客户端处理 |
| --- | --- | --- |
| 接口数量 | 63公开+8内部路由存在 | 不能据此认定全部业务验收完成 |
| 版本拦截 | client-config返回配置，没有426写拦截 | 前后端补兼容策略后再宣称低版本禁止写 |
| 请求幂等 | 本文标“必填/已接”7项；其他未全部接入 | 创建实验重试可能两个ID；拒绝/审阅/文献创建重试返回409 |
| 导师通知 | 只保存review，未创建Notification | 自动通知与title/body字段待补 |
| 当前响应字段 | tasks/students/events、publication_year、uploaded | 新联调示例items/year/completed需先与原契约统一，不能单边重命名 |
| 来源定位 | record_field按实际快照字段定位；其他公开source仍是前1000字符 | PDF/DOCX公开定位与can_download待补；记录已可检索和定位 |
| 引用撤销 | 直接来源返回404，周报等嵌入quote可能仍返回 | SOURCE_REVOKED占位及每次展示权限复核待补 |
| 时间 | 部分ORM时间无offset | 带时区统一输出待补；本文示例使用目标标准格式 |
| 分页 | 学生cursor返回user.id却按mentorship.id排序；Proposal固定100条 | 存在漏/重复风险，Proposal无next_cursor |
| 页面展示 | /me、dashboard、students、task detail字段较精简 | 新说明的进度、风险卡、关联资料和待审计数待补 |
| AI编辑标记 | origin由提交方提供 | 尚未强制比较旧条目推导human_edited |
| 撤权 | 部分记录owner分支未重新检查成员关系 | 需补成员撤销后读取/编辑边界 |
| can_approve | 只检查部分角色、状态与有效期 | true不保证当前基线/来源仍可审批；正式approve继续复核 |
| 异步运行 | Worker支持internal模型处理和external Java分发；外部分发保留outbox至Run终态 | Java部署与真实三端验收待完成；Embedding适配器未接通 |
| 并发 | 若干行锁/唯一约束存在 | 顺序重试测试不证明MySQL并发幂等与审阅安全 |
| 错误 | 所有JSON错误统一Result，保留真实HTTP状态 | 字符串业务码读取data.error_code，详情读取data.details |
| OpenAPI | 请求模型较完整，响应模型未完整声明 | DTO生成不能只依赖运行时空response schema；结合本文/Apifox并安排补全 |

完整证据见[前后端联调符合性检查](前后端联调符合性检查.md)。上述限制是当前行为说明，未通过写文档修改接口；不能把表内目标能力当作已经可调用。

## 12. 文件索引与维护

| 文件 | 用途 |
| --- | --- |
| `docs/研迹项目接口文档.md` | 当前实现的完整中文接口手册 |
| `contracts/apifox-openapi.json` | 可导入Apifox的目标契约，部分响应定义仍需补 |
| `/openapi.json` | 启动服务实际导出的路由和输入模型 |
| `docs/前后端联调符合性检查.md` | 差异与实测证据 |
| `docs/Agent内部接口联调.md` | Worker调用补充说明 |
| `docs/agent_三端对接附录.md` | 第 13 节的生成源文件，修改后同步更新本手册 |
| `sql/001_yanji_mysql.sql` | MySQL建库表结构 |
| `scripts/generate_api_documentation.py` | 本手册生成器，参数取运行时模型，规则为人工核对元数据 |

后端字段、枚举、权限或状态发生改变时，同步修改生成器规则、Apifox、联调说明和客户端DTO。重新生成使用 `python -m scripts.generate_api_documentation`；生成器检查71个接口是否完整覆盖及所有JSON示例是否合法。生成不会连接数据库、运行迁移或调用接口。
"""

GROUPS = OrderedDict([
(4,("身份与总览及导师申请：17 个接口",["/auth/","/me","/mentors","/mentor-applications","/client-config","/dashboard","/students","/notifications"])),
(5,("阶段与任务：12 个接口",["/stages","/tasks"])),
(6,("文件与来源：9 个接口",["/files","/papers","/sources"])),
(7,("实验、笔记、周报：16 个接口",["/experiments","/notes","/weekly-reports","/review-drafts"])),
(8,("AI 与建议：9 个接口",["/agent-runs","/proposals"])),
(9,("Agent 内部接口：8 个接口",["/internal/"])),
])

def dump(value): return "```json\n"+json.dumps(value,ensure_ascii=False,indent=2)+"\n```\n"
def key_for(method,path): return method.upper()+" "+(path.removeprefix("/api/v1") if path.startswith("/api/v1") else path)

def main():
    operations=[]
    for path,item in SPEC["paths"].items():
        for method,op in item.items():
            if method not in {"get","post","patch","delete"}: continue
            assert path in LIVE["paths"] and method in LIVE["paths"][path], (method,path)
            key=key_for(method,path)
            assert key in META,key
            operations.append((method,path,op,key))
    assert len(operations)==len(META)==73
    lines=[INTRO.replace("## 1. 接入约定", '\n> 2026-10-02 契约 3.2：公开注册填写账号、姓名、密码，并选择学生或导师身份；省略role时默认学生，导师注册时自动创建对应实验室。登录后选择导师并提交申请；导师批准后加入实验室并建立师生关系，拒绝后可查看原因并重新申请。\n>\n> 所有 JSON 响应（含内部接口和健康检查）统一 Result<T>，顶层仅 code/data/message。成功 code=0、message="success"；失败 code=HTTP状态码×100（如 40100、40900、42200、50000），HTTP 状态码保持真实含义。错误 data 为 {error_code, retryable, details}，原字符串业务码保留在 data.error_code。请求追踪使用 X-Request-Id 响应头；支持游标的列表使用 data.next_cursor，末页为 null。文件下载成功仍返回二进制，失败返回 Result。前端和 Agent Worker 需要同步迁移旧 meta/error 解析；不再返回旧包装。\n'+"\n## 1. 接入约定")]
    for i,name in enumerate(["Stage","Task","TaskEvent","EvidenceLocator","EvidenceRef","ReportItem","Experiment","Note","WeeklyReport","ReportDetail","Review","ReviewDraft","File","Paper","Notification","Run","AgentResult","Proposal","BaseVersion"],1):
        lines.extend([f"### 3.{i} {name}\n",field_table(SCHEMAS[name])])
    for i,name in enumerate(["Subject","AgentResultIn","Claim","ProposalDraft","BaseVersion"],20):
        lines.extend([f"### 3.{i} {name}（嵌套请求字段）\n",field_table(REQUEST_SCHEMAS[name],REQUEST_SCHEMAS,True)])
    covered=[]
    for section,(title,prefixes) in GROUPS.items():
        selected=[x for x in operations if any(x[3].split(" ",1)[1].startswith(p) for p in prefixes)]
        lines.append(f"## {section}. {title}\n")
        if section in EXTRAS: lines.append(EXTRAS[section])
        lines.extend(["| 方法 | 路径 | 权限 | 请求去重 | 返回data |","| --- | --- | --- | --- | --- |"])
        for method,path,op,key in selected:
            auth,response,note=META[key]
            idem="必填/已接" if key in IDEMPOTENT else ("租约+事件/回调去重" if section==9 else "未接公共幂等缓存" if method not in {"get"} else "—")
            lines.append(f"| {method.upper()} | `{path}` | {auth} | {idem} | {type_name(response) if response is not None else '二进制流'} |")
        lines.append("")
        for n,(method,path,op,key) in enumerate(selected,1):
            covered.append(key)
            auth,response,note=META[key]
            live_op=LIVE["paths"][path][method]
            success=next(str(x) for x in live_op["responses"] if str(x).startswith("2"))
            lines.extend([f"### {section}.{n} {op['summary']}\n",f"`{method.upper()} {path}`  \n权限：{auth}。成功HTTP：{success}。\n",f"业务规则：{note}\n"])
            params=[p for p in live_op.get("parameters",[]) if p["in"] in {"path","query"}]
            if params:
                lines.extend(["路径与查询参数：\n","| 参数 | 位置 | 类型 | 必填 | 约束 / 说明 |","| --- | --- | --- | --- | --- |"])
                for p in params:
                    rule=constraints(p["schema"])
                    lines.append(f"| `{p['name']}` | {p['in']} | {type_name(p['schema'],REQUEST_SCHEMAS)} | {'是' if p.get('required') else '否'} | {rule+'；' if rule else ''}{FIELD_HELP.get(p['name'],'对象UUID或筛选字段')} |")
                lines.append("")
            if key in IDEMPOTENT: lines.append("请求头：`Idempotency-Key` 必填；最多100字符。\n")
            if section==9:
                extras=[p for p in live_op.get("parameters",[]) if p["in"]=="header" and p["name"].lower()!="x-service-key"]
                lines.append("请求头：`X-Service-Key` 必填"+("；"+"；".join(f"`{p['name']}`（{'路由必填' if p.get('required') else '业务必填'}）" for p in extras) if extras else "")+"。\n")
            body=live_op.get("requestBody",{}).get("content",{})
            if body:
                media,content=next(iter(body.items()))
                schema=content["schema"]
                lines.extend([f"请求体（{media}）：\n",field_table(schema,REQUEST_SCHEMAS,True)])
                if media=="application/json":
                    value=REQUEST_OVERRIDES.get(key,sample(schema,bank=REQUEST_SCHEMAS))
                    lines.extend(["请求示例：\n",dump(value)])
                else:
                    lines.extend(["表单示例：file选择本地PDF实际字节；purpose=paper；lab_id使用/me中的实验室UUID；client_upload_id为本次上传新生成UUID。不要在JSON中传本地路径。\n"])
            else: lines.append("请求体：无。\n")
            if response is None:
                lines.append("成功响应：文件二进制流；错误按JSON读取。\n")
            else:
                lines.extend(["返回data字段：\n",field_table(response)])
                value=sample(response)
                if key in ['GET /mentors', 'GET /notifications', 'GET /papers', 'GET /stages', 'GET /students', 'GET /tasks', 'GET /tasks/{id}/events', 'GET /weekly-reports', 'GET /agent-runs', 'GET /experiments']: value["next_cursor"]=None
                if key=="POST /auth/login": value["user"].update({"account_role":"student","allowed_roles":["student"]})
                if key=="GET /me":
                    value["user"].update({"account_role":"student","allowed_roles":["student"]})
                    value.update({"allowed_roles":["student"],"onboarding_status":"choose_mentor","collaboration_enabled":False})
                if key=="GET /dashboard": value.update({"role":"student","onboarding_status":"choose_mentor","collaboration_enabled":False,"counters":dict.fromkeys(value["counters"],0)})
                if key=="GET /client-config": value.update({"api_contract":"3.3","min_supported_build":1,"latest_build":1,"update_url":None})
                if key=="POST /internal/v1/runs/{id}/search": value["retrieval_mode"]="lexical"
                if key=="GET /agent-runs/{id}/events": value["next_seq"]=0
                if key=="POST /internal/v1/runs/{id}/fail": value["status"]="failed"
                if key==context_key:
                    value.update({"schema_version":2,"kind":"weekly_report","allowed_actions":["weekly_report.draft"],"existing_report_version":0,"limits":{"search_top_k":10,"max_proposals":20}})
                if key=="POST /internal/v1/runs/{id}/finalize": value["status"]="succeeded"
                if key=="POST /internal/v1/runs/{id}/claim": value["status"]="running"
                if key=="POST /papers": value["ingest_status"]="queued"
                if key=="POST /papers/{id}/reingest": value["ingest_status"]="queued"
                if method=="patch":
                    request_value=REQUEST_OVERRIDES.get(key,sample(body["application/json"]["schema"],bank=REQUEST_SCHEMAS))
                    for field,field_value in request_value.items():
                        if field in value and field!="expected_version": value[field]=field_value
                    value["version"]=request_value["expected_version"]+1
                    if path.startswith(("/api/v1/experiments","/api/v1/notes","/api/v1/weekly-reports")):
                        value.update({"revision":2,"current_revision":2,"status":"draft"})
                if key=="POST /stages/{id}/submit": value.update({"status":"submitted","version":2})
                if key=="POST /stages/{id}/review": value.update({"status":"accepted","version":3})
                if key=="POST /agent-runs/{id}/cancel": value.update({"status":"cancelled","version":2,"finished_at":"2026-10-02T09:30:00+08:00"})
                if key.endswith("/confirm"):
                    value.update({"status":"confirmed","version":2,"confirmed_at":"2026-10-02T09:30:00+08:00"})
                if key=="POST /weekly-reports/{id}/submit": value.update({"status":"submitted","version":2,"submitted_at":"2026-10-02T09:30:00+08:00"})
                if key=="POST /proposals/{id}/reject": value.update({"status":"rejected","version":2})
                if key=="POST /proposals/{id}/approve":
                    value["proposal"].update({"status":"applied","version":2,"action_type":"weekly_report.draft","payload":{},"base_versions":[]})
                    value["execution_receipt"]={"resource_type":"weekly_report","resource_ids":[UID],"status":"draft"}
                    value["proposal"]["execution_receipt"]=value["execution_receipt"]
                if key=="POST /tasks/{id}/transition": value.update({"status":"submitted","version":3})
                if key=="POST /weekly-reports/{id}/reviews":
                    value["review"].update({"report_revision":2,"decision":"changes_requested"})
                    value["report"].update({"status":"changes_requested","current_revision":2,"revision":2,"version":4,"submitted_at":"2026-10-02T09:30:00+08:00"})
                lines.extend(["成功响应形状示例（合成字段值，null/空数组按实际状态变化）：\n",dump({"code":0,"data":value,"message":"success"})])
    assert len(covered)==len(set(covered))==73
    lines.append(ENDING)
    lines.append((ROOT/"docs"/"agent_三端对接附录.md").read_text(encoding="utf-8"))
    document="\n".join(lines)
    document = "> 2026-10-06 契约3.3增补：新增运行历史与实验列表，运行详情兼容增加恢复字段；实验private对导师不可见。新增核心响应模型保留在运行时OpenAPI。注册角色与6–12字符密码沿用3.2实现。\n\n" + document
    document = document.replace("63 个公开接口", "65 个公开接口").replace("71 个接口", "73 个接口").replace("16 个接口", "17 个接口").replace("9 个接口", "10 个接口").replace("当前默认3.2", "当前默认3.3")
    for match in re.finditer(r"```json\n(.*?)\n```",document,re.S): json.loads(match.group(1))
    target=ROOT/"docs"/"研迹项目接口文档.md"
    target.write_text(document,encoding="utf-8")
    print(f"Written API manual: {len(covered)} operations; {len(document.splitlines())} lines; JSON examples validated")

if __name__=="__main__": main()
