# 研迹 Agent 服务

2026-10-07 后端新字段配合：周报保留 `record_coverage`，明确未补读的省略记录，覆盖提示随草稿保存；文献显示候选分块范围；`CONTEXT_STALE` 停止旧运行并提示重新发起。周报事实和已完成事项也采用原文摘录边界。最新验证见 `../研迹技术方案/16-后端新契约配套修改与复验-2026-10-07.md`。

2026-10-07 晚间：`paper_guide`、`stage_plan`、`risk_brief` 改用引用编号目录，程序恢复来源与原文，事实区域保留原文摘录；风险解释只采用明确绑定风险任务的已确认材料，缺少材料时保留任务状态观察并说明资料不足。阅读笔记仍需用户确认，任务建议仍需导师审批。提示协议 `yanji-v1.2.0`，具体修复及实测边界见 `../研迹技术方案/15-Agent引用与事实边界修复-2026-10-07.md`。

2026-10-07：已按小步改进方案加入研究规划、受限检索和输出预算。`yanji.agent.research-loop-enabled` 默认 `false`，仅开启时作用于 `research_qa` / `stage_plan`。规划预算 `yanji.agent.planning-budget: 10s`，每次运行最多两次模型调用、三次检索、八条证据；规则原文不可定位时不生成阶段任务。验收边界见 `docs/研究小步改进实施与验收报告-2026-10-07.md`。

独立 Java 服务。目录与 Flutter、FastAPI 后端分离，运行时只通过 HTTP 调用业务后端内部接口，不直接访问数据库，不代替用户审批建议。本工程没有 Docker 配置。

技术：Java 21、Spring Boot 3.5.16、Spring AI 1.1.8、Qwen Plus。代码在当前电脑用 Java 25 执行验证，编译目标为 Java 21。

## 运行

本机 `config/application-local.yml` 已配置用户提供的模型密钥；这个文件被 Git 忽略，也不打进 JAR。模型密钥不使用环境变量。对外分享工程时只分享 `application-local.example.yml`。

在本机 YAML 中设置 `agent.backend.base-url` 及 `agent.backend.service-key`。后者必须与后端的内部服务密钥一致，不能填写 Qwen API Key。当前本机配置及示例指向后端 `http://192.168.8.230:8000`。内部 HTTP 客户端固定使用 HTTP/1.1，避免当前后端入口拒绝 h2c 升级请求。

```powershell
cd 'E:\Desktop\projects\中兴\yanji-agent'
mvn test
mvn package
.\start.ps1
# 或双击 启动Agent.cmd
```

启动脚本在后台运行Agent，重复点击不会重复启动。关闭时双击 `关闭Agent.cmd`，或执行 `stop.ps1`。关闭脚本核对PID、进程创建时间及本工程JAR路径，只停止本服务；这是进程终止，进行中的任务可能中断，需要后端重投恢复。日志位于 `logs/agent.out.log` 和 `logs/agent.err.log`。首次启动或指定 `start.ps1 -Rebuild` 时会先构建工程。

脚本会检查Java版本，要求21以上。不同终端的PATH可能指向不同Java；可在本机 `config/java-path.local.txt` 写入兼容 `java.exe` 的绝对路径，脚本优先使用并校验它，不修改系统PATH。此本机路径文件已排除Git。

当前本机配置监听 EasyTier 地址 `192.168.8.222:8091`。健康检查：`http://192.168.8.222:8091/actuator/health`；后端投递地址为 `http://192.168.8.222:8091/internal/v1/tasks`。更换电脑需修改本机 YAML 的 `server.address`。打包配置保留回环默认值，启动与手动投递脚本从本机 YAML 读取地址。健康检查仅证明进程存活，不证明业务后端及模型可用；指标 `/actuator/prometheus` 需要 `X-Agent-Key`。

## 联调真实 run

1. 前端或公开后端接口创建 run，取得真实 `run_id`。
2. 配置独立服务访问后端的 `X-Service-Key`。
3. 在服务运行时执行：

```powershell
.\submit-run.ps1 -RunId '填写真实run的UUID'
```

脚本从本机 YAML 读取接收密钥，不打印密钥。返回202表示进入本机处理队列；结果以原后端 `GET /api/v1/agent-runs/{id}` 和 events 接口为准。

后端对接方可调用以下独立服务接口：

```http
POST /internal/v1/tasks
X-Agent-Key: <本机YAML中的agent.receiver-key>
Content-Type: application/json

{"schema_version":1,"run_id":"真实UUID","event_id":"事件UUID"}
```

不能传学生身份、模型密钥或完整上下文。`schema_version=1` 是本服务接收信封的版本，后端context版本另为2。未知字段会被拒绝。重复run按本机去重及后端租约处理，过载返回503及Retry-After。

**2026-10-05第二轮复测已验证当前部署的自动派发：公开接口创建run后，后端自动投递到Java服务，五类运行均完成回写。** 所提供旧后端源码未包含这次部署更新。后端仍应通过outbox保证queued/running租约过期时重投；联调时不要让原内置模型Worker和本服务争抢同一run。本次也验证取消后retry建立新run并自动处理，尚未做真实90秒租约过期及崩溃恢复验收。

## 能力与实际限制

