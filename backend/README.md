# 研迹业务后端框架

> 2026-10-06 契约3.3：新增运行历史 `GET /agent-runs`、实验列表 `GET /experiments`，实验列表和详情同步按visibility授权，确认记录与检索保留实际来源版本。新增核心响应使用具体Result<T>模型。修复与实测交付见 [3.3增补与验收](docs/11-后端修复与小步改进交付-2026-10-06.md)。

推荐统一启动 API 和受管理消费者，避免只启动 API 导致 queued：

```powershell
./scripts/manage_backend.ps1 -Action start -PythonPath D:/work/conda-envs/yanji-backend/python.exe
./scripts/manage_backend.ps1 -Action status
# 改动代码或配置后
./scripts/manage_backend.ps1 -Action restart
python -m scripts.diagnose_background
```

此脚本启动文件Worker与按当前模式运行的AgentWorker，API默认监听0.0.0.0:8000；客户端使用实际IP。保留 `python -m scripts.run_worker --only files|agent|all` 手动入口，但不要与受管理Worker重复启动。MinIO需先运行，EasyTier连接与JavaAgent需保持可达。系统重启后需重新执行启动脚本，没有注册开机服务。

> 2026-10-02 契约 3.2：公开注册可选择学生或导师账号，导师注册时自动建立实验室；学生登录后选择导师并申请，导师批准后加入实验室并建立师生关系。拒绝后可查看原因并重新申请。
>
> 所有 JSON 响应（含内部接口和健康检查）统一 Result<T>，顶层仅 code/data/message。成功 code=0、message="success"；失败 code=HTTP状态码×100（如 40100、40900、42200、50000），HTTP 状态码保持真实含义。错误 data 为 {error_code, retryable, details}，原字符串业务码保留在 data.error_code。请求追踪使用 X-Request-Id 响应头；支持游标的列表使用 data.next_cursor，末页为 null。文件下载成功仍返回二进制，失败返回 Result。前端和 Agent Worker 需要同步迁移旧 meta/error 解析；不再返回旧包装。


根据上级目录的《01-总体技术方案》《02-接口与数据契约》《03-三人分工与验收计划》搭建。代码采用 `controller → service → mapper`：controller 负责 HTTP、参数和响应信封；service 负责身份权限、版本、状态及事务；mapper 负责 SQLAlchemy 查询和持久化。Agent 算法与模型调用不在本仓库范围。

完整接口手册见 [研迹项目接口文档](docs/研迹项目接口文档.md)，覆盖 65 个公开接口和 8 个 Agent 内部接口，包含当前权限、参数、JSON 示例、状态规则和已知联调限制。文档参考实际请求模型与业务代码生成；更新使用 `python -m scripts.export_apifox` 和 `python -m scripts.generate_api_documentation`。

## 已可运行的范围

- 身份与总览及导师申请接口均有实现：学生与导师自助注册、登录、退出/撤销会话、改密、`/me`、导师列表、申请与审批、客户端配置、工作总览、授权学生列表、站内通知列表和标记已读。密码使用 Argon2；token 仅存 SHA-256 哈希。种子脚本建立演示师生关系。
- 图片所示“阶段与任务”12 个接口已接入 `StageTaskService`：阶段提交与导师审阅保留独立记录；任务依赖落入关系表并检查环；状态流转按师生权限控制；列表和任务动态支持游标分页；提交操作使用幂等键。
- “文件与来源”9 个接口已接入 `FileSourceService`：上传文件后创建文献，独立文件 Worker 直接解析 PDF/DOCX，写入完整来源正文和检索切片；不需要安全扫描服务或 Docker。
- “AI与建议”9 个公开接口已接入 `AgentService`：运行进度轮询、取消、重试和建议查询；审批检查执行者、来源、业务版本与状态，在同一事务中完成白名单业务写入、执行回执和 outbox 事件。详细结构见 [`docs/代码结构.md`](docs/代码结构.md)。
- “Agent 内部接口”8 个已接入 `InternalAgentService`：服务身份校验、行锁认领、90 秒租约与心跳、授权上下文快照、来源及切片检索、幂等进度、结果与失败回调。当前检索对已有 `chunks` 执行权限过滤后的词面匹配，尚未接入统一 Embedding 查询适配器。
- “实验 笔记 周报”16 个接口已接入 `RecordService`：实验和笔记支持草稿、历史修订、确认及来源固化；周报支持列表、创建、修订、提交、导师审阅和反馈草稿。所有编辑操作执行 `expected_version` 冲突检查，草稿仅本人可见，确认记录和已提交周报按师生关系授权。
- Agent run 创建及 outbox 记录、公开运行生命周期和建议审批已实现。独立 Worker 消费 outbox，调用内部服务认领、读上下文、续租及回写结果。需要配置兼容 Chat Completions 的模型服务；未配置时 Run 会明确失败并返回 `MODEL_NOT_CONFIGURED`，不会伪造 AI 结果。
- 对任务状态流转、周报提交、创建与重试 run、建议审批提供幂等记录；响应仅在再次鉴权后重放。

