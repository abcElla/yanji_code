package cn.yanji.agent.skills;

import cn.yanji.agent.backend.BackendClient;
import cn.yanji.agent.backend.Lease;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.time.DayOfWeek;
import java.time.LocalDate;
import java.time.temporal.TemporalAdjusters;
import java.util.UUID;
import org.springframework.ai.tool.annotation.Tool;
import org.springframework.ai.tool.annotation.ToolParam;

/**
 * Spring AI Tool-Calling Skills for Yanji AI Assistant. Student role exposes 4 tools (weekly
 * context, draft weekly report link, draft task link, lab papers & mentor guidance). Mentor role
 * exposes 5 tools (unread reports, single student progress, attendance bar chart, lab weekly
 * progress & evaluation).
 */
public final class AgentSkillTools {
  private AgentSkillTools() {}

  public abstract static class BaseSkillSet {
    protected final Lease lease;
    protected final BackendClient backend;
    protected final ObjectMapper json;
    protected final ArrayNode cards;

    protected BaseSkillSet(Lease lease, BackendClient backend, ObjectMapper json) {
      this.lease = lease;
      this.backend = backend;
      this.json = json;
      this.cards = json.createArrayNode();
    }

    public ArrayNode collectedCards() {
      return cards;
    }

    protected void emitToolEvent(String message) {
      try {
        backend.event(lease, "tool-" + UUID.randomUUID(), "tool_call", "running", message);
      } catch (Exception ignored) {
      }
    }

    protected static String enc(String v) {
      return URLEncoder.encode(v == null ? "" : v.trim(), StandardCharsets.UTF_8);
    }
  }

  /** 学生端 Agent Skills 工具集 */
  public static final class StudentSkills extends BaseSkillSet {
    private ObjectNode cachedWeeklyContext;

    public StudentSkills(Lease lease, BackendClient backend, ObjectMapper json) {
      super(lease, backend, json);
    }

    @Tool(
        description =
            "查询学生本人本周与上周的任务进展、周报记录、导师对任务和周报的评语以及当前科研进度阶段卡片。"
                + "当学生要求生成本周周报、根据导师建议生成任务、或询问个人进展时，必须先调用本工具读取真实数据。")
    public String getStudentWeeklyContext() {
      emitToolEvent("正在调用工具：读取本周任务进展、导师评语与科研进度…");
      cachedWeeklyContext = backend.callAgentTool(lease, "student-weekly-context");
      return cachedWeeklyContext.toString();
    }

