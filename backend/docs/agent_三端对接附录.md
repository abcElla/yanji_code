## 13. Agent 端与前后端对接（独立 Java Agent 联调）

本节是给独立 Agent 开发者的接入说明，接口字段以第 8、9 节为准。根据《后端联调待办-三个问题》，Java Agent 已在对方工程实现；源码和部署不在当前工作区。后端现支持外部分发，并提供确认记录的时间、来源映射及字段检索。当前已完成后端隔离测试，**真实 Java 服务及 App 的三端联调仍待验收**。后端 `/internal/v1/runs/...` 的服务端是业务后端，Agent 是调用方；App 使用公开 API。

### 13.1 三端职责与接口边界

| 调用方 → 服务端 | 触发/用途 | 接口 | 凭证与结果 |
| --- | --- | --- | --- |
| App → 业务后端 | 发起 AI 任务 | `POST /api/v1/agent-runs` | App Bearer、`Idempotency-Key`；HTTP 202，取 `data.run_id` |
| 后端 → Java Agent | 通知待处理任务 | outbox `agent_run.requested` → `POST <AGENT_DISPATCH_URL>`，目标路径 `/internal/v1/tasks` | `X-Agent-Key` 使用 `AGENT_RECEIVER_KEY`；HTTP 202仅表示接收，outbox持续跟踪到Run终态 |
| Agent → 业务后端 | 认领、读上下文、检索、回写 | `POST /internal/v1/runs/{id}/claim` 等第 9 节接口 | `X-Service-Key`；认领后使用租约和 attempt |
| App → 业务后端 | 查看进度和结果 | `GET /api/v1/agent-runs/{id}`、`GET /api/v1/agent-runs/{id}/events` | App Bearer；读取 `data.status/result/error` 与事件 |
| App → 业务后端 | 人工确认建议 | `GET /api/v1/proposals`、`GET /api/v1/proposals/{id}`、`POST /api/v1/proposals/{id}/approve` 或 `/reject` | 按动作权限、版本和幂等要求处理；Agent 不能代用户审批 |

所有 JSON 响应均为 `{"code":0,"data":{...},"message":"success"}`；失败以真实 HTTP 状态和 `data.error_code` 判断，见 1.4。前端只保存自身 Bearer；`X-Service-Key`、`lease_token` 和模型密钥只能保存在服务端环境。部署时仅私网开放 `/internal/v1`。

### 13.2 任务交接与端到端时序

1. App 按第 8.0 节构造 `kind`、`subject`、`input`，发起 Run。同一次请求超时重试必须使用相同 `Idempotency-Key` 和正文；拿到 `run_id` 后进入进度页。
2. 后端创建 `queued` Run，并在同一事务写入 `agent_run.requested` outbox。启用 `AGENT_EXECUTION_MODE=external` 后，`python -m scripts.run_worker --only agent` 消费事件并向 Java 接收接口投递 `schema_version=1/run_id/event_id`。接收返回202后保留该outbox；queued未认领时定时重投，running有效租约期间只等待，租约过期后重投，终态才标记事件完成。外部模式不会调用Python模型；文件Worker继续只处理解析。App不向Java传递内部服务密钥或完整业务上下文。
3. Agent 调用 `POST /internal/v1/runs/{run_id}/claim`，正文 `{"worker_id":"agent-worker-01"}`，带 `X-Service-Key`。当 `data.status=running` 时保存 `data.attempt`、`data.lease_token`、`data.lease_expires_at`。终态认领不会返回租约；有效租约已被占用时是 HTTP 409 `RUN_BUSY`。
4. Agent 后续请求统一带 `X-Service-Key` 和 `X-Run-Lease: <lease_token>`。读取 `GET .../context`、`POST .../search`、`GET .../sources/{source_id}` 还需 `X-Run-Attempt: <attempt>`；`heartbeat`、`events`、`finalize`、`fail` 则在 JSON 正文传 `attempt`。先获取 context 的 `schema_version`、`snapshot_id`、`allowed_actions`、`business_versions`、`source_versions`、`limits`，只用该快照允许的对象和动作。
5. Agent 需要证据时用 `POST .../search`（`query` 1～500 字，`top_k` 1～10），读取 `data.chunks` 的 `source_id/source_revision/chunk_id/locator/text`。当前 `retrieval_mode=lexical`。引用前可用 `GET .../sources/{source_id}?revision=N` 回查；`locator` 查询参数若使用，须 URL 编码后的 JSON 对象字符串。不可自行生成未检索到的来源 ID、版本或引文。
6. 长任务约每 30 秒调用 `POST .../heartbeat`，服务端将租约续至当前时间后 90 秒。阶段进度用 `POST .../events` 上报，`event_key` 在同一次 attempt 内唯一；相同键与相同内容可安全重试。不要把服务密钥、租约或模型提示词写进 `message`。
7. 正常结束调用 `POST .../finalize`，提交 `result` 和至多 20 个 `proposal_drafts`；不能完成时调用 `POST .../fail`。`finalize` 只生成 `pending` 建议，不执行任务、周报、阅读笔记等业务写入。App 查看成功 Run 的 `data.result`、`data.proposal_ids`，再由有权限的用户审批。`outcome=insufficient_evidence` 或 `needs_input` 时 `proposal_drafts` 必须为空。
8. App 轮询进度接口时把返回的 `data.next_seq` **原样**作为下次 `after_seq`，不要加 1；Run 终态为 `succeeded/failed/cancelled` 时停止轮询。`succeeded` 还须检查 `result.outcome`，不等于一定有可采纳建议。失败或取消的 Run 由原发起人用 `POST /api/v1/agent-runs/{id}/retry` 创建新 Run，使用新的 `run_id` 跟踪。

