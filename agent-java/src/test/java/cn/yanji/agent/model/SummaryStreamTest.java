package cn.yanji.agent.model;

import static org.assertj.core.api.Assertions.*;

import org.junit.jupiter.api.Test;

class SummaryStreamTest {
  @Test
  void incrementalSummaryDecodesEscapesWithoutLeakingJson() {
    var received = new StringBuilder();
    var decoder = new SummaryStream(received::append);
    decoder.accept("{\"result\":{\"summary\":\"你好");
    assertThat(received.toString()).isEqualTo("你好");
    decoder.accept("\\n世界\\u4f60");
    assertThat(received.toString()).isEqualTo("你好\n世界你");
    decoder.accept("\\\"好\\\"\",\"claims\":[]}}");
    assertThat(received.toString()).isEqualTo("你好\n世界你\"好\"");
  }

  @Test
  void splitEscapeAndUnicodeRemainPendingUntilComplete() {
    var received = new StringBuilder();
    var decoder = new SummaryStream(received::append);
    decoder.accept("{\"summary\":\"\\u4");
    assertThat(received.toString()).isEmpty();
    decoder.accept("f60\\");
    assertThat(received.toString()).isEqualTo("你");
    decoder.accept("n下文\"}");
    assertThat(received.toString()).isEqualTo("你\n下文");
  }
}
