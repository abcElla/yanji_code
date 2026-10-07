# 实施记录

- 用户最终边界：独立 yanji-agent 目录，前后端只读参考；无Docker。
- 执行方式：当前会话直接实施；用户明确要求开始写，取消重复审批。
- 本机配置：密钥保存在外部 config/application-local.yml；不使用环境变量，不进入resources及JAR。
- 已核实：context v2；lexical检索；内部八接口；90秒租约；不存在独立分发接口。
- 已核实版本：Spring AI 1.1.8 + Boot 3.5.16属于1.1/3.5兼容线，Maven仓库提供正式版。
- 任务1：完成。输出结构、引用、权限、依赖及payload字段校验，修复回归用例。
- 任务2：完成。固定来源后端八接口、Result封装、原正文有限重试。
- 任务3：完成。五类受控流程、独立续租、周期检查、模型预算、回查引用。
- 任务4：完成。有界队列、内部鉴权、Servlet级指标鉴权、关闭处理。
- 任务5：完成真实Qwen五类合成样例，准备最终verify及密钥排除检查。
- 独立审查：三项Important均先复现再修复；二次审查无Critical/Important。
- 额外实测问题：Actuator映射不经过MVC拦截器，已增加Servlet Filter并用真实HTTP测试验证鉴权。
- 版本及格式：Java目标21，当前机器Java25；Google Java Format检查进入Maven validate。
- 工作区：用户指定独立文件夹，未创建工作树；已初始化本服务Git用于核对ignore，未提交或推送。
