# 研迹 Java 后端

现有 `../backend` 的独立 Java 实现，使用 Java 17、Spring Boot 3.5.16、Maven、Spring JDBC。不调用旧 Python 后端 API。混合 RAG 可连接独立的本地 CPU Embedding 服务，该服务的 Python 环境和模型单独安装在 `D:\work\yanji-rag`。保留契约 3.3 的 65 个公开接口、8 个 Agent 内部接口和 2 个健康接口。

## 启动

本机沿用已有 MySQL 和 `D:\work\minio`，Java 通过 IDEA 启动。先执行：

```powershell
cd D:\work\中兴杯\backend-java
.\scripts\start-dependencies.ps1
```

此脚本启动或检查 MySQL、MinIO、Redis 与 Embedding，不启动 Java。复用 Windows 服务 `MySQL` 以及 MinIO 原有的 `data`、`credentials.json`。Redis 位于 `D:\work\redis`，Embedding 环境、模型和下载缓存位于 `D:\work\yanji-rag`。Redis 和 Embedding 仅监听本机。依赖已启动时可重复执行，或用 `-CheckOnly` 仅检查状态。若 MySQL 停止且 Windows 拒绝启动服务，再以管理员身份执行。

本机已安装新依赖；其他机器首次运行先执行 `./scripts/install-rag-dependencies.ps1 -PythonPath <Python3.11+的路径>`。首次 Embedding 启动需要下载模型，日志位于 `D:\work\yanji-rag\embedding-error.log`。Redis 缓存不持久化，最大 64MB；数据库 outbox、幂等记录和租约仍是事务内的事实来源。

IDEA 打开本目录的 `pom.xml`，使用 JDK 17，选择共享运行配置 **研迹 Java - MySQL + MinIO**。该配置启动 `cn.yanji.BackendApplication`，参数为 `--spring.profiles.active=mysql,local`，工作目录为 `D:\work\中兴杯\backend-java`。已生成的私有 `config/application-local.yml` 沿用现有数据库和 MinIO 连接信息，并已被 Git 忽略。不要用示例文件覆盖它。

Java 默认端口 `8000`，MinIO API `9000`，管理控制台 `http://127.0.0.1:9001`。启动 Java 前停止原后端消费者，避免同时处理同一队列。

以下是独立 H2 开发模式及命令行启动方式：

在 PowerShell 中执行：

```powershell
Set-Location 'D:\work\中兴杯\backend-java'
./scripts/start.ps1 -Build
```

默认监听 `8000`。默认使用独立的 `data/yanji.mv.db` H2 文件库，启动时创建 35 张表，文件保存到本工程的 `private_files`。已有 Python 数据库不受影响。API 和两个后台消费者一起启动。退出使用 Ctrl+C。

- `http://127.0.0.1:8000/health/live`：进程存活。
- `http://127.0.0.1:8000/health/ready`：数据库、文件/Agent 消费者心跳和队列积压。
- `http://127.0.0.1:8000/openapi.json`：完整契约，可导入 Apifox。
- `http://127.0.0.1:8000/docs`：本地接口说明入口。

直接构建和启动：

```powershell
mvn '-Dmaven.repo.local=D:/work/中兴杯/backend-java/.m2' clean verify
java -jar target/backend-java-1.0.0.jar
```

构建缓存放在本工程 `.m2`，避免本机 Maven 全局仓库写权限问题。首次构建需下载 Maven 依赖。

## 接入已有 MySQL

设置 `MYSQL_HOST`、`MYSQL_PORT`、`MYSQL_DATABASE`、`MYSQL_USER`、`MYSQL_PASSWORD` 环境变量。密码通过当前终端或私有本地配置提供，不要提交到源码中。

```powershell
if (-not (Test-Path config/application-local.yml)) {
    Copy-Item config/application-local.example.yml config/application-local.yml
}
# 在本地配置中核对端口、存储位置和 Agent 地址。
./scripts/start.ps1 -Profiles 'mysql,local'
```

MySQL profile 不会自动建表或修改结构，连接时统一使用 UTC。沿用当前 Python 后端的表名、字段、UUID、JSON 列、会话 token 的 SHA-256 和 Argon2id 密码哈希。已有上传文件需配置相同的 `storage-root` 或同一 MinIO bucket。

空 MySQL 数据库可先执行 `sql/000_current_schema_mysql.sql`。这是当前 35 张表的完整建表脚本，执行前自行选择目标数据库。该脚本的 `CREATE TABLE IF NOT EXISTS` **不升级旧表**。`sql/001` 至 `005` 是原项目历史脚本，其中 `005` 是演示数据脚本，不作为自动启动迁移。