`contracts/apifox-openapi.json` 是**完整的目标接口契约**，包含 71 个操作，当前均标记为 `implemented`。运行服务自己的 `/openapi.json` 可用于核对实际 FastAPI 路由。

身份与总览的路径为：`app/controller/api.py` 接收请求并包装统一信封，`app/service/auth.py` 处理注册、登录和会话，`app/service/mentor_applications.py` 处理导师申请与审批，`app/service/overview.py` 处理学生总览和通知，`app/mapper/repository.py` 执行数据库查询，`app/models.py` 定义表映射。`GET /dashboard` 的风险卡目前只包含确定性的任务逾期规则；AI 风险解释仍属于 Agent 联调范围。登录失败限速目前为单进程内存计数，生产多进程部署前应改为共享存储。

阶段与任务由 `app/controller/api.py` 路由调用 `app/service/stage_task.py`，后者通过 `app/mapper/repository.py` 读取和写入 `stages`、`stage_submissions`、`tasks`、`task_dependencies`、`task_events`。已有旧版 34 表 MySQL 库需运行 `python -m scripts.apply_stage_task_schema` 添加 `stage_submissions`；本机开发库已执行并验证，目前共 35 表。该迁移只创建缺少的表，不改写已有记录。

已有 MySQL 或 SQLite 开发库接入导师申请前，运行 `python -m scripts.apply_mentor_applications_schema` 添加 `users.account_role`、回填已有导师账号身份，并创建 `mentor_applications` 表。新建库的 `sql/001_yanji_mysql.sql` 已包含这些字段和表；旧版 `invitations` 表作为历史数据保留，公开接口已停用。

学生和导师统一存放在 `users`，由 `account_role=student/mentor` 区分，使用同一套登录认证。已有库再运行 `python -m scripts.apply_mentor_search_schema` 添加账号类型、状态和姓名的组合索引，脚本可重复执行，不改写账号数据；新建库已包含索引。导师搜索使用 `GET /api/v1/mentors?keyword=张&limit=20`，keyword也可为导师UUID的一部分，省略时列出全部；返回 mentors 和 next_cursor，末页游标为null。前端选中一行后使用该行 mentor_id 和 lab_id 发起申请。

注册请求可提交 `role=student` 或 `role=mentor`，省略时默认学生。导师注册自动创建“姓名的实验室”及导师成员关系，立即出现在 `GET /mentors` 列表中。账号、实验室及成员关系一起提交，注册失败整体回滚。学生注册可进入首页，但 `/me` 返回 `collaboration_enabled=false`；导师批准后才开启科研协作功能。已有 3.1 数据库无需新增字段，未执行过身份迁移的旧库仍需运行上述迁移。


## 本地启动

推荐使用 Conda 管理 Python 3.11 环境，并通过 `requirements.txt` 安装项目依赖。以下命令在 PowerShell 的 `backend` 目录执行：

```powershell
conda create -n yanji-backend python=3.11 pip -y
conda activate yanji-backend
python -m pip install -r requirements.txt
Copy-Item .env.example .env
python -m scripts.init_db
python -m uvicorn app.main:app --reload

python -m uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```

若 PowerShell 提示无法运行 `conda activate`，先执行 `conda init powershell`，关闭并重新打开终端，再激活环境。`python -m pip --version` 应显示当前 Conda 环境中的路径。安装依赖时需要可访问 Python 包索引；本机之前因网络限制未能完成安装。