    @Tool(
        description =
            "根据学生本周任务进展与导师评语（若无导师评语可忽略），在周报系统中生成一份预填好的本周周报草稿，"
                + "并在聊天框向学生发送可点击跳转的周报链接卡片（学生点击后直接进入周报填写页面查看、修改、保存或提交）。")
    public String createWeeklyReportDraftLink(
        @ToolParam(description = "本周已完成与推进的具体工作内容（分点或连贯段落，真实反映任务进展）") String doneWork,
        @ToolParam(description = "本周遇到的问题、卡点或待确认事项（无明显卡点可写暂无明显阻塞）") String issues,
        @ToolParam(description = "结合本周进展与导师评语拟定的下周计划") String nextPlan,
        @ToolParam(description = "需要导师协调或确认的事项（可选，无则留空）") String helpNeeded) {
      emitToolEvent("正在调用工具：生成本周周报预填草稿与跳转链接…");
      String weekStart =
          cachedWeeklyContext != null
                  && !cachedWeeklyContext.path("current_week_start").asText().isBlank()
              ? cachedWeeklyContext.path("current_week_start").asText()
              : LocalDate.now().with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY)).toString();
      ObjectNode card = json.createObjectNode();
      card.put("card_type", "weekly_report_draft_link");
      card.put("title", weekStart + " 周报草稿（AI 已预填，点击查看编辑）");
      ObjectNode data = card.putObject("data");
      data.put("week_start", weekStart);
      data.put("done_text", doneWork == null ? "" : doneWork.trim());
      data.put("issues_text", issues == null ? "" : issues.trim());
      data.put("next_text", nextPlan == null ? "" : nextPlan.trim());
      data.put("help_text", helpNeeded == null ? "" : helpNeeded.trim());
      cards.add(card);
      return "{\"status\":\"ok\",\"message\":\"已生成周报预填链接卡片并发送至聊天框顶部，请在正文中简要说明周报要点并引导同学点击上方链接检查、保存或提交。\"}";
    }

    @Tool(
        description =
            "根据导师近期对任务和周报的建议、上周周报与任务情况以及实验室资料库经验，为学生生成一项针对性任务，"
                + "并在聊天框发送可点击跳转的任务链接卡片（学生点击后进入任务填写界面，内容已由AI预填，可修改后保存提交）。")
    public String createTaskDraftLink(
        @ToolParam(description = "简洁明确的任务标题（不超过50字）") String title,
        @ToolParam(description = "具体可执行的任务内容说明、步骤与验收标准（结合导师建议和实验室经验）") String description,
        @ToolParam(
                description = "任务类型，取值之一：reading（文献阅读）、experiment（实验验证）、writing（论文/报告写作）、other（其他）")
            String taskType,
        @ToolParam(description = "建议截止日期（格式 yyyy-MM-dd，例如7天后）") String dueDate) {
      emitToolEvent("正在调用工具：生成个性化科研任务表单与跳转链接…");
      String cleanType =
          taskType != null
                  && java.util.Set.of("reading", "experiment", "writing", "other")
                      .contains(taskType.trim())
              ? taskType.trim()
              : "experiment";
      String cleanDue =
          (dueDate != null && dueDate.matches("\\d{4}-\\d{2}-\\d{2}"))
              ? dueDate.trim()
              : LocalDate.now().plusDays(7).toString();
      ObjectNode card = json.createObjectNode();
      card.put("card_type", "task_draft_link");
      card.put(
          "title",
          "新任务草稿：" + ((title == null || title.isBlank()) ? "落实导师最新建议与阶段推进" : title.trim()));
      ObjectNode data = card.putObject("data");
      data.put("title", (title == null || title.isBlank()) ? "落实导师最新建议与阶段推进" : title.trim());
      data.put("description", description == null ? "" : description.trim());
      data.put("type", cleanType);
      data.put("due_at", cleanDue);
      cards.add(card);
      return "{\"status\":\"ok\",\"message\":\"已生成任务预填链接卡片并展示在聊天框顶部，请在正文中简要解释为何安排该任务及如何结合导师建议执行。\"}";
    }

    @Tool(
        description =
            "从实验室共享资料库中，结合学生本周和上周的任务、周报内容与研究主题关键词，检索方向相近的实验室论文、脱敏案例及导师经验，"
                + "并在聊天框生成可点击直接下载的论文推荐列表。当学生询问方向相近的论文、案例或实验室经验时调用。")
    public String searchLabPapersAndExperiences(
        @ToolParam(description = "研究方向或主题关键词（可结合学生近期任务主题提炼，多个词空格分隔）") String topicKeywords) {
      emitToolEvent("正在调用工具：检索实验室资料库相近论文、案例与导师经验…");
      ObjectNode res = backend.callAgentTool(lease, "lab-resources?query=" + enc(topicKeywords));
      ObjectNode card = json.createObjectNode();
      card.put("card_type", "recommended_papers");
      card.put("title", "实验室相近方向论文与案例推荐");
      ObjectNode data = card.putObject("data");
      data.set("papers", res.path("papers").deepCopy());
      data.set("exemplars", res.path("exemplars").deepCopy());
      cards.add(card);
      return res.toString();
    }
  }

  /** 导师端 Agent Skills 工具集 */
  public static final class MentorSkills extends BaseSkillSet {
    private ObjectNode cachedLabProgress;

    public MentorSkills(Lease lease, BackendClient backend, ObjectMapper json) {
      super(lease, backend, json);
    }

    @Tool(
        description =
            "查询导师尚未审阅的学生周报列表（自动包含学生上传的Word周报和在线填写的周报），"
                + "并在聊天框按一行一份周报展示，导师点击即可打开周报详情并直接填写建议或回复。当导师询问这周有哪些周报没看时调用。")
    public String listUnreadWeeklyReports(
        @ToolParam(description = "查询范围：this_week（本周）或 all（全部未看），默认 all") String scope) {
      emitToolEvent("正在调用工具：检索尚未审阅的学生周报…");
      ObjectNode res =
          backend.callAgentTool(
              lease, "mentor/unread-reports?scope=" + enc(scope == null ? "all" : scope));
      ObjectNode card = json.createObjectNode();
      card.put("card_type", "unread_reports_list");
      card.put("title", "待审阅学生周报（共 " + res.path("count").asInt(0) + " 份）");
      card.set("data", res.deepCopy());
      cards.add(card);
      return res.toString();
    }

    @Tool(
        description =
            "查询某位同学近两周（本周与上周）的任务进展、周报摘要、近期向AI助教提问的问题，以及近期阅读或下载过的实验室论文和经验，"
                + "并在聊天框生成一行一个的可点击任务列表（导师点击即可跳转到该任务详情页给出建议）。当导师询问某个同学当前进度咋样时调用。")
    public String getStudentProgressDetail(
        @ToolParam(description = "学生姓名（例如：李雨桐、陈清禾、江思宁）或学生ID") String studentName) {
      emitToolEvent("正在调用工具：查询学生近两周任务、周报、AI提问与资料阅读记录…");
      ObjectNode res =
          backend.callAgentTool(lease, "mentor/student-progress?student_query=" + enc(studentName));
      ObjectNode card = json.createObjectNode();
      card.put("card_type", "student_progress_tasks");
      card.put("title", res.path("student_name").asText("该同学") + " · 近两周科研任务");
      ObjectNode data = card.putObject("data");
      data.put("student_id", res.path("student_id").asText(""));
      data.put("student_name", res.path("student_name").asText(""));
      data.set("tasks", res.path("tasks").deepCopy());
      cards.add(card);
      return res.toString();
    }

    @Tool(
        description =
            "根据导师描述的时间范围（如本月、这半年、这一年或指定起止日期），统计实验室所有同学的迟到情况，"
                + "并在聊天框生成按同级（如23级本科生、23级研究生，一图展示同一级）分组的迟到次数柱状图。当导师询问考勤或迟到情况时调用。")
    public String getLabAttendanceChart(
        @ToolParam(description = "起始日期，格式 yyyy-MM-dd（根据当前日期与导师说的本月/近半年/今年推算）") String startDate,
        @ToolParam(description = "结束日期，格式 yyyy-MM-dd（通常为今天）") String endDate,
        @ToolParam(description = "人类可读的时间范围标题，例如：本月（2026年12月）、近半年、2026年度") String periodLabel) {
      emitToolEvent("正在调用工具：按时间范围与年级统计考勤迟到柱状图…");
      String query =
          "mentor/attendance-stats?start_date="
              + enc(startDate)
              + "&end_date="
              + enc(endDate)
              + "&period_label="
              + enc(periodLabel);
      ObjectNode res = backend.callAgentTool(lease, query);
      ObjectNode card = json.createObjectNode();
      card.put("card_type", "attendance_bar_chart");
      card.put("title", "实验室考勤迟到统计 · " + res.path("period_label").asText("统计区间"));
      card.set("data", res.deepCopy());
      cards.add(card);
      return res.toString();
    }

    @Tool(
        description =
            "查询全组所有同学本周/近期的任务状态（含是否标记遇到困难）、周报状态及每位同学与AI助教的对话内容。"
                + "当导师询问本周或上周全组/实验室进展怎么样时调用；调用后请紧接着调用 publishLabWeeklyProgressCard 输出你的三态评判与简报。")
    public String getLabWeeklyProgressOverview() {
      emitToolEvent("正在调用工具：汇总全组任务状态与AI助教对话记录…");
      cachedLabProgress = backend.callAgentTool(lease, "mentor/lab-progress");
      return cachedLabProgress.toString();
    }

    @Tool(
        description =
            "在读取 getLabWeeklyProgressOverview 后调用，结合每位学生任务是否标记困难以及与AI助教的对话内容，"
                + "将你对每位同学的评判（red=需疏通，amber=待拍板，green=推进平稳）和一段精炼的本周全组简报发布为交互卡片。")
    public String publishLabWeeklyProgressCard(
        @ToolParam(description = "基于全组本周所有同学的任务与AI助教对话总结成的一段精炼简报（120~240字，不宜过长）")
            String conciseGroupBrief) {
      emitToolEvent("正在调用工具：生成本周全组学生进展卡片与简报…");
      ObjectNode progress =
          cachedLabProgress != null
              ? cachedLabProgress
              : backend.callAgentTool(lease, "mentor/lab-progress");
      cards.removeAll();
      cards.add(buildLabProgressCard(json, progress, conciseGroupBrief));
      return "{\"status\":\"ok\",\"message\":\"已在聊天框生成本周学生进展卡片（含一键查看本周全组简报与点击学生跳转任务页）。\"}";
    }

    public void ensureFallbackProgressCardIfQueried() {
      if (cachedLabProgress != null && cards.isEmpty()) {
        cards.add(buildLabProgressCard(json, cachedLabProgress, null));
      }
    }

    private static ObjectNode buildLabProgressCard(
        ObjectMapper json, ObjectNode progress, String customBrief) {
      ObjectNode radar = (ObjectNode) progress.path("radar");
      ObjectNode briefObj = (ObjectNode) progress.path("weekly_brief");
      String briefText =
          (customBrief != null && !customBrief.isBlank())
              ? customBrief.trim()
              : briefObj.path("concise_brief").asText("全组科研工作稳步推进中。");
      ObjectNode card = json.createObjectNode();
      card.put("card_type", "lab_weekly_progress_card");
      card.put("title", "本周学生进展");
      ObjectNode data = card.putObject("data");
      data.set("summary", radar.path("summary").deepCopy());
      data.set("students", radar.path("students").deepCopy());
      data.set("meeting_agenda", radar.path("meeting_agenda").deepCopy());
      data.put("concise_brief", briefText);
      return card;
    }
  }

  /** 若用户明确要求生成周报或任务，但模型未显式调 draftLink 工具而是直接写在正文中，自动兜底补齐跳转链接卡片 */
  public static void applyFallbackDraftCardIfNeeded(
      ObjectMapper json,
      boolean mentorRole,
      String question,
      ObjectNode parsedAnswer,
      ArrayNode cards) {
    if (mentorRole || !cards.isEmpty() || question == null) return;
    String q = question.trim();
    String summary = parsedAnswer.at("/result/summary").asText("");
    if (summary.isBlank()) return;
    int genIdx =
        Math.max(
            Math.max(q.lastIndexOf("生成"), q.lastIndexOf("写")),
            Math.max(q.lastIndexOf("整理"), q.lastIndexOf("安排")));
    String targetTail = genIdx >= 0 ? q.substring(genIdx) : q;
    boolean askForTask =
        targetTail.contains("任务") && !targetTail.contains("周报")
            || (!q.contains("周报")
                && q.contains("任务")
                && (q.contains("生成") || q.contains("建") || q.contains("安排") || q.contains("建议")));
    boolean askForWeeklyReport =
        !askForTask
            && (targetTail.contains("周报")
                || (q.contains("周报")
                    && (q.contains("生成")
                        || q.contains("写")
                        || q.contains("整理")
                        || q.contains("帮我"))));
    if (askForWeeklyReport) {
      String weekStart =
          LocalDate.now().with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY)).toString();
      ObjectNode card = json.createObjectNode();
      card.put("card_type", "weekly_report_draft_link");
      card.put("title", weekStart + " 周报草稿（AI 已预填，点击查看编辑）");
      ObjectNode data = card.putObject("data");
      data.put("week_start", weekStart);
      data.put("done_text", summary);
      data.put("issues_text", "待检查补充本周具体卡点");
      data.put("next_text", extractNextPlanFromSteps(parsedAnswer));
      data.put("help_text", "");
      cards.add(card);
    } else if (askForTask) {
      JsonNode firstStep = parsedAnswer.at("/result/next_steps/0");
      String title =
          firstStep.isObject() && !firstStep.path("title").asText().isBlank()
              ? firstStep.path("title").asText()
              : "根据上周周报与导师建议推进阶段任务";
      String desc =
          firstStep.isObject() && !firstStep.path("description").asText().isBlank()
              ? firstStep.path("description").asText()
              : summary;
      String type = firstStep.path("type").asText("experiment");
      ObjectNode card = json.createObjectNode();
      card.put("card_type", "task_draft_link");
      card.put("title", "新任务草稿：" + title);
      ObjectNode data = card.putObject("data");
      data.put("title", title);
      data.put("description", desc);
      data.put("type", type);
      data.put("due_at", LocalDate.now().plusDays(7).toString());
      cards.add(card);
    }
  }

  private static String extractNextPlanFromSteps(ObjectNode parsedAnswer) {
    JsonNode steps = parsedAnswer.at("/result/next_steps");
    if (!steps.isArray() || steps.isEmpty()) return "按当前科研阶段继续推进下周任务";
    StringBuilder sb = new StringBuilder();
    for (JsonNode s : steps) {
      String t = s.path("title").asText("").trim();
      if (!t.isEmpty()) {
        if (!sb.isEmpty()) sb.append("；");
        sb.append(t);
      }
    }
    return sb.isEmpty() ? "按当前科研阶段继续推进下周任务" : sb.toString();
  }
}