切换现有环境前，先备份数据库，并确认原后端已完成阶段提交、导师申请、检索索引、异步 outbox 和 Worker 心跳相关升级。停止旧 API 与消费者后再启动 Java 消费者，避免两种实现同时处理同一队列。若安卓端及独立 Agent 原来连接 `8000`，切换后可以使用 `-Port 8000`，或同步修改其后端地址。

旧 `backend/.env` 不会被 Java 自动读取。本机已通过 `tools/configure_local_services.py` 将连接配置迁入被 Git 忽略的私有本地文件；其他机器可使用环境变量或自行填写私有配置。该迁移工具仅用于配置迁移。

## 存储和 Agent 配置

| 用途 | 环境变量 |
| --- | --- |
| HTTP | `SERVER_PORT` |
| 自定义 JDBC | `JDBC_URL`、`JDBC_USER`、`JDBC_PASSWORD`、`JDBC_INIT_SQL`、`DB_INIT_MODE` |
| MySQL profile | `MYSQL_HOST`、`MYSQL_PORT`、`MYSQL_DATABASE`、`MYSQL_USER`、`MYSQL_PASSWORD` |
| 文件 | `STORAGE_BACKEND=local\|minio`、`STORAGE_ROOT` |
| MinIO | `MINIO_ENDPOINT`（完整 http/https URL）、`MINIO_ACCESS_KEY`、`MINIO_SECRET_KEY`、`MINIO_BUCKET` |
| RAG | `RETRIEVAL_MODE=lexical\|hybrid`、`EMBEDDING_URL`、`EMBEDDING_MODEL`、`EMBEDDING_VERSION`、`EMBEDDING_KEY`（本地不需要） |
| Redis | `REDIS_ENABLED=true\|false`、`REDIS_HOST`、`REDIS_PORT`、`REDIS_PASSWORD`、`REDIS_DATABASE`、`REDIS_CACHE_TTL_SECONDS` |
| 内部服务身份 | `INTERNAL_SERVICE_KEY`，至少 32 字符 |
| 独立 Agent | `AGENT_EXECUTION_MODE=external`、`AGENT_DISPATCH_URL`（完整 `/internal/v1/tasks` 地址）、`AGENT_RECEIVER_KEY`，至少 32 字符 |
| 内置模型消费者 | `AGENT_EXECUTION_MODE=internal`、`AGENT_MODEL_URL`（完整 HTTPS Chat Completions 地址）、`AGENT_MODEL_NAME`、`AGENT_MODEL_KEY` |
| 运维 | `WORKERS_ENABLED=true\|false`、`SESSION_DAYS` |

默认 `external`，与现有独立 Java Agent 接法一致。外部 Agent 接收 `schema_version/run_id/event_id`，然后用 `X-Service-Key` 和认领返回的租约回调本后端。Java HTTP 客户端强制 HTTP/1.1，不跟随重定向。

没有配置 Agent 接收地址时，运行会明确失败并记录错误，不会伪造结果。`internal` 模式提供 Chat Completions 调用和严格结果校验，但当前内置提示词只要求输出结论，默认不生成建议；原有独立 Agent 可继续通过 `finalize` 提交五类建议。

MinIO 模式需要已有私有 bucket。Java 版本不会自动创建或修改 bucket 策略。内部 API 部署时应仅向可信 Worker 网络开放。

本机私有配置启用 `hybrid` 和 Redis。后台按批次为当前未撤销的来源分块建立 BGE 向量，写入原有 `chunks.embedding/model_id/index_version`，不改动原文、定位或来源 revision。检索先核验当前权限、租约和快照版本，再在授权分块内计算向量余弦相似度与词面排名，使用 RRF 合并。索引未就绪或 Embedding 故障时返回 `retrieval_mode=lexical` 和明确的 `fallback_reason`；不会伪装成 hybrid。

Redis 只缓存已授权检索结果，key 包含身份、实验室、学生、快照、查询、来源/索引版本和内容摘要，默认 TTL 60 秒。每次缓存命中前仍执行实时权限与版本校验，数据库幂等和审批不走 Redis 缓存。Redis 故障时继续检索并返回 `cache_status=unavailable`。当前向量检索在授权范围内计算，适用于本地竞赛规模；未引入独立大规模 ANN 向量数据库。

来源回查优先使用持久化 chunk 文本；内部来源接口可同时传 `locator` 和搜索返回的 `chunk_id` 精确回查。旧客户端只传 locator 时按稳定分段顺序拼接，兼容历史 JSON 编码。通知标准集合名为 `items`，暂保留 `notifications` 别名。实验结果为空时确认返回 422，保持草稿和原版本。

14 号复测报告后的修复：上下文最多内联 10 条已确认记录，按最新确认时间并均衡实验/笔记选择，`record_coverage` 返回覆盖数量及省略来源。省略记录仍可在快照内用可选 `search.source_ids` 定向补读；超过原有 200 来源上限时明确标记范围截断。文献导读快照限定当前文献及相关已确认笔记，默认搜索仅取当前文献，并包含开头正文覆盖样本；`coverage_complete=false` 表示不能宣称全文覆盖。任务版本改变后旧上下文与搜索返回 `CONTEXT_STALE`。Agent 配合项和复测方法见 [14号复测问题修复说明](docs/14号复测问题修复说明-2026-10-07.md)。

