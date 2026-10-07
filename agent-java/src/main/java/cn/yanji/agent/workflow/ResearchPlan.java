package cn.yanji.agent.workflow;

import java.util.List;

public record ResearchPlan(String goal, List<Query> queries) {
  public ResearchPlan {
    queries = List.copyOf(queries);
  }

  public record Query(String query, String reason) {}
}
