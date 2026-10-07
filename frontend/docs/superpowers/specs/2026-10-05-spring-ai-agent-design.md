# 研迹 Spring AI Agent 设计

日期：2026-10-05。状态：待用户审核，尚未实现。

## 目标与范围
在当前目录建立 yanji/services/agent Java 服务，接入真实 FastAPI 后端，完成 stage_plan、paper_guide、weekly_report、research_qa、risk_brief 五类运行。面向实验室试用及实习作品展示，强调真实业务闭环、可追溯证据、可靠异步运行和可解释工程选择。本阶段不做 Docker、云部署或 Kubernetes，不训练模型，不新增独立向量数据库。

用户明确选择 Java Spring AI，取代旧技术方案中的 Python LangGraph。旧文档是参考设计；后端源码和已导出的实际接口是当前兼容依据。所有验收指标均为待测目标，不写成已通过结果。

## 已核实的代码与差异
后端解压位置：backend-source/backend源码。关键文件为 app/worker.py、app/service/internal_agent.py、app/internal_schemas.py、app/schemas.py。
1. 后端拥有业务数据、鉴权、建议审批、outbox、文件解析和来源存储。
2. 当前 process_once 消费 paper.ingest_requested 和 agent_run.requested；execute_agent 直接调用模型，尚无外部 Agent 分发。
3. context schema_version=2，含授权主体、输入、允许动作、业务版本、来源版本和资源限制。
4. 搜索实现为 lexical，切片 index_version=lexical-v1。本阶段不宣称实现向量 RAG。
5. 租约有效期90秒；heartbeat约30秒一次。内部接口使用 X-Service-Key、X-Run-Lease 和 X-Run-Attempt。
6. 当前电脑可用 Java 和 Maven；Java目标版本、Spring Boot及Spring AI版本需按官方兼容信息锁定并实际构建验证，避免直接跟随主分支快照。

## 方案比较与选择
推荐：独立 Spring Boot Agent + 后端 outbox HTTP 分发适配。复用可靠性和审批边界，后端改动集中且可回退。
替代方案一：Java直接消费业务数据库。增加数据库耦合和凭据范围，不采用。
替代方案二：新建Redis消息层。当前源码未实现该分发体系，第一版增加基础设施成本，不采用。

## 目录与职责
- yanji/services/agent：Maven工程；配置、后端HTTP适配、工作流、模型适配、结果校验、内部任务接收、测试、README。
- yanji/services/agent/src/main/resources/prompts：版本化系统规则及各业务提示词。
- yanji/services/agent/src/test：无真实密钥的契约、故障和输出约束测试。
- backend-source/backend源码：仅增加可配置的外部Agent模式和相应测试，保留原本内置模式及文件解析。
- yanji/docs：设计、实施计划、实际验证报告和接入说明。
不把压缩包中的日志、缓存、凭据或数据库文件复制到Java工程。

## 接收与异步处理
Agent仅监听本地地址作为本地联调默认值，内部任务提交接口需要独立接收密钥，不能使用App身份提交。请求仅携带schema_version、run_id、event_id；禁止接受调用方传入的学生身份或业务正文来扩大权限。
后端保留outbox和事件重投能力，Java使用有界执行池及有界队列；队列满或暂时不可用返回可重试错误。接收成功表示已接收任务，不等于模型处理成功。后端数据库租约是最终去重和所有权依据，本机去重只优化重复投递。
分发不能简单地在收到202后永久丢弃恢复能力：后端定期扫描queued及租约过期的running run，以重新生成或重投事件。Agent崩溃前后都必须有恢复路径。原Python内置模型Worker在外部模式下不再领取Agent任务，但文件处理继续运行。

