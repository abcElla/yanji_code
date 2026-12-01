package cn.yanji.agent.model;

import java.util.function.Consumer;

/** Decodes only the summary JSON string as provider chunks arrive. */
public final class SummaryStream {
  private final StringBuilder raw = new StringBuilder();
  private int emitted;
  private final Consumer<String> sink;

  public SummaryStream(Consumer<String> sink) {
    this.sink = sink;
  }

  public void accept(String chunk) {
    raw.append(chunk);
    var match = java.util.regex.Pattern.compile("\\\"summary\\\"\\s*:\\s*\\\"").matcher(raw);
    if (!match.find()) return;
    StringBuilder value = new StringBuilder();
    for (int i = match.end(); i < raw.length(); i++) {
      char c = raw.charAt(i);
      if (c == '"') break;
      if (c == '\\') {
        if (++i >= raw.length()) break;
        char e = raw.charAt(i);
        switch (e) {
          case 'n' -> value.append('\n');
          case 'r' -> value.append('\r');
          case 't' -> value.append('\t');
          case 'u' -> {
            if (i + 4 >= raw.length()) {
              i = raw.length();
              break;
            }
            try {
              value.append((char) Integer.parseInt(raw.substring(i + 1, i + 5), 16));
            } catch (NumberFormatException ignored) {
            }
            i += 4;
          }
          default -> value.append(e);
        }
      } else value.append(c);
    }
    if (value.length() > emitted) {
      sink.accept(value.substring(emitted));
      emitted = value.length();
    }
  }
}