### 13.3 最小联调报文

以下 UUID、密钥和租约都是占位值。示例以研究问答为例，演示无需 Proposal 的完整回写；请求头写在 HTTP 示例中，响应只展示 `data` 中关键字段。公开发起请求需另带 App Bearer、客户端版本头及 `Idempotency-Key`。

```http
POST /api/v1/agent-runs
Authorization: Bearer <app_access_token>
Idempotency-Key: <request_uuid>
Content-Type: application/json

{"kind":"research_qa","subject":{"student_id":"10000000-0000-4000-8000-000000000001"},"input":{"question":"本周实验有哪些结论？"}}
```

后端返回 HTTP 202，`data.run_id` 为本次任务 ID。Agent 获得该 ID 后：

```http
POST /internal/v1/runs/{run_id}/claim
X-Service-Key: <internal_service_key>
Content-Type: application/json

{"worker_id":"agent-worker-01"}
```

认领响应的 `data` 含 `attempt: 1`、`lease_token` 和 `status: "running"`。随后：

```http
GET /internal/v1/runs/{run_id}/context
X-Service-Key: <internal_service_key>
X-Run-Lease: <lease_token>
X-Run-Attempt: 1
```

若没有足够的已确认记录，仍可正常完成并明确说明资料不足：

```http
POST /internal/v1/runs/{run_id}/finalize
X-Service-Key: <internal_service_key>
X-Run-Lease: <lease_token>
Content-Type: application/json

{"attempt":1,"result":{"outcome":"insufficient_evidence","summary":"本周已确认记录不足，暂无法归纳结论。","claims":[],"missing_inputs":["本周已确认的实验记录"],"limitations":["没有可核验的实验结果"]},"proposal_drafts":[]}
```

后端返回 `data.status="succeeded"`、`data.proposal_ids=[]`。App 读取 `GET /api/v1/agent-runs/{run_id}` 展示 `result.summary` 与 `missing_inputs`。如生成建议草稿，完整 `ProposalDraft` 字段、动作白名单和审批请求见 3.23、8.0、8.6～8.9、9.7；`base_versions` 必须来自 context 的业务基线，`source_refs` 必须对应有效来源。

### 13.4 异常、重试与验收边界