需要演示账号时，在另一个已激活环境的终端设置 `DEMO_PASSWORD`（6～12 位），运行 `python -m scripts.seed_demo`。脚本创建 `demo_student` 和 `demo_mentor` 两个账号及师生关系。不要将真实密码写入仓库。

默认 SQLite 仅供本地框架验证。MySQL 8.0+/9.x 的完整建库脚本见 [`sql/001_yanji_mysql.sql`](sql/001_yanji_mysql.sql)。当前 `init_db.py` 只做开发库建表，**生产环境仍需 Alembic 迁移和部署配置**。不要把演示密码或真实数据写进仓库。

### 连接已有 MySQL 数据库

复制 `.env.example` 为 `.env`，在 `.env` 中填写以下字段：

```dotenv
MYSQL_HOST=127.0.0.1
MYSQL_PORT=3306
MYSQL_USER=你的MySQL用户名
MYSQL_PASSWORD=你的MySQL密码
MYSQL_DATABASE=yanji
STORAGE_ROOT=./private_files
INTERNAL_SERVICE_KEY=请填写至少32字符的随机密钥
```

只要 `MYSQL_USER` 非空，后端就使用 MySQL，覆盖 `DATABASE_URL` 的 SQLite 默认值。密码通过 SQLAlchemy `URL.create` 组合，不需要手动 URL 编码；`.env` 已被 `.gitignore` 排除，不要把密码发到聊天中。若密码含 `#` 或空格，建议在 `.env` 中用双引号包围。连接检查：

文件存储支持 `STORAGE_BACKEND=local|minio`，默认 local 兼容已有部署。local 使用 `STORAGE_ROOT`（缺省后端目录的 `private_files`）；minio 使用私有 bucket，数据库保存对象路径与文件摘要，不保存原始文件名。MinIO 配置、旧文件迁移与 EasyTier 联调见 [MinIO部署与虚拟局域网联调](docs/MinIO部署与虚拟局域网联调.md)。

### 启动异步 Worker

API 与文件 Worker 必须共享同一个数据库和存储配置：local 模式共享 `STORAGE_ROOT`，minio 模式共享 endpoint、bucket 和凭据。停止旧 Worker 后，对已有数据库运行一次迁移（可重复执行）：

```powershell
python -m scripts.apply_async_worker_schema
python -m scripts.run_worker --only files
```

迁移将旧文件的 `scan_status` 设为 `skipped`，结束旧扫描事件，为未完成文献补建解析任务，并恢复因等待扫描而失败的文献；真实解析失败的文献保留失败状态。来源正文使用 MySQL LONGTEXT，避免长文献正文截断导致尾部引用被拒绝。

流程为：上传文件 → POST /papers 创建 queued 文献 → 文件 Worker 提取 PDF/DOCX 正文 → 写入 Source、SourceRevision 和 Chunk → ready。上传接口保留类型、MIME、文件头和大小校验；解析前校验文件大小及 SHA-256，保留 PDF 300 页、DOCX document.xml 解压 20MiB、正文 100 万字符和 1000 切片限制。无可提取文本返回 `TEXT_EXTRACTION_EMPTY`，损坏文件返回 `PAPER_PARSE_FAILED`。保留 `scan_status` 作为兼容字段，`skipped` 表示未进行安全扫描，不代表扫描通过。前端应轮询文献 `ingest_status`，无需等待 `scan_status=passed`。

如需 AI，填写 `AGENT_MODEL_URL`（完整的兼容 Chat Completions 的 HTTPS 地址）、`AGENT_MODEL_NAME` 和 `AGENT_MODEL_KEY`。模型需输出符合内部 FinalizeIn 契约的 JSON；后端会继续校验引用、权限和建议基线。不配置模型时 Run 转为 `failed/MODEL_NOT_CONFIGURED`，可在配置完成后由发起者调用重试接口。当前没有模型服务时，AI 周报和研究问答不会生成结果。

千问 Plus 接入示例（北京地域，Key 必须属于同一地域）：

