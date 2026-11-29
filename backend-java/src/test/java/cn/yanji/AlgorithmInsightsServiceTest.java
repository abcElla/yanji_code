package cn.yanji;

import static cn.yanji.core.Data.*;
import static org.junit.jupiter.api.Assertions.*;

import cn.yanji.service.AlgorithmInsightsService;
import java.util.*;
import org.junit.jupiter.api.Test;

class AlgorithmInsightsServiceTest {

  @Test
  void btaMemSupersedesOlderConflictingPolarityMemories() {
    var newer = map(
        "memory_id", "m2",
        "origin_kind", "mentor_feedback",
        "origin_id", "fb-2",
        "category", "ablation",
        "polarity", "consider",
        "lesson", "第2稿请补充跨场景消融对照实验",
        "observed_at", "2026-10-10T08:00:00Z",
        "observations", map("origin_subject", map("thesis_id", "t1")));
    var older = map(
        "memory_id", "m1",
        "origin_kind", "mentor_feedback",
        "origin_id", "fb-1",
        "category", "ablation",
        "polarity", "avoid",
        "lesson", "第1稿暂不要做消融实验",
        "observed_at", "2026-10-03T08:00:00Z",
        "observations", map("origin_subject", map("thesis_id", "t1")));

    var superseded = new ArrayList<Map<String, Object>>();
    var active = AlgorithmInsightsService.filterSupersededCandidates(
        List.of(older, newer), superseded);

    assertEquals(1, active.size());
    assertEquals("m2", active.get(0).get("memory_id"));
    assertEquals(1, superseded.size());
    assertEquals("m1", superseded.get(0).get("memory_id"));
    assertEquals("superseded", superseded.get(0).get("bta_status"));
  }
}
