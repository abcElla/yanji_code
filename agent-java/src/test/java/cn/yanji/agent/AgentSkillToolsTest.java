package cn.yanji.agent;

import static org.assertj.core.api.Assertions.*;

import cn.yanji.agent.backend.BackendClient;
import cn.yanji.agent.backend.Lease;
import cn.yanji.agent.contract.OutputGuard;
import cn.yanji.agent.skills.AgentSkillTools;
import com.fasterxml.jackson.databind.node.ObjectNode;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.UUID;
import org.junit.jupiter.api.Test;

class AgentSkillToolsTest {

  private static BackendClient fakeToolBackend() {
    return new BackendClient() {
      @Override
      public ObjectNode claim(String runId, String workerId) {
        return Fixtures.JSON.createObjectNode();
      }

      @Override
      public ObjectNode context(Lease lease) {
        return Fixtures.JSON.createObjectNode();
      }

      @Override
      public ObjectNode search(Lease lease, ObjectNode query) {
        return Fixtures.JSON.createObjectNode();
      }

      @Override
      public ObjectNode source(Lease lease, String sourceId, int revision, ObjectNode locator) {
        return Fixtures.JSON.createObjectNode();
      }

      @Override
      public void heartbeat(Lease lease) {}

      @Override
      public void event(Lease lease, String key, String step, String status, String message) {}

      @Override
      public void finalizeRun(Lease lease, ObjectNode body) {}

      @Override
      public void fail(Lease lease, String code, String message, boolean retryable) {}

      @Override
      public boolean supportsAgentTools() {
        return true;
      }

      @Override
      public ObjectNode callAgentTool(Lease lease, String subPathAndQuery) {
        ObjectNode out = Fixtures.JSON.createObjectNode();
        if (subPathAndQuery.startsWith("student-weekly-context")) {
          out.put("current_week_start", "2026-11-30");
          out.putArray("tasks").addObject().put("title", "完成三档口实地抽样");
        } else if (subPathAndQuery.startsWith("lab-resources")) {
          out.putArray("papers")
              .addObject()
              .put("paper_id", UUID.randomUUID().toString())
              .put("title", "食堂排队模型对比研究");
          out.putArray("exemplars").addObject().put("title", "优秀采样案例");
        } else if (subPathAndQuery.startsWith("mentor/unread-reports")) {
          out.put("count", 2);
          out.putArray("items").addObject().put("title", "李雨桐 · 第11周周报.docx");
        } else if (subPathAndQuery.startsWith("mentor/student-progress")) {
          out.put("student_id", UUID.randomUUID().toString());
          out.put("student_name", "李雨桐");
          out.putArray("tasks").addObject().put("title", "核对观察表");
        } else if (subPathAndQuery.startsWith("mentor/attendance-stats")) {
          out.put("period_label", "本月");
          out.putArray("cohorts").addObject().put("cohort_label", "23级研究生");
        } else if (subPathAndQuery.startsWith("mentor/lab-progress")) {
          ObjectNode radar = out.putObject("radar");
          radar.putObject("summary").put("red", 1).put("amber", 0).put("green", 2);
          radar.putArray("students");
          radar.putArray("meeting_agenda");
          out.putObject("weekly_brief").put("concise_brief", "本周全组完成4项任务。");
        }
        return out;
      }
    };
  }

  @Test
  void studentAndMentorSkillToolsProduceValidSkillCardsPassingSchema() {
    Lease lease = new Lease(UUID.randomUUID().toString(), 1, "token-123");
    BackendClient backend = fakeToolBackend();

    var studentTools = new AgentSkillTools.StudentSkills(lease, backend, Fixtures.JSON);
    studentTools.getStudentWeeklyContext();
    studentTools.createWeeklyReportDraftLink("完成观察表设计", "暂无卡点", "开展连续采样", "请老师确认样本量");
    studentTools.createTaskDraftLink("启动午餐高峰采样", "连续3天记录等待时间", "experiment", "2026-12-08");
    studentTools.searchLabPapersAndExperiences("排队采样");

    assertThat(studentTools.collectedCards()).hasSize(3);
    assertThat(studentTools.collectedCards().get(0).path("card_type").asText())
        .isEqualTo("weekly_report_draft_link");
    assertThat(studentTools.collectedCards().get(1).path("card_type").asText())
        .isEqualTo("task_draft_link");
    assertThat(studentTools.collectedCards().get(2).path("card_type").asText())
        .isEqualTo("recommended_papers");

    var mentorTools = new AgentSkillTools.MentorSkills(lease, backend, Fixtures.JSON);
    mentorTools.listUnreadWeeklyReports("this_week");
    mentorTools.getStudentProgressDetail("李雨桐");
    mentorTools.getLabAttendanceChart("2026-11-01", "2026-11-30", "本月");
    assertThat(mentorTools.collectedCards()).hasSize(3);

    var mentorProgressTools = new AgentSkillTools.MentorSkills(lease, backend, Fixtures.JSON);
    mentorProgressTools.getLabWeeklyProgressOverview();
    mentorProgressTools.publishLabWeeklyProgressCard("本周全组整体推进稳健，1位同学需疏通卡点。");
    assertThat(mentorProgressTools.collectedCards()).hasSize(1);
    assertThat(mentorProgressTools.collectedCards().get(0).path("card_type").asText())
        .isEqualTo("lab_weekly_progress_card");

    // Verify OutputGuard retains skill_cards and passes finalize-schema.json validation
    ObjectNode raw = Fixtures.JSON.createObjectNode();
    ObjectNode res = raw.putObject("result");
    res.put("outcome", "ok");
    res.put("summary", "已为您生成周报草稿与推荐文献，请点击上方卡片查看。");
    res.set("skill_cards", studentTools.collectedCards().deepCopy());
    raw.putArray("proposal_drafts");

    OutputGuard guard =
        new OutputGuard(
            Fixtures.JSON,
            Clock.fixed(Instant.parse("2026-12-01T10:00:00Z"), ZoneOffset.UTC),
            false);
    ObjectNode prepared =
        guard.prepare(
            raw, Fixtures.context("research_followup"), Fixtures.JSON.createArrayNode(), 1);
    assertThat(prepared.at("/result/skill_cards")).hasSize(3);

    // Verify fallback card disambiguation when prompt mentions both 周报 and 任务
    ObjectNode fallbackAnswer = Fixtures.JSON.createObjectNode();
    fallbackAnswer.putObject("result").put("summary", "结合上周周报建议，本周优先完成数据划分核对。");

    var taskCards = Fixtures.JSON.createArrayNode();
    AgentSkillTools.applyFallbackDraftCardIfNeeded(
        Fixtures.JSON, false, "根据我上周的周报和任务，帮我生成一下任务", fallbackAnswer, taskCards);
    assertThat(taskCards).hasSize(1);
    assertThat(taskCards.get(0).path("card_type").asText()).isEqualTo("task_draft_link");

    var reportCards = Fixtures.JSON.createArrayNode();
    AgentSkillTools.applyFallbackDraftCardIfNeeded(
        Fixtures.JSON, false, "根据我这一周的任务和科研进展帮我生成周报", fallbackAnswer, reportCards);
    assertThat(reportCards).hasSize(1);
    assertThat(reportCards.get(0).path("card_type").asText()).isEqualTo("weekly_report_draft_link");
  }
}