```dotenv
AGENT_MODEL_URL=https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions
AGENT_MODEL_NAME=qwen-plus
AGENT_MODEL_KEY=在本机填写密钥
```

新业务空间也可以用控制台提供的专属地址 `https://<WorkspaceId>.cn-beijing.maas.aliyuncs.com/compatible-mode/v1/chat/completions`；其他地域应使用对应服务地址。Worker 对 qwen-plus 启用 JSON 输出并关闭思考模式，密钥仅在后端 `.env` 中保存，无需另外配置系统环境变量。错误 `MODEL_AUTH_FAILED` 表示密钥或地域配置有问题；`MODEL_ACCESS_DENIED` 表示权限或额度问题；`MODEL_RATE_LIMITED` 表示请求限流。安全连通性检查执行 `python -m scripts.check_agent_model`，只发送合成测试上下文，不写业务库、不输出密钥。

直接启动时默认只运行文件解析（`--only files`）；`--only agent` 消费 AI 任务，显式 `--only all` 处理解析和 AI 两类任务。修改 `.env` 后重启 API 和 Worker，它们才会读取新配置。本次联调已经启动文件 Worker 和 external Agent Worker。

`INTERNAL_SERVICE_KEY` 用于 Agent Worker 的 `X-Service-Key` 请求头。本机 `.env` 已生成随机密钥；请通过本机安全方式交给 Agent Worker 的运行环境，不要提交仓库或写入 APK。除认领接口外，内部接口还需要认领返回的 `X-Run-Lease`；读取上下文、检索和来源接口另外需要 `X-Run-Attempt`。未配置足够长度的服务密钥时内部接口返回 503。部署反向代理必须阻断外部访问 `/internal/v1`，仅允许私有网络中的 Worker 调用。

Worker 调用顺序与请求示例见 [`docs/Agent内部接口联调.md`](docs/Agent内部接口联调.md)。

### 独立 Java Agent 对接

后端支持 `AGENT_EXECUTION_MODE=external`，将 `agent_run.requested` 投递给 `AGENT_DISPATCH_URL`（完整的 `/internal/v1/tasks` 地址），使用 `AGENT_RECEIVER_KEY` 作为 `X-Agent-Key`。该值必须等于 Java 的 `agent.receiver-key`；Java 的 `agent.backend.service-key` 则使用后端的 `INTERNAL_SERVICE_KEY`。两种凭证分别用于两个调用方向。本次联调已启用 external，目标为 `http://192.168.8.222:8091/internal/v1/tasks`，Java回调后端地址为 `http://192.168.8.230:8000`；源码不在本工作区。Java访问当前后端须使用HTTP/1.1，监听地址使用其实际私网地址。

配置 external 后运行 `python -m scripts.run_worker --only agent`；文件 Worker 保持 `--only files`。external 模式不会执行 Python 模型调用。202只表示Java接收任务，outbox保持待处理直至Run终态；未认领、租约过期、接收过载或网络中断均可恢复。永久鉴权错误会写入Run.error，修正配置后由发起者retry。

context已为确认实验与笔记补充 `confirmed_at/source_id/source_revision`，周报按上海时间周一边界筛选；新确认记录自动创建可检索字段片段，公开和内部来源均支持record_field定位。历史片段回填先执行 `python -m scripts.backfill_record_chunks`预览，再执行 `python -m scripts.backfill_record_chunks --apply`；不会回填缺失的历史确认时间。完整配置及边界见接口手册第13.5～13.6节。

### Windows后台运行与检查

在后端目录激活Python环境后执行：

```powershell
./scripts/manage_workers.ps1 -Action start
./scripts/manage_workers.ps1 -Action status
./scripts/manage_workers.ps1 -Action stop
```

也可给 `start` 加 `-PythonPath 'D:/work/conda-envs/yanji-backend/python.exe'`。管理进程隐藏启动，分别运行文件和Agent消费者，退出的子Worker会自动重启，并用OS锁防止重复管理进程。启动会幂等创建 `worker_heartbeats`；单独迁移可运行 `python -m scripts.apply_worker_health_schema`。启动前应停止另行运行的旧消费者；机器重启后须重新执行start，该脚本不注册系统服务。

