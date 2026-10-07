package cn.yanji.agent;

import static org.assertj.core.api.Assertions.*;

import cn.yanji.agent.workflow.BusinessPolicy;
import java.time.*;
import org.junit.jupiter.api.Test;

class BusinessPolicyTest {
  @Test
  void invalidLongSummaryIsNotSilentlyRepaired() {
    var context = Fixtures.context("risk_brief");
    context
        .withArray("tasks")
        .add(Fixtures.object("{\"id\":\"a\",\"status\":\"blocked\",\"version\":1}"));
    var draft = policy.fallback("insufficient_evidence", "长".repeat(5001), "原因");
    var before = draft.deepCopy();
    policy.retainRuleObservations(draft, policy.risks(context));
    assertThat(draft).isEqualTo(before);
  }

  @Test
  void longValidExplanationKeepsItsQualificationIntact() {
    var context = Fixtures.context("risk_brief");
    context
        .withArray("tasks")
        .add(Fixtures.object("{\"id\":\"a\",\"status\":\"blocked\",\"version\":1}"));
    String explanation = "说明".repeat(2475) + "，但尚未证明原因。";
    var draft = policy.fallback("insufficient_evidence", explanation, "原因");
    policy.retainRuleObservations(draft, policy.risks(context));
    assertThat(draft.at("/result/summary").asText()).hasSizeLessThanOrEqualTo(5000);
    assertThat(draft.at("/result/limitations").toString().contains(explanation)).isTrue();
  }

  @Test
  void deterministicRiskSurvivesInsufficientEvidenceWithoutInventingReferences() {
    var context = Fixtures.context("risk_brief");
    context
        .withArray("tasks")
        .add(
            Fixtures.object(
                "{\"id\":\"task-a\",\"version\":3,\"status\":\"blocked\",\"due_at\":\"2026-10-04T00:00:00Z\"}"));
    var draft = policy.fallback("insufficient_evidence", "没有解释依据", "风险原因");
    policy.retainRuleObservations(draft, policy.risks(context));
    assertThat(draft.at("/result/summary").asText())
        .contains("TASK_OVERDUE", "TASK_BLOCKED", "task-a", "版本3");
    assertThat(draft.at("/result/outcome").asText()).isEqualTo("insufficient_evidence");
    assertThat(draft.at("/result/claims")).isEmpty();
    assertThat(draft.path("proposal_drafts")).isEmpty();
  }

  BusinessPolicy policy =
      new BusinessPolicy(
          Fixtures.JSON, Clock.fixed(Instant.parse("2026-10-05T00:00:00Z"), ZoneOffset.UTC));

  @Test
  void weeklyIntervalUsesShanghaiMondayHalfOpenBounds() {
    var context = Fixtures.context("weekly_report");
    ((com.fasterxml.jackson.databind.node.ObjectNode) context.path("input"))
        .put("week_start", "2026-10-05");
    context
        .withArray("confirmed_experiments")
        .add(
            Fixtures.object(
                "{\"confirmed_at\":\"2026-10-05T00:00:00+08:00\",\"source_id\":\""
                    + Fixtures.SOURCE
                    + "\",\"source_revision\":1}"));
    context
        .withArray("confirmed_experiments")
        .add(
            Fixtures.object(
                "{\"confirmed_at\":\"2026-10-12T00:00:00+08:00\",\"source_id\":\""
                    + Fixtures.SOURCE
                    + "\",\"source_revision\":1}"));
    assertThat(policy.preflight(context)).isNull();
    assertThat(context.path("confirmed_experiments")).hasSize(1);
  }

  @Test
  void invalidWeekStartIsNotGuessedByModel() {
    var context = Fixtures.context("weekly_report");
    ((com.fasterxml.jackson.databind.node.ObjectNode) context.path("input"))
        .put("week_start", "2026-10-06");
    assertThat(policy.preflight(context).at("/result/outcome").asText()).isEqualTo("needs_input");
  }

  @Test
  void overdueIsDeterministicAndCompletedTaskIsExcluded() {
    var context = Fixtures.context("risk_brief");
    context
        .withArray("tasks")
        .add(
            Fixtures.object(
                "{\"id\":\"a\",\"status\":\"blocked\",\"due_at\":\"2026-10-04T00:00:00Z\"}"));
    context
        .withArray("tasks")
        .add(
            Fixtures.object(
                "{\"id\":\"b\",\"status\":\"completed\",\"due_at\":\"2026-10-04T00:00:00Z\"}"));
    assertThat(policy.risks(context)).hasSize(2);
  }
}