| 情况 | Agent/App 处理 |
| --- | --- |
| `401 SERVICE_UNAUTHORIZED` / `503 SERVICE_NOT_CONFIGURED` | 检查后端和 Agent 的服务密钥配置，不改用 App Bearer 调内部接口。 |
| `409 RUN_BUSY` | 当前 Run 正由有效租约处理；不要并行生成和回写。 |
| `409 LEASE_INVALID` / `LEASE_EXPIRED` | 停止旧 attempt 的处理；按分发器策略重新认领，不能用旧租约继续写。 |
| `403 SCOPE_REVOKED` / `409 SOURCE_STALE`、`CONTEXT_STALE` | 停止使用旧快照或来源，不能绕开 ACL；租约仍有效时用 `fail` 写回原因，前端读取失败状态后由发起人重试。 |
| 模型超时或不可用 | Agent 用 `fail` 提交稳定的 `code`、用户可读 `message` 和 `retryable`；前端读 Run 的 `error`，不把 HTTP 请求超时当作模型失败。 |
| `finalize` 或 `fail` 回执丢失 | 原 attempt、原租约、**完全相同正文**重发；后端按回调幂等规则返回原回执。 |
| App 审批返回 409 | 重新读取建议详情及当前版本、状态和基线，再由用户决定是否继续；不能静默覆盖。 |

独立 Agent 的接入验收至少覆盖：创建后能拿到 `run_id` 并认领；context 与 search 仅含授权数据；进度对 App 可见；成功结果和建议可读且建议仍需人工审批；失败可见并可用新 Run 重试；租约过期、来源撤销和取消后旧 Agent 不能回写。当前内置 Worker 可用于验证后端流程，但不能替代独立 Agent 的任务分发与部署联调。

### 13.5 外部分发配置与恢复

后端 `.env` 中配置以下项。实际接收密钥必须与Java的 `agent.receiver-key` 相同，不能用后端内部服务密钥替代：

```dotenv
AGENT_EXECUTION_MODE=external
AGENT_DISPATCH_URL=http://192.168.8.222:8091/internal/v1/tasks
AGENT_RECEIVER_KEY=<与Java接收密钥一致的随机值，至少32字符>
AGENT_DISPATCH_TIMEOUT_SECONDS=10
AGENT_DISPATCH_RETRY_SECONDS=30
```

停止旧的Agent消费者后，重启API和Agent Worker读取配置。本次联调Java地址为 `192.168.8.222:8091`，后端地址为 `http://192.168.8.230:8000`；Java的 `server.address` 绑定其私网地址 `192.168.8.222`。其他环境须替换为实际地址。本工作区已生成包含真实服务密钥的 `application-local.yml`，用于私下交给Java负责人；不能放入共享接口文档或公开仓库。其模型密钥通过 `QWEN_API_KEY` 环境变量提供。

Java回调后端时须使用HTTP/1.1。本次环境的HTTP/2尝试曾得到非JSON 400，不能将它误判为服务密钥错误。使用JDK HttpClient时在实际客户端构造处设置 `HttpClient.newBuilder().version(HttpClient.Version.HTTP_1_1).build()`；其他客户端按其真实配置设置协议，不能仅添加一个Java代码未读取的YAML字段。

投递格式：

```json
{"schema_version":1,"run_id":"10000000-0000-4000-8000-000000000001","event_id":"10000000-0000-4000-8000-000000000002"}
```

连接错误、超时、429和5xx按最多300秒退避持续重试，不因重试次数达到旧Worker上限而丢弃任务。401/403或错误地址等永久错误写为可见的failed Run，修正配置后由原发起人公开retry创建新Run。分发过程不会跨HTTP请求锁住Run；回写分发错误时重新锁定并读取最新状态，已取消、已结束或已被有效租约处理的Run不会被覆盖。进程在投递过程中退出，outbox锁到期后可再次消费。

### 13.6 周报确认记录与来源

context的 `confirmed_experiments[]` 和 `confirmed_notes[]` 保留原字段，并包含：

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| confirmed_at | RFC3339含时区字符串或null | 读取对应内容版本已保存的真实确认时间；历史缺失保留null，由Agent提示补充资料 |
| source_id | UUID字符串 | 当前允许访问、未撤销且存在实际来源版本的记录来源 |
| source_revision | 正整数 | 查询实际来源版本，不由Agent推测业务revision |

