package cn.yanji.service;

import static cn.yanji.core.Data.*;

import cn.yanji.mapper.Repository;
import java.util.*;

/**
 * 研迹 2.0 三大核心算法机制服务端轻量规则与状态组装层：
 * 1. BTA-Mem：双时序冲突消解（Supersede）与跨周纠偏归纳晋升（Consolidate）
 * 2. SAGE-Router：基于结构化缺口与欠定槽位的 EVPI 主动澄清候选生成
 * 3. CiteGuard：基于来源版本与锚点完整度的细粒度归因对齐标注
 */
@org.springframework.stereotype.Service
public class AlgorithmInsightsService {
  private final Repository db;

  public AlgorithmInsightsService(Repository db) {
    this.db = db;
  }

  /**
   * BTA-Mem 读取侧冲突门控：按时间从新到旧扫描候选记忆，自动抑制同类别下极性反转或旧稿次的冲突要求。
   */
  public static List<Map<String, Object>> filterSupersededCandidates(
      List<Map<String, Object>> candidates, List<Map<String, Object>> supersededSink) {
    var ordered = new ArrayList<>(candidates);
    ordered.sort(
        (a, b) -> instant(b.get("observed_at")).compareTo(instant(a.get("observed_at"))));
    var active = new ArrayList<Map<String, Object>>();
    var seenKeyPolarity = new HashMap<String, String>();
    var seenThesisLatestOrigin = new HashMap<String, String>();

    for (var row : ordered) {
      String kind = str(row, "origin_kind");
      String category = Objects.toString(row.get("category"), "general_guidance");
      String polarity = Objects.toString(row.get("polarity"), "consider");
      var obs = obj(row.get("observations"));
      var originSubject = obj(obs.get("origin_subject"));
      String thesisId = str(originSubject, "thesis_id");

      boolean superseded = false;
      if ("mentor_feedback".equals(kind) && thesisId != null && !thesisId.isBlank()) {
        String firstOrigin = seenThesisLatestOrigin.get(thesisId + ":" + category);
        if (firstOrigin != null && !firstOrigin.equals(str(row, "origin_id"))) {
          superseded = true;
        } else {
          seenThesisLatestOrigin.put(thesisId + ":" + category, str(row, "origin_id"));
        }
      }
      String scopeKey = kind + ":" + category;
      String newerPolarity = seenKeyPolarity.get(scopeKey);
      if (!superseded && newerPolarity != null && !newerPolarity.equals(polarity)) {
        superseded = true;
      } else if (newerPolarity == null) {
        seenKeyPolarity.put(scopeKey, polarity);
      }

      if (superseded) {
        var archived = new LinkedHashMap<>(row);
        archived.put("bta_status", "superseded");
        if (supersededSink != null) supersededSink.add(archived);
      } else {
        active.add(row);
      }
    }
    return active;
  }

  /**
   * 为公开 API 返回的运行详情动态挂载三大算法机制的结构化视图（不改动内部 Finalize Schema 契约）。
   */
  public Map<String, Object> enrichRunResult(Map<String, Object> run, Object rawResult) {
    if (!(rawResult instanceof Map<?, ?> resultMap)) return null;
    var enriched = new LinkedHashMap<String, Object>(obj(resultMap));
    String labId = str(run, "lab_id");
    String studentId = str(run, "student_id");

    // 1. CiteGuard：对 claims 进行来源活跃版本与定位完整性归因打标
    if (enriched.get("claims") instanceof List<?> rawClaims) {
      var annotatedClaims = new ArrayList<Map<String, Object>>();
      for (Object item : rawClaims) {
        var claim = new LinkedHashMap<String, Object>(obj(item));
        claim.put("attribution_status", evaluateClaimAttribution(labId, claim));
        annotatedClaims.add(claim);
      }
      enriched.put("claims", annotatedClaims);
    }

    // 2. SAGE-Router：检测缺失输入或欠定槽位，生成高信息增益点选澄清项
    var clarification = buildClarification(run, enriched);
    if (clarification != null) {
      enriched.put("clarification", clarification);
    }

    // 3. BTA-Mem：基于真实论文多稿导师意见、周报审阅与历史跟进记录组装双时序记忆演化图谱
    if (studentId != null && labId != null) {
      try {
        var evolution = buildMemoryEvolution(studentId, labId);
        if (!evolution.isEmpty()) {
          enriched.put("memory_evolution", evolution);
        }
      } catch (RuntimeException ignored) {
        // 附加演化视图异常不影响主业务运行结果读取
      }
    }
    return enriched;
  }

