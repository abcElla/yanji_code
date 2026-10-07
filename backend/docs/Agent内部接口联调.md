# Agent Worker 内部接口联调

> 2026-10-02 契约 3.2：公开注册可选择学生或导师账号，导师注册时自动建立实验室；学生注册后选择导师并提交申请。导师批准时建立实验室成员及师生关系；拒绝后可查看原因并重新申请。
>
> 所有 JSON 响应（含内部接口和健康检查）统一 Result<T>，顶层仅 code/data/message。成功 code=0、message="success"；失败 code=HTTP状态码×100（如 40100、40900、42200、50000），HTTP 状态码保持真实含义。错误 data 为 {error_code, retryable, details}，原字符串业务码保留在 data.error_code。请求追踪使用 X-Request-Id 响应头；支持游标的列表使用 data.next_cursor，末页为 null。文件下载成功仍返回二进制，失败返回 Result。前端和 Agent Worker 需要同步迁移旧 meta/error 解析；不再返回旧包装。


以下路径均以业务后端为服务端，只允许私有网络调用。Worker 使用 `.env` 中与后端一致的 `INTERNAL_SERVICE_KEY`，放在 `X-Service-Key` 请求头；不要把密钥放进 URL、移动 App 或日志。后端启动时缺少至少 32 字符的密钥，内部接口返回 503。

## 调用顺序

1. App 调用 `POST /api/v1/agent-runs`，得到 `run_id`。文件Worker默认仅处理文献；启用Agent需要 `python -m scripts.run_worker --only agent`。`AGENT_EXECUTION_MODE=internal`由Python调用模型，`external`通过 `AGENT_DISPATCH_URL` 向Java的 `/internal/v1/tasks` 投递，头 `X-Agent-Key` 使用 `AGENT_RECEIVER_KEY`。Java接收后按本节内部接口顺序处理；202后outbox保持待处理到Run终态，未认领和租约过期均可重投。
2. Worker 调用 `POST /internal/v1/runs/{id}/claim`，正文 `{"worker_id":"agent-worker-1"}`。成功返回 `attempt`、`lease_token`、`lease_expires_at`。若运行已结束，响应只包含终态；正在被有效租约处理时返回 409。
3. 此后所有内部调用带 `X-Service-Key` 和 `X-Run-Lease`。`GET context`、`POST search`、`GET sources` 另外带 `X-Run-Attempt: <attempt>`；其他写请求在 JSON 正文里传 `attempt`。
4. 每约 30 秒调用 `POST /heartbeat`，正文 `{"attempt":1}`。租约每次续到当前时间后 90 秒。租约过期后新 Worker 可重新 claim，旧 attempt 的回调返回 409。
5. 调用 `GET /context` 读取授权快照。后端从原run重新计算权限。确认实验与笔记已返回真实 `confirmed_at`（含时区或历史缺失时null）、`source_id` 和查询所得 `source_revision`；来源均在授权 `source_versions` 内。周报在数量限制之前按上海周一00:00至下周一00:00筛选，周期外记录来源也从快照移除。新建Run验收，旧快照不自动补齐。
6. 调用 `POST /search`，例如 `{"query":"研究方法","top_k":6}`；最多返回 10 个已授权切片。当前响应标记 `retrieval_mode=lexical`，表示基于已索引文本的词面匹配；统一 Embedding 查询适配器尚待接入。用 `GET /sources/{source_id}?revision=1` 回查引用内容和定位。
7. 用 `POST /events` 上报步骤，正文包含 `attempt`、`event_key`、`step`、`status`、可选 `message`。同一 attempt 与 event_key 重试时返回原 seq；改写内容返回 409。
8. 完成时 `POST /finalize`，正文包含 `attempt`、`result` 和 `proposal_drafts`。结果必须符合 `AgentResult` 结构；建议动作只允许当前 run 类型的白名单。后端验证引用属于当前快照，且来源、权限和业务基线仍有效，再在同一事务保存 run 结果和 pending 建议。相同 attempt 与正文重试返回原回执。
9. 失败时调用 `POST /fail`，正文如 `{"attempt":1,"code":"MODEL_TIMEOUT","message":"模型请求超时","retryable":true}`。后端保存失败状态；已取消、旧 attempt 或过期租约均不能覆盖 run 终态。

## 联调时重点检查

- `claim` 的 `lease_token` 只在响应中返回一次；数据库保存哈希。不要把它写入进度 message 或模型提示词。
- `context` 快照和每次检索都重新检查来源 ACL。来源撤销或版本变化会返回 409，Worker 应停止基于旧来源生成结果。
- `finalize` 接受建议草稿，不直接执行业务动作。App 用户稍后通过公开的 `POST /proposals/{id}/approve` 确认，后端再写任务或草稿。
- 后端 `/internal/v1/runs/...` 使用内部服务密钥；Java的 `/internal/v1/tasks` 使用单独的接收密钥，两端必须分别对齐。私网访问限制仍适用。记录确认会生成字段Chunk，公开和内部source可按record_field定位；旧记录可用 `python -m scripts.backfill_record_chunks --apply` 回填片段，不回填确认时间。向量查询仍待接入。
