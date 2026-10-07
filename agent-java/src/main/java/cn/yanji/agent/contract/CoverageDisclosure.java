package cn.yanji.agent.contract;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import java.util.List;

/** Scope notices are trusted snapshot metadata, never model claims or invented citations. */
public final class CoverageDisclosure {
  private CoverageDisclosure() {}

  public static void apply(ObjectNode output, ObjectNode context) {
    ObjectNode result = (ObjectNode) output.path("result");
    JsonNode coverage = context.path("record_coverage");
    boolean truncated =
        context.path("source_scope_truncated").asBoolean()
            || coverage.path("source_scope_truncated").asBoolean()
            || coverage.path("excluded_by_source_limit").asInt() > 0;
    boolean partial =
        coverage.path("partial").asBoolean()
            || coverage.path("omitted_records").asInt() > 0
            || truncated;
    String recordNotice = "";
    if (partial) {
      recordNotice =
          "记录覆盖范围：后端候选共"
              + count(coverage, "total_records")
              + "条已确认记录，内联"
              + count(coverage, "included_records")
              + "条，省略"
              + count(coverage, "omitted_records")
              + "条。本次仅依据检索到的内联材料整理，省略记录未补读，不能视为完整记录总结。";
      if (truncated) recordNotice += "授权来源受到来源上限限制，不能保证补读全部省略记录。";
      else if (coverage.has("omitted_records_searchable")
          && !coverage.path("omitted_records_searchable").asBoolean())
        recordNotice += "后端未保证省略记录可补读。";
      result.withArray("limitations").add(recordNotice);
      if ("weekly_report".equals(context.path("kind").asText())
          && "ok".equals(result.path("outcome").asText()))
        result.put("summary", recordNotice + "周报草稿仅选取关键事实，提交前需人工核对。");
      else result.put("summary", recordNotice + "\n" + result.path("summary").asText());
    }
    String paperNotice = "";
    if ("paper_guide".equals(context.path("kind").asText())) {
      JsonNode stats = context.path("retrieval_coverage");
      paperNotice =
          stats.path("stats_available").asBoolean()
              ? "文献检索范围：本次取得"
                  + count(stats, "included_chunks")
                  + "/"
                  + count(stats, "eligible_chunks")
                  + "个授权分块；"
                  + (stats.path("coverage_complete").asBoolean() ? "检索返回全部候选分块，" : "仍有候选分块未覆盖，")
                  + "导读只选取部分原文摘录，未覆盖全文阅读与结论验证。"
              : "文献检索未提供完整覆盖统计；导读只选取检索材料中的部分原文摘录，未覆盖全文阅读与结论验证。";
      result.put("summary", result.path("summary").asText() + "\n" + paperNotice);
      result.withArray("limitations").add(paperNotice);
    }
    for (JsonNode node : output.path("proposal_drafts")) {
      ObjectNode proposal = (ObjectNode) node;
      if (!recordNotice.isEmpty())
        proposal.put("reason", recordNotice + "\n" + proposal.path("reason").asText());
      if (!recordNotice.isEmpty()
          && "weekly_report.draft".equals(proposal.path("action_type").asText())) {
        // The public payload has no coverage field. Keep the notice in one existing text item,
        // so it survives approval/save; do not forge a source ref for snapshot metadata.
        for (String section : List.of("done_items", "issues", "next_plan", "help_needed")) {
          JsonNode rows = proposal.path("payload").path(section);
          if (!rows.isEmpty()) {
            ObjectNode first = (ObjectNode) rows.get(0);
            first.put("text", recordNotice + "\n" + first.path("text").asText());
            break;
          }
        }
      }
      if (!paperNotice.isEmpty()
          && "reading_note.draft".equals(proposal.path("action_type").asText())) {
        ArrayNode questions = ((ObjectNode) proposal.path("payload")).withArray("questions");
        if (questions.isEmpty()) questions.add(paperNotice);
        else questions.set(0, questions.textNode(paperNotice + "\n" + questions.get(0).asText()));
      }
    }
  }

  private static String count(JsonNode object, String field) {
    JsonNode value = object.path(field);
    return value.isIntegralNumber() && value.canConvertToInt() && value.asInt() >= 0
        ? value.asText()
        : "（未提供）";
  }
}