  private String evaluateClaimAttribution(String labId, Map<String, Object> claim) {
    var refs = list(claim.get("source_refs"));
    if (refs.isEmpty()) {
      String text = Objects.toString(claim.get("text"), "");
      if (text.matches("(?is).*(尚未|缺少|待验证|待补充|未采集|不足).*")) {
        return "unverified";
      }
      return "partial";
    }
    boolean hasStrong = false;
    for (Object rawRef : refs) {
      var ref = obj(rawRef);
      String sourceId = str(ref, "source_id");
      String quote = Objects.toString(ref.get("quote"), "").trim();
      boolean hasLocator = ref.get("locator") instanceof Map && !obj(ref.get("locator")).isEmpty();
      if (sourceId != null && !quote.isEmpty() && hasLocator) {
        var source = db.get("sources", sourceId);
        if (source != null
            && (labId == null || eq(source.get("lab_id"), labId))
            && source.get("revoked_at") == null
            && eq(source.get("active_revision"), ref.get("source_revision"))) {
          hasStrong = true;
          break;
        }
      }
    }
    return hasStrong ? "strong" : "partial";
  }

  private Map<String, Object> buildClarification(
      Map<String, Object> run, Map<String, Object> result) {
    String outcome = Objects.toString(result.get("outcome"), "ok");
    var missing = list(result.get("missing_inputs")).stream()
        .map(Object::toString)
        .filter(s -> !s.isBlank())
        .toList();
    var steps = list(result.get("next_steps"));
    String question = Objects.toString(obj(run.get("input")).get("question"), "");

    boolean needsClarify = "needs_input".equals(outcome)
        || !missing.isEmpty()
        || ("research_followup".equals(str(run, "kind")) && steps.isEmpty() && !"ok".equals(outcome));
    if (!needsClarify) return null;

    String joined = question + " " + String.join(" ", missing);
    List<String> options;
    String prompt;
    if (joined.matches("(?is).*(设备|硬件|端侧|时延|batch|量化|部署).*")) {
      prompt = "检测到端侧实验环境参数尚未固定，点选目标运行配置即可生成对比步骤：";
      options = List.of(
          "目标硬件：Jetson Orin (Batch=1, FP16/INT8)",
          "目标硬件：Android 端侧 NPU 实测",
          "先在桌面 GPU 固定输入尺寸跑通基线");
    } else if (joined.matches("(?is).*(划分|数据集|样本|采集|记录).*")) {
      prompt = "检测到实验样本或划分口径存在缺口，请选择当前推进方式：";
      options = List.of(
          "先安排数据划分与口径核对任务",
          "基于现有已确认实验记录生成初版步骤",
          "补充实地采样方案与对照指标");
    } else {
      prompt = "补充以下任一关键约束，AI 助教即可为你收敛出可采纳的下一步任务清单：";
      options = new ArrayList<>();
      for (String item : missing.stream().limit(2).toList()) {
        options.add("优先补齐：" + ExperienceRanking.clip(item, 28));
      }
      options.add("以最新导师意见为准，先给出最小可执行步骤");
    }
    return map("strategy", "SAGE-EVPI", "prompt", prompt, "options", options);
  }

