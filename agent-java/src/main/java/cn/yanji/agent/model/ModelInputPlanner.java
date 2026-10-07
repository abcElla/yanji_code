package cn.yanji.agent.model;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.node.*;
import java.util.List;

/** Builds the provider input without changing the authorized backend snapshot. */
public final class ModelInputPlanner {
  private ModelInputPlanner() {}

  public static ObjectNode prepare(ObjectNode context, ArrayNode evidence, ArrayNode risks) {
    ObjectNode selected = context.deepCopy();
    if ("weekly_report".equals(context.path("kind").asText())) {
      selected.removeAll();
      for (String key :
          List.of("schema_version", "kind", "input", "allowed_actions", "existing_report_version"))
        if (context.has(key)) selected.set(key, context.get(key).deepCopy());
      for (String key : List.of("confirmed_experiments", "confirmed_notes")) {
        ArrayNode rows = selected.putArray(key);
        for (JsonNode row : context.path(key)) {
          ObjectNode anchor = row.deepCopy();
          rows.add(anchor);
          boolean citable = false;
          for (JsonNode chunk : evidence)
            if (chunk.path("source_id").equals(row.path("source_id"))
                && chunk.path("source_revision").equals(row.path("source_revision")))
              citable = true;
          anchor.put("has_citable_evidence", citable);
          var fields = row.fields();
          while (fields.hasNext()) {
            var field = fields.next();
            if (List.of("id", "paper_id", "confirmed_at", "source_id", "source_revision")
                .contains(field.getKey())) continue;
            if (!field.getValue().isTextual() || field.getValue().asText().isBlank()) continue;
            for (JsonNode chunk : evidence) {
              if (chunk.path("source_id").equals(row.path("source_id"))
                  && chunk.path("source_revision").equals(row.path("source_revision"))
                  && chunk.path("text").asText().contains(field.getValue().asText())) {
                anchor.remove(field.getKey());
                break;
              }
            }
          }
        }
      }
    }
    ObjectNode input = JsonNodeFactory.instance.objectNode();
    input.set("context", selected);
    input.set("evidence", evidence.deepCopy());
    input.set("rule_risks", risks.deepCopy());
    return input;
  }
}
