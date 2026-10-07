package cn.yanji.agent.contract;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import java.text.Normalizer;
import java.util.HashSet;
import java.util.Set;
import java.util.regex.Pattern;

/** Checks fixed minimum repetition counts, not general semantic entailment. */
final class RepeatThresholdGuard {
  private static final Pattern MINIMUM =
      Pattern.compile(
          "(?:不少于|至少|最少|≥|>=)\\s*(?:独立)?(?:重复)?([0-9]+|[一二三四五六七八九十]+)\\s*次(?:的)?(?:独立)?(?:重复)?(?:实验|测量|验证)?");

  private RepeatThresholdGuard() {}

  static void validate(ObjectNode output, ArrayNode evidence) {
    Set<String> allowed = new HashSet<>();
    for (var row : evidence) collect(row.path("text").asText(), allowed);
    Set<String> requested = new HashSet<>();
    scan(output.path("result"), requested);
    for (var proposal : output.path("proposal_drafts")) {
      scan(proposal.path("reason"), requested);
      scan(proposal.path("payload"), requested);
    }
    if (!allowed.containsAll(requested))
      throw new AgentFailure("MODEL_OUTPUT_INVALID", "重复次数门槛缺少授权证据", false);
  }

  private static void scan(JsonNode value, Set<String> numbers) {
    if (value.isTextual()) collect(value.asText(), numbers);
    else if (value.isContainerNode())
      value
          .fields()
          .forEachRemaining(
              e -> {
                if (!"source_refs".equals(e.getKey())) scan(e.getValue(), numbers);
              });
    if (value.isArray()) for (var row : value) scan(row, numbers);
  }

  private static void collect(String text, Set<String> numbers) {
    var matcher = MINIMUM.matcher(Normalizer.normalize(text, Normalizer.Form.NFKC));
    while (matcher.find()) {
      // Ignore explicit rejection of a threshold and unrelated occurrence counts.
      String prefix = text.substring(Math.max(0, matcher.start() - 12), matcher.start());
      if (prefix.matches("(?s).*(?:不能将|不应将|不应要求|不要求|不必|无需|无须|并非要求)[^，。；;]*")) continue;
      if (!matcher.group().matches("(?s).*(?:重复|实验|测量|验证).*")) continue;
      String count = matcher.group(1);
      int ten = count.indexOf('十');
      String digits = "一二三四五六七八九";
      if (ten >= 0) {
        int tens = ten == 0 ? 1 : digits.indexOf(count.charAt(0)) + 1;
        int units = ten == count.length() - 1 ? 0 : digits.indexOf(count.charAt(ten + 1)) + 1;
        numbers.add(Integer.toString(tens * 10 + units));
      } else {
        int index = digits.indexOf(count);
        numbers.add(index >= 0 ? Integer.toString(index + 1) : count.replaceFirst("^0+(?!$)", ""));
      }
    }
  }
}