## 代码结构

18 号联调清单的权限与幂等修复：原始运行和建议默认仅发起者可读，并实时检查全部来源权限；私有文献关联笔记同步受限。任务返回经创建审计核实的 `created_by` 和服务端派生的 `can_complete_personal`，导师指派的无阶段任务仍需导师验收。实验/笔记确认支持可选 `Idempotency-Key` 重放，旧客户端无该头的请求继续可用。参见 [18号修复说明](docs/18号联调权限与幂等修复说明-2026-10-07.md)。

联调日志同时输出到 IDEA 控制台和工作目录下的 `logs/backend-java.log`。每个 HTTP 请求记录方法、路径、状态码、耗时、错误码和请求 ID，响应头 `X-Request-Id` 可用于匹配日志；成功为 INFO，4xx 为 WARN，5xx 为 ERROR。日志不记录查询参数、请求正文、认证头或异常消息。Agent 投递记录事件 ID、错误分类和远端 HTTP 状态，202 表示接收成功，超时显示 `HTTP_TIMEOUT`，连接失败显示 `CONNECTION_FAILED`。日志每个文件最大 10MB，历史保留 7 天，总归档上限 100MB。

```text
src/main/java/cn/yanji/
  BackendApplication.java
  controller/       HTTP 路由、Result 信封、错误处理、请求追踪
  core/             统一错误、JSON/UTC/游标工具、OpenAPI 请求校验
  mapper/           参数化 JDBC、事务内行锁、版本检查、outbox
  service/          身份、师生权限、阶段任务、修订记录、文件来源、Agent
  worker/           文件解析、Agent 分发/模型调用、心跳、队列恢复
src/main/resources/
  application.yml / application-mysql.yml
  openapi.json      从当前实际 FastAPI 契约迁入的请求和响应定义
  tables.json       当前 35 张表的列类型、默认值和可空性
  schema-h2.sql     独立开发库建表
  jieba-dict.txt    原 jieba 0.42.1 词典
src/test/           独立 H2/MockMvc 集成及跨语言兼容测试
tools/              迁移工具与本地独立 embedding_server.py
sql/                当前 MySQL 建表和原项目历史脚本
```

HTTP 层根据完整 OpenAPI 匹配路径并校验请求，然后分发到独立业务服务。业务 DTO 使用 snake_case 的 Map，由契约校验严格限制字段、枚举、UUID、时间、嵌套引用和数组长度；持久化层只允许 `tables.json` 中的表/列名。JSON 信封使用 `Result<T>`。这避免在两个语言中重复维护不一致的字段契约。

已迁移的业务规则包括导师申请事务、师生与实验室授权、草稿可见性、任务依赖环、任务/阶段状态机、`expected_version` 冲突、幂等重放前重新鉴权、实验/笔记/周报历史修订、确认记录来源固化、PDF/DOCX 解析与切片、Agent 90 秒租约、上下文快照、引用与基线检查、五类建议审批和原子回执。

中文词面检索使用原词典和 Java DAG 实现，保持原 jieba `cut_for_search(HMM=False)` 的检索术语与计分。词典和算法许可见 `THIRD_PARTY_NOTICES.md`。

## 验证与迁移边界

运行 `mvn ... verify` 会测试账号与改密撤销、导师入组、阶段任务流转、依赖环、版本冲突、幂等、实验可见性及历史、周报审阅、游标分页、Agent 租约/回调重放、建议审批、授权撤销、DOCX 上传/解析/下载、笔记确认、队列恢复和 XML 外部实体拒绝。兼容测试还核对原项目的 12 组中文检索用例及 Python Argon2 密码。

默认 H2 用于独立验证，不自动导入旧 SQLite 的数据。专项测试使用真实本机 MinIO、Redis 与 BGE 模型验证了文件字节读回、512 维向量、语义召回、缓存命中/TTL和故障回落；测试仅创建并清理 QA 存储对象和缓存键。真实 App/远程 Agent 的业务闭环仍需在 IDEA 重启新版后复测，参见 [联调修复与RAG交付](docs/联调修复与RAG交付-2026-10-07.md)。PDFBox 与原 pypdf 的提取结果可能存在空白或排版差异，已有 SourceRevision 与 Chunk 原文不会自动重写。

`openapi.json` 是保留的接口契约，`/docs` 提供下载入口，不包含原 FastAPI 的交互式 Swagger UI。本地 Embedding 由依赖脚本启动，Java 通过 HTTP 调用，不调用原 Python 后端。