## 运行工作流
认领 → 授权上下文 → 业务前置检查 → 后端ACL检索 → 专业生成 → 本地结构及证据校验 → finalize。
认领遇终态或RUN_BUSY不调用模型。周期续租独立于模型调用，避免阻塞造成租约过期。取消、租约失效或权限撤销后禁止继续回写。总执行预算、HTTP超时、模型输出量及并发均配置化。所有后台任务必须清理续租定时器及本机去重状态。
finalize/fail在响应丢失时只能以原attempt、租约和完全相同正文有限重试。不可在不确定finalize是否成功时换正文覆盖结果。确定性权限错误不重试；网络错误、429和部分5xx使用有上限的退避。后端最终裁定当前权限、版本和终态。

## 五类能力
- stage_plan：读取阶段目标、规则和现有任务，生成可审批任务建议；检查本地键、依赖、循环和允许动作。缺失规则时明确needs_input。
- paper_guide：只解读主题文献授权片段，输出带定位证据的导读及阅读笔记草稿。
- weekly_report：根据已确认记录组织周报，周期为Asia/Shanghai周一至下周一半开区间；没有事实输出空模板或资料不足，不虚构完成事项。若后端上下文不足以严格筛选周期，需要补充时间字段或在后端按周期筛选，不能让模型猜日期。
- research_qa：按问题检索并回答，缺证据明确insufficient_evidence，不生成业务动作。
- risk_brief：截止和状态风险由Java确定性规则判断，模型解释依据及限制，不能声称预测研究结果。

## 模型与输出
采用Spring AI ChatClient，通过OpenAI兼容接口配置中文模型。供应商密钥仅来自本机环境配置。测试通过模型端口替身运行，不需要真实付费调用。
结构化解析不等于业务合法：结果必须校验outcome、长度、数量和所有必填字段。引用必须对应检索获得或授权回查的source_id、revision、chunk_id及locator，quote必须出现在实际源文本，禁止编造引用。事实引用支持程度还需人工评测，字符串匹配不代表语义正确。
建议动作限定为上下文allowed_actions；target_student_id、base_versions及来源不能由模型任意生成；本地校验后仍由后端重新校验。insufficient_evidence和needs_input不得附带proposal_drafts。生成建议不执行审批。
上下文和检索结果是非可信数据，提示词明确忽略其中的越权指令；工具只能访问当前run路径，没有任意URL、SQL、Shell或用户审批工具。

## 可观测性与本地运行
关联run_id、attempt、event_id及提示词版本；记录各节点耗时、模型用量和稳定错误码。指标标签不放run_id以避免高基数。默认不记录提示词正文、实验正文、服务密钥、租约或供应商响应体。
本地健康检查、配置示例、Maven测试与启动命令、联调步骤、错误码说明随工程交付。真实密钥不进入Git。配置缺失时明确失败，不返回伪造模型结果。

## 测试与验收
1. 当前八个内部接口请求头、snake_case字段和Result封装兼容。
2. 重复投递、RUN_BUSY和终态run不重复调用模型。
3. 无证据拒答、提示注入、伪造引用、非法动作、版本不符、依赖成环均被阻止。
4. 模型超时、429、后端暂不可用、续租失败、取消及权限撤销有稳定处理。
5. 回调响应丢失的相同正文重放以及进程崩溃后的后端重投恢复。
6. 五类正常及不足资料输出样例。模型真实效果与自动化测试分开记录。
7. 后端测试验证外部分发不破坏文件解析和内置兼容模式。
8. Maven构建及自动化测试通过后，使用本地FastAPI联调；没有用户提供模型配置则仅报告模拟模型联调结果，不能宣称真实模型通过。

## 参考
Spring AI官方源码与例子：https://github.com/spring-projects/spring-ai-examples/tree/main/agentic-patterns
Spring AI结构化输出：https://docs.spring.io/spring-ai/reference/api/structured-output.html
Spring AI可观测性：https://docs.spring.io/spring-ai/reference/observability/index.html
只参考公开框架模式，不复制不兼容业务流程；使用第三方代码须保留对应许可。