weekly_report按上海周一00:00到下周一00:00左闭右开筛选已保存的确认时间；查询在数量限制之前筛选。本周期外的实验/笔记来源也不会进入该周报快照的 `source_versions`。缺失确认时间的历史记录保留null，不用当前时间回填。记录来源被撤销或不可访问时不返回其正文和映射。快照内每条返回记录的来源都包含在 `source_versions` 中。

新确认的实验和笔记会生成按字段定位的Chunk；`search`返回对应 `record_field` locator，内部source和公开source可按真实快照字段打开。现有历史来源使用 `python -m scripts.backfill_record_chunks` 预览，检查后用 `--apply`提交；重复执行不会重复生成片段，且不会修改原确认时间或来源正文。旧Run的快照不会自动升级，验收应新建Run。当前仅支持当前确认版本参与新周报生成，不承诺重建已经被重新确认版本替代的历史周报输入。

### 13.7 后台运行与排队提示

Windows下使用 `scripts/manage_workers.ps1 -Action start` 同时启动文件Worker和Agent Worker，`status`查看进程状态，`stop`停止本脚本管理的进程。启动前激活后端Python环境；也可用 `-PythonPath` 显式指定解释器。管理进程会创建心跳表、阻止重复启动并重启退出的子Worker；机器重启后仍须重新启动，不提供系统服务自启动。启动、停止独立Worker前避免与这组消费者重复运行。

`.env` 和相对 `STORAGE_ROOT` 固定从后端目录读取；管理进程也固定工作目录，避免不同启动目录读取不同配置。部署已有库可单独运行 `python -m scripts.apply_worker_health_schema`，仅幂等创建 `worker_heartbeats`，不改业务记录。

`GET /agent-runs/{id}` 在queued时新增 `queue={waiting_seconds,delayed,message}`，其他状态为null。前端可展示 `queue.message` 并保留事件轮询；暂时投递失败写 `dispatch_retry` 事件，Java接收后写 `awaiting_agent` 事件，相同步骤重复重试不刷屏。最终仍以Run状态为准，202接收不等于任务完成。

`GET /health/ready` 供运维检查两个消费者及积压，正常200，异常503；`/health/live` 仅说明API存活。运行日志见 `logs/files-worker.log`、`logs/agent-worker.log`、`logs/worker-supervisor.log`；管理进程状态见 `runtime/workers.json`。运维指标、日志和状态文件均不包含服务密钥。

### 13.8 时间与规则验收（第二轮修复）

数据库按UTC存储，所有响应datetime按带时区RFC3339输出；当前输出 `+00:00`。内部 `tasks[].due_at`、`stage.due_at` 与公开接口解析后须为相同Instant；Run起止时间、事件时间、建议到期和租约截止时间同样带时区。建议 `expires_at` 的Z/+00:00/+08:00输入写库前统一转UTC，保持原有效期。`week_start`等日期字段保持YYYY-MM-DD，不附加时区。

旧context快照返回时只规范已知日期字段，不递归猜测input、正文或任意JSON字符串的时区，不修改已保存快照。历史演示数据存在北京时间存储的例外，已依据005脚本和UUIDv1时间限定修正；旧快照保留当时输入，修正后用新Run验收。公开任务与dashboard排除submitted/completed的逾期提示；Agent确定性规则仍须按自己的同一状态约定验收。

规则验收使用 `scripts.seed_stage_rule_qa`：预览后加 `--apply` 创建仅测试的新阶段、规则集、授权rule来源和record_field片段。创建时校验有效师生关系，不把测试要求写成真实导师规则。以新阶段ID发起stage_plan，检查 `stage_rules/stage_rule_revision/source_versions` 并通过内部search/source回查规则。脚本幂等，不要求新增规则管理接口。

文件Worker启动后加 `--with-materials` 可补齐合成DOCX、关联任务的确认笔记和合成实验参数；资料只用于联调，不把合成理论答案标为真实实验结果。脚本仅准备数据，不自动创建Agent Run。stage_plan仍可因具体输入或引用不足返回needs_input，不能把规则存在等同于完整业务验收。
