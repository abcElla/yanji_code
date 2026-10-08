package cn.yanji.agent;

import static org.assertj.core.api.Assertions.assertThat;

import cn.yanji.agent.contract.EvidenceCitations;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ObjectNode;
import java.time.Clock;
import org.junit.jupiter.api.Test;

class ReadableSummaryTest {
  @Test
  void rawDecisionIsReadableWithoutInventingMentorApproval() {
    var output = Fixtures.answer();
    var claim = (ObjectNode) output.at("/result/claims/0");
    claim.put("text", "changes_requested");
    var ref = (ObjectNode) claim.at("/source_refs/0");
    ref.put("quote", "changes_requested");
    ref.set("locator", Fixtures.object("{\"kind\":\"record_field\",\"field\":\"decision\"}"));
    EvidenceCitations.constrainSummary(output, Fixtures.context("research_qa"), Clock.systemUTC());
    assertThat(output.at("/result/summary").asText())
        .contains("原文标记", "要求修改")
        .doesNotContain("导师意见")
        .doesNotContain("changes_requested");
    assertThat(output.at("/result/claims/0/source_refs/0/quote").asText())
        .isEqualTo("changes_requested");
  }

  @Test
  void openingQuestionDoesNotPretendToBeAnExperimentReview() throws Exception {
    var mapper = new ObjectMapper();
    var context = mapper.createObjectNode().put("kind", "research_qa");
    ObjectNode output =
        (ObjectNode)
            mapper.readTree(
                "{\"result\":{\"outcome\":\"ok\",\"claims\":[],\"missing_inputs\":[\"研究问题\"]}}");
    EvidenceCitations.constrainSummary(output, context, Clock.systemUTC());
    assertThat(output.at("/result/summary").asText())
        .doesNotContain("实验目的", "实验已经完成")
        .contains("需要补充", "确认");
  }

  @Test
  void allResearchSummariesUsePlainLanguageWithoutSnapshotJargon() throws Exception {
    var mapper = new ObjectMapper();
    for (String kind : new String[] {"stage_plan", "risk_brief", "research_qa", "paper_guide"}) {
      var context = mapper.createObjectNode().put("kind", kind);
      context.putObject("stage").put("title", "开题准备");
      context.putObject("paper").put("title", "图像分类方法");
      context.putArray("tasks");
      ObjectNode output =
          (ObjectNode) mapper.readTree("{\"result\":{\"outcome\":\"ok\",\"claims\":[]}}");
      EvidenceCitations.constrainSummary(output, context, Clock.systemUTC());
      assertThat(output.at("/result/summary").asText())
          .doesNotContain("授权", "快照", "事实条目", "规则引用", "核验");
    }
  }
}