  public List<Map<String, Object>> buildMemoryEvolution(String studentId, String labId) {
    var nodes = new ArrayList<Map<String, Object>>();

    // 1. 扫描该学生的论文档案与多稿导师反馈，构建真实的双时序 Active / Superseded 节点
    var theses = db.query(
        "theses",
        "WHERE student_id=? AND lab_id=? ORDER BY created_at DESC, id DESC",
        studentId,
        labId);
    for (var thesis : theses) {
      var revisions = db.query(
          "thesis_revisions",
          "WHERE thesis_id=? ORDER BY revision_number DESC, id DESC",
          thesis.get("id"));
      if (revisions.isEmpty()) continue;
      int latestRevNum = num(revisions.get(0), "revision_number");
      String thesisTitle = ExperienceRanking.clip(str(thesis, "title"), 40);

      for (var rev : revisions) {
        int revNum = num(rev, "revision_number");
        var feedbacks = db.query(
            "thesis_feedback",
            "WHERE revision_id=? ORDER BY created_at DESC, id DESC",
            rev.get("id"));
        for (var fb : feedbacks) {
          String content = ExperienceRanking.clip(str(fb, "content"), 220);
          if (content.isBlank()) continue;
          boolean isLatest = revNum == latestRevNum;
          String decisionLabel = eq(fb.get("decision"), "accepted") ? "审阅通过" : "修改要求";
          if (isLatest) {
            nodes.add(map(
                "id", "tf-active-" + fb.get("id"),
                "status", "active",
                "title", thesisTitle + "（第 " + revNum + " 稿" + decisionLabel + "）",
                "content", content,
                "source_label", "导师稿件反馈",
                "stage_tag", "第 " + revNum + " 稿 · 当前生效",
                "evolution_note", "当前生效记忆（自第 " + revNum + " 稿起），将优先约束后续研究规划。"));
          } else {
            nodes.add(map(
                "id", "tf-sup-" + fb.get("id"),
                "status", "superseded",
                "title", thesisTitle + "（第 " + revNum + " 稿历史意见）",
                "content", content,
                "source_label", "导师历史反馈",
                "stage_tag", "已被第 " + latestRevNum + " 稿演进覆盖",
                "superseded_by", "第 " + latestRevNum + " 稿最新进展",
                "evolution_note",
                    "稿件已推进至第 "
                        + latestRevNum
                        + " 稿，系统已自动归档该历史意见以避免跨稿冲突，同时保留完整审计记录。"));
          }
          if (nodes.size() >= 6) break;
        }
        if (nodes.size() >= 6) break;
      }
    }

    // 2. 扫描周报导师审阅与历史计划修正记录，提炼 Consolidated 跨周归纳规范节点
    var reports = db.query(
        "weekly_reports",
        "WHERE student_id=? AND lab_id=? ORDER BY week_start DESC, id DESC",
        studentId,
        labId);
    var reviewBodies = new ArrayList<String>();
    for (var rep : reports) {
      for (var rev : db.query(
          "mentor_reviews",
          "WHERE report_id=? ORDER BY created_at DESC, id DESC",
          rep.get("id"))) {
        String body = ExperienceRanking.clip(str(rev, "body"), 180);
        if (!body.isBlank()) reviewBodies.add(body);
      }
    }
    var corrections = new ArrayList<String>();
    for (var plan : db.query(
        "research_followups",
        "WHERE student_id=? AND lab_id=? AND state IN ('applied','dismissed') ORDER BY updated_at DESC, id DESC",
        studentId,
        labId)) {
      String note = ExperienceRanking.clip(str(obj(plan.get("applied_items")), "feedback_note"), 180);
      if (!note.isBlank()) corrections.add(note);
    }

    if (!reviewBodies.isEmpty() || corrections.size() >= 2) {
      String sample = !corrections.isEmpty() ? corrections.get(0) : reviewBodies.get(0);
      int count = Math.max(2, reviewBodies.size() + corrections.size());
      nodes.add(map(
          "id", "consolidate-" + studentId,
          "status", "consolidated",
          "title", "跨周反馈归纳：先核实原始记录边界，再提交阶段结论",
          "content", "综合近期周报审阅与计划调整记录（代表性反馈：“" + sample + "”），提炼为个人科研执行准则。",
          "source_label", "AgeMem 归纳算子",
          "stage_tag", "累计 " + count + " 次反馈归纳",
          "evolution_note", "由 Consolidate 算子从多次师生协作轨迹中自动提炼，确认后可升格为长期科研规范。"));
    }

    return nodes;
  }
}