`.env` 与相对存储路径固定从后端目录解析，管理进程的工作目录也固定在此。Worker日志保存在 `logs/files-worker.log`、`logs/agent-worker.log`，管理日志为 `logs/worker-supervisor.log`，启动错误为 `logs/*-worker-bootstrap.log`，状态为 `runtime/workers.json`。状态文件是最近一次快照；运维应结合健康接口确认消费者仍在运行。

`GET /health/ready` 检查数据库、两类消费者心跳、待处理数量和最早任务年龄。正常200，消费者缺失或积压503 `BACKGROUND_NOT_READY`，指标放在 `data.details`；数据库或心跳表不可用503 `READINESS_UNAVAILABLE`。默认心跳5秒、60秒过期、积压阈值300秒，可通过 `.env.example` 中对应参数调整。心跳说明消费者进程活跃；持续处理中但超过阈值的任务也会提示积压。

Run详情新增 `queue`，queued时有 `waiting_seconds/delayed/message`，其他状态为null；前端可显示排队原因。分发暂时失败追加 `dispatch_retry`，接收成功追加 `awaiting_agent`，便于区分等待消费者、重试投递和等待认领。

2026-10-05复测：原queued样本文献已ready，原queued Run已succeeded；新PDF/DOCX上传均ready且正文核对通过，新导读Run自动认领并回写succeeded。Java返回的业务outcome是 `insufficient_evidence`，未生成建议，未据此宣称模型导读质量或建议应用验收通过。证据见 [`docs/异步链路修复验证-2026-10-05.json`](docs/异步链路修复验证-2026-10-05.json)。可显式运行 `python -m scripts.verify_async_integration --run` 重新验证；该命令会创建合成师生账号、文献和Run，并在有可审批建议时尝试应用，不能当作只读检查。

```powershell
conda activate yanji-backend
python -m scripts.check_db
```

预期输出 `MySQL connection OK: database=yanji, tables=35`（如果你的建表版本不同，表数可能不同）。检查通过后运行 `python -m scripts.seed_demo` 创建演示师生账号（需先设置 `DEMO_PASSWORD`），再运行 `python -m uvicorn app.main:app --reload`。**已有 MySQL 表时不必运行 `python -m scripts.init_db`**；该命令适合空开发库初始化。

本机 MySQL 客户端可通过安全登录路径执行脚本（首次配置时密码输入不会显示）：

```powershell
mysql_config_editor set --login-path=yanji_admin --host=localhost --user=root --password
mysql --login-path=yanji_admin --default-character-set=utf8mb4 --execute="source sql/001_yanji_mysql.sql"
mysql --login-path=yanji_admin -N --execute="SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='yanji'"
```

如使用其他有 `CREATE DATABASE`、`CREATE TABLE` 权限的账号，将 `root` 替换为该用户名。脚本用 `IF NOT EXISTS`，不会删除现有数据；若已有同名旧表，需先核对结构再迁移，不能把二次执行当作结构升级。

打开 `http://127.0.0.1:8000/docs` 查看实际路由，`/health/live` 查看进程存活。先用 `demo_student` 与 `demo_mentor` 登录，`GET /me` 获取 ID；任务与阶段中 `student_id` 使用实际 UUID。写请求按契约加 `Authorization: Bearer <token>`、`Idempotency-Key`（相应接口）、`X-Client-Platform: android`、`X-App-Version` 和 `X-App-Build`。

## 时间约定与第二轮联调

数据库DATETIME统一存UTC，ORM写入前将带时区时间转换为UTC，读取后返回带UTC时区的datetime；MySQL应用连接也设为 `+00:00`。HTTP时间输出RFC3339（当前统一 `+00:00`）；前端按本地时区显示。日期字段如 `week_start` 保留YYYY-MM-DD。外部截止时间和建议到期时间必须带时区；截止日期输入仍按上海当天23:59:59转换。`UTCDateTime` 接受无时区值仅用于既有内部UTC存储路径，不能借此接受外部无时区datetime。

内部context任务/阶段due_at复用UTC序列化。旧快照只在返回时规范已知时间字段，保留数据库原快照、输入和引用；历史演示时间修正后必须新建Run，旧快照不会按当前任务重新计算。公开任务和dashboard统一使用逾期判定：已提交submitted、已完成completed及未来截止任务不标逾期。

