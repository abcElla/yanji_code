package cn.yanji.agent;

import static org.assertj.core.api.Assertions.*;

import cn.yanji.agent.contract.AgentFailure;
import cn.yanji.agent.contract.OutputGuard;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import org.junit.jupiter.api.Test;

class OutputGuardTest {
  final OutputGuard guard =
      new OutputGuard(
          Fixtures.JSON, Clock.fixed(Instant.parse("2026-10-05T00:00:00Z"), ZoneOffset.UTC));

  @Test
  void addsTrustedAttemptAndAcceptsLocatedQuote() {
    var result =
        guard.prepare(Fixtures.answer(), Fixtures.context("research_qa"), Fixtures.evidence(), 3);
    assertThat(result.path("attempt").asInt()).isEqualTo(3);
  }

  @Test
  void rejectsInventedQuote() {
    var answer = Fixtures.answer();
    ((ObjectNode) answer.at("/result/claims/0/source_refs/0")).put("quote", "准确率99%");
    assertThatThrownBy(
            () -> guard.prepare(answer, Fixtures.context("research_qa"), Fixtures.evidence(), 1))
        .isInstanceOf(AgentFailure.class);
  }

  @Test
  void rejectsSourceOutsideSnapshot() {
    var context = Fixtures.context("research_qa");
    context.withArray("source_versions").removeAll();
    assertThatThrownBy(() -> guard.prepare(Fixtures.answer(), context, Fixtures.evidence(), 1))
        .isInstanceOf(AgentFailure.class);
  }

  @Test
  void rejectsUnauthorizedAction() {
    var answer = Fixtures.answer();
    answer.withArray("proposal_drafts").add(Fixtures.plan());
    assertThatThrownBy(
            () -> guard.prepare(answer, Fixtures.context("research_qa"), Fixtures.evidence(), 1))
        .isInstanceOf(AgentFailure.class);
  }

  @Test
  void fillsProposalMetadataFromContext() {
    var answer = Fixtures.answer();
    answer.withArray("proposal_drafts").add(Fixtures.plan());
    var out = guard.prepare(answer, Fixtures.planningContext(), Fixtures.evidence(), 1);
    assertThat(out.at("/proposal_drafts/0/target_student_id").asText()).isEqualTo(Fixtures.STUDENT);
    assertThat(out.at("/proposal_drafts/0/base_versions/0/version").asInt()).isEqualTo(1);
  }

  @Test
  void rejectsCyclicPlan() {
    var answer = Fixtures.answer();
    var plan = Fixtures.plan();
    ((ObjectNode) plan.at("/payload/tasks/0")).withArray("depends_on_local_keys").add("a");
    answer.withArray("proposal_drafts").add(plan);
    assertThatThrownBy(
            () -> guard.prepare(answer, Fixtures.planningContext(), Fixtures.evidence(), 1))
        .isInstanceOf(AgentFailure.class);
  }

  @Test
  void insufficientEvidenceCannotCarryProposal() {
    var answer = Fixtures.answer();
    ((ObjectNode) answer.path("result")).put("outcome", "insufficient_evidence");
    answer.withArray("proposal_drafts").add(Fixtures.plan());
    assertThatThrownBy(
            () -> guard.prepare(answer, Fixtures.planningContext(), Fixtures.evidence(), 1))
        .isInstanceOf(AgentFailure.class);
  }

  @Test
  void factualClaimMustHaveEvidence() {
    var answer = Fixtures.answer();
    ((ArrayNode) answer.at("/result/claims/0/source_refs")).removeAll();
    assertThatThrownBy(
            () -> guard.prepare(answer, Fixtures.context("research_qa"), Fixtures.evidence(), 1))
        .isInstanceOf(AgentFailure.class);
  }

  @Test
  void rejectsUnknownOutputFields() {
    var answer = Fixtures.answer();
    ((ObjectNode) answer.path("result")).put("created_tasks", true);
    assertThatThrownBy(
            () -> guard.prepare(answer, Fixtures.context("research_qa"), Fixtures.evidence(), 1))
        .isInstanceOf(AgentFailure.class);
  }

  @Test
  void rejectsMalformedTaskTypeRatherThanCoercingIt() {
    for (var value :
        java.util.List.of(
            Fixtures.JSON.nullNode(),
            Fixtures.JSON.createObjectNode(),
            Fixtures.JSON.createArrayNode(),
            Fixtures.JSON.getNodeFactory().numberNode(1))) {
      var answer = Fixtures.answer();
      var plan = Fixtures.plan();
      ((ObjectNode) plan.at("/payload/tasks/0")).set("type", value);
      answer.withArray("proposal_drafts").add(plan);
      assertThatThrownBy(
              () -> guard.prepare(answer, Fixtures.planningContext(), Fixtures.evidence(), 1))
          .isInstanceOf(AgentFailure.class);
    }
  }

  @Test
  void rejectsUnknownPayloadFields() {
    var answer = Fixtures.answer();
    var plan = Fixtures.plan();
    ((ObjectNode) plan.path("payload")).put("execute_now", true);
    answer.withArray("proposal_drafts").add(plan);
    assertThatThrownBy(
            () -> guard.prepare(answer, Fixtures.planningContext(), Fixtures.evidence(), 1))
        .isInstanceOf(AgentFailure.class);
  }
}