| 类型 | 实现 | 当前后端约束 |
| --- | --- | --- |
| stage_plan | 规则约束规划、依赖校验、任务建议 | 需要阶段及非空stage_rules |
| paper_guide | 单篇授权片段导读、笔记草稿 | 文献须已解析，有匹配证据 |
| research_qa | 证据问答、无证据拒答 | 检索由后端执行，当前为lexical |
| weekly_report | 按上海周一周期筛选、草稿及来源 | 当前源码缺确认时间与记录来源关联；返回needs_input，不编造本周进展 |
| risk_brief | 确定性阻塞/逾期规则、带证据解释 | 旧后端部分时间是无时区值，不能据此猜测逾期；首版不产生风险写入建议 |

周报兼容的扩展上下文需为每条 confirmed_experiments / confirmed_notes 提供 `confirmed_at`（含时区）、`source_id`、`source_revision`；这是明确的联调需求，不表示已更改后端。没有本周记录返回insufficient_evidence。

模型输出先通过后端同款 JSON Schema，再检查动作白名单、身份、版本、引用原文和定位、任务依赖及payload。学生身份、attempt、版本基线、建议有效期由程序生成。引用还会通过后端source接口回查当前授权及版本。引文匹配不能证明语义支持，需按评测集人工抽查。

提示版本 `yanji-v1.0.2` 使用非空引用示例，明确要求事实条目及建议外层各自提供引用。模型输出未通过校验时最多重新生成一次，共用原授权资料、总时间预算和租约；第二次仍不合法则失败，不替模型补造引用。`regenerate`事件和`yanji_agent_regeneration_total`指标用于观察该路径，可能增加一次模型调用费用。

## 故障与恢复

- 90秒总预算，25秒续租，模型HTTP读超时55秒；取消或续租失败停止旧attempt。
- 网络失败、429和部分5xx有限重试。回调只以同attempt及完全相同正文重试，不将不确定的finalize覆盖为fail。
- 内存队列并非持久队列。进程退出可能丢失已接收但未领取的任务，调用方必须按run_id重投；租约过期后由后端决定是否可再次认领。
- 多实例重复投递由后端行锁和租约排他；本机active集合只是优化。
- 日志仅记录run、attempt、kind和稳定错误码，默认关闭模型正文及重试响应日志。指标标签不放run_id和用户ID。
- 真实模型自动评测需显式启用；生成校验失败最多额外调用一次模型，没有无限重试循环。真实模型用量由指标记录，费用需结合账户实际计费核对。

## 测试

`mvn test` 默认使用合成资料、模拟模型及模拟后端，不调用收费模型。覆盖结构/引用、动作/版本、依赖、时间边界、鉴权、有界队列、租约丢失及完整HTTP链路。

明确需要调用Qwen时：

```powershell
mvn '-Dtest=LiveQwenTest' '-DliveQwen=true' test
```

此测试仅发送合成证据，使用本机YAML密钥，会产生少量模型调用。实际结果见 `docs/VERIFICATION.md`，不得把模拟后端通过描述为真实三端联通。

## 工程结构

```text
src/main/java/cn/yanji/agent/
  backend/   固定后端来源的八个受限HTTP工具
  contract/  稳定错误、JSON Schema与业务输出防线
  model/     Spring AI ChatClient与Qwen适配
  workflow/  显式流程、规则前置、续租及有界调度
  web/       内部鉴权接收入口与统一错误
  config/    配置校验、HTTP超时、线程生命周期
src/main/resources/prompts/  五类业务的版本化提示词
config/                     本机配置与无密钥样例
docs/                       设计、联调、验证及评测说明
```

## 参考与许可

架构模式参考 [Spring AI官方Agent示例](https://github.com/spring-projects/spring-ai-examples/tree/main/agentic-patterns)，框架使用参考 [结构化输出](https://docs.spring.io/spring-ai/reference/api/structured-output.html)、[可观测性](https://docs.spring.io/spring-ai/reference/observability/index.html)、[Qwen思考模式说明](https://help.aliyun.com/zh/model-studio/deep-thinking/)。本工程业务代码为针对研迹接口编写，没有复制外部项目业务实现。Spring及networknt依赖为Apache-2.0；不要把框架开源许可理解为原始科研文献的授权。

## 2026-10-06修复与复测

周报按本周确认记录锚点读取现有sources接口，并保留完整证据；单次10条记录上限，超限明确失败。输入只去除已证明重复的正文及无关任务，提示词限制重复叙述。风险规则在既有摘要中独立显示，模型解释仍要求来源。

最新构建、模型回放和后端联调边界见 [修复报告](docs/Agent问题修复与验证报告-2026-10-06.md)；当前后端连接超时，参见 [后端复测阻塞说明](docs/后端复测阻塞与派发确认-2026-10-06.md)。


## 风险简报空风险结果（2026-10-07）

当前授权任务快照没有阻塞或逾期时，程序直接返回ok及“当前未检测到阻塞或逾期”，不要求补充风险样本、不调用模型。未设置截止时间的任务不作逾期判断；缺失、非法或无时区时间在未发现风险时明确返回needs_input。有风险继续保留原证据解释流程。验证边界见docs/风险简报空风险修复与验证-2026-10-07.md。