`sql/005_frontend_demo_data.sql` 已使用 `UTC_TIMESTAMP()`，不依赖执行者的会话时区。已有演示数据修正脚本：

```powershell
python -m scripts.repair_demo_times
python -m scripts.repair_demo_times --apply
```

该脚本仅处理005指定的三个演示账号与固定资源标记，并要求UUIDv1生成时间与SQL日期偏移能证明原值多出8小时；不匹配、用户改过的时间和UUIDv4记录均不修正。修正截止时间时增加version，使旧建议基线失效；重复执行不重复平移。2026-10-05已修正72个演示时间字段，变更清单见 `docs/演示时间修正-2026-10-05.json`。这份清单中的before_storage是旧ORM按UTC解释的存储数字，并不表示原SQL使用UTC；脚本的双重证据确认它实际来自北京时间。

阶段规则配置可以使用 `python -m scripts.seed_stage_rule_qa --student-id <UUID> --mentor-id <UUID> --lab-id <UUID>` 预览，再加 `--apply` 提交。它验证有效师生关系，创建一个明确标注仅测试的新阶段、规则集、规则来源及字段片段；固定ID保证幂等，不替换既有阶段规则。当前第二轮学生的测试阶段是 `8b21f499-4ee6-5fa7-bf94-989110ab9156`，规则来源为 `3c618d87-727e-5d48-82c1-c6b2f1eb677c`。

文件Worker运行时可再加 `--with-materials`，上传自生成的合成DOCX，创建并确认关联该阶段任务的阅读笔记及合成实验参数；文献通过实际解析流程生成来源。脚本不创建Agent Run，不会将现有师生上下文发给Java。所有资料明确标注仅测试，合成参考答案不表示真实实验结果。第二轮测试阶段已补齐这些资料；文献ID为 `871a6318-c9cf-47e9-b56d-f098e949e697`。

隔离测试：`python -m pytest -q tests/test_time_contract.py`。真实链路验证可显式执行 `python -m scripts.verify_time_integration --run`：会新建隔离实验室、合成师生和任务，只将合成上下文交给Java，验证后删除临时会话，MySQL等价时间测试建议会回滚；自动生成的结果/建议保留，供核查。不要把此命令当作只读检查。76项测试已通过，包含Z/+00:00/+08:00等价输入、数据库往返、原始HTTP JSON、旧快照和规则数据。

## Apifox 导入说明

在 Apifox 选择“导入 → OpenAPI/Swagger → 文件”，选择 [`contracts/apifox-openapi.json`](contracts/apifox-openapi.json)。导入后创建本地环境，服务地址为 `http://127.0.0.1:8000`；Android 真机需改为可访问的 HTTPS 地址。登录后在环境变量中设置 Bearer token。目标契约同时包含 `/internal/v1`，这组接口仅供 Agent Worker 在私有网络调用，不能经公网反向代理公开。

修改 `02-接口与数据契约.md` 后运行 `python scripts/export_apifox.py` 重新生成目标契约；修改已实现路由后同步审查 `implemented` 列表，避免状态失真。

## 当前缺口与联调顺序

优先补：Alembic 迁移与 MySQL 集成验证、登录限速、完整并发幂等事务；实际模型服务部署联调，以及统一 Embedding 查询适配器。现有基础实现是开发骨架，未完成安全验收，不应直接面向公网部署。

环境中无 FastAPI 依赖且网络安装受限时，可执行 `python -m compileall -q app scripts` 和 `python scripts/export_apifox.py` 做静态语法与契约生成检查；HTTP 端到端验证仍需安装依赖。

身份与总览接口的隔离测试使用 SQLite，不读写 MySQL 业务库：`python -m pytest -q tests/test_identity_overview.py`。
阶段与任务的隔离测试同样不读写 MySQL：`python -m pytest -q tests/test_stage_task.py`。
AI与建议的隔离测试：`python -m pytest -q tests/test_agent_proposals.py`。
Agent 内部接口的隔离测试：`python -m pytest -q tests/test_internal_agent.py`。
实验、笔记与周报的隔离测试：`python -m pytest -q tests/test_records.py`。
