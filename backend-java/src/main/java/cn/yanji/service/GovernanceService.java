package cn.yanji.service;

import static cn.yanji.core.Data.*;

import cn.yanji.mapper.Repository;
import jakarta.annotation.PostConstruct;
import java.io.ByteArrayInputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Timestamp;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.*;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * 研迹 3.0 科研治理核心服务：
 * 1. 导师实时研究宪章（防偏题红线）+ 交稿前导师分身预审与实验库交叉查账
 * 2. 课题组师兄师姐脱敏典范库（与现有导师科研指导库共同沉淀组内经验）
 * 3. 多视角盲审/答辩模拟拷问（方法论审稿人 / 数据核验官 / 导师视角）
 * 4. 导师端全组科研状态雷达与本周组会重点议程
 */
@org.springframework.stereotype.Service
public class GovernanceService {
  private final ExtensionTableRouter jdbc;
  private final Repository db;
  private final Access access;
  private final IdentityService identity;
  private final CollaborationDetails details;

  public GovernanceService(
      JdbcTemplate jdbc, Repository db, Access access, IdentityService identity) {
    var router = new ExtensionTableRouter(jdbc);
    this.jdbc = router;
    this.db = db;
    this.access = access;
    this.identity = identity;
    this.details = new CollaborationDetails(router);
    ensureTables();
  }

  @org.springframework.beans.factory.annotation.Autowired
  public GovernanceService(
      ExtensionTableRouter router,
      Repository db,
      Access access,
      IdentityService identity,
      CollaborationDetails details) {
    this.jdbc = router;
    this.db = db;
    this.access = access;
    this.identity = identity;
    this.details = details;
    ensureTables();
  }

  @PostConstruct
  public void ensureTables() {
    jdbc.registerAndResolve(
        "research_charters",
        "CREATE TABLE IF NOT EXISTS research_charters ("
            + "id VARCHAR(36) PRIMARY KEY, "
            + "lab_id VARCHAR(64) NOT NULL, "
            + "student_id VARCHAR(64) NOT NULL, "
            + "thesis_id VARCHAR(64) NOT NULL UNIQUE, "
            + "title VARCHAR(200) NOT NULL, "
            + "focus_direction TEXT NOT NULL, "
            + "red_lines TEXT NOT NULL, "
            + "version INT NOT NULL DEFAULT 1, "
            + "updated_by VARCHAR(64) NOT NULL, "
            + "updated_at TIMESTAMP NOT NULL)");
    jdbc.registerAndResolve(
        "lab_exemplars",
        "CREATE TABLE IF NOT EXISTS lab_exemplars ("
            + "id VARCHAR(36) PRIMARY KEY, "
            + "lab_id VARCHAR(64) NOT NULL, "
            + "category VARCHAR(40) NOT NULL, "
            + "title VARCHAR(200) NOT NULL, "
            + "anonymous_source VARCHAR(120) NOT NULL, "
            + "takeaway TEXT NOT NULL, "
            + "excerpt TEXT NOT NULL, "
            + "curated_by VARCHAR(64) NOT NULL, "
            + "created_at TIMESTAMP NOT NULL)");
    jdbc.registerAndResolve(
        "lab_tardiness",
        "CREATE TABLE IF NOT EXISTS lab_tardiness ("
            + "id VARCHAR(36) PRIMARY KEY, "
            + "lab_id VARCHAR(64) NOT NULL, "
            + "student_id VARCHAR(64) NOT NULL, "
            + "mentor_id VARCHAR(64) NOT NULL, "
            + "occurred_at VARCHAR(40) NOT NULL, "
            + "note TEXT, "
            + "created_at TIMESTAMP NOT NULL)");
    jdbc.registerAndResolve(
        "lab_word_reports",
        "CREATE TABLE IF NOT EXISTS lab_word_reports ("
            + "id VARCHAR(36) PRIMARY KEY, "
            + "lab_id VARCHAR(64) NOT NULL, "
            + "student_id VARCHAR(64) NOT NULL, "
            + "week_label VARCHAR(40) NOT NULL, "
            + "file_name VARCHAR(255) NOT NULL, "
            + "stored_path VARCHAR(500) NOT NULL, "
            + "extracted_summary TEXT NOT NULL, "
            + "extracted_done TEXT, "
            + "extracted_issues TEXT, "
            + "extracted_next TEXT, "
            + "status VARCHAR(32) NOT NULL DEFAULT 'submitted', "
            + "mentor_reply TEXT, "
            + "replied_by VARCHAR(64), "
            + "replied_at TIMESTAMP NULL, "
            + "created_at TIMESTAMP NOT NULL)");
    jdbc.registerAndResolve(
        "research_plan_cards",
        "CREATE TABLE IF NOT EXISTS research_plan_cards ("
            + "id VARCHAR(36) PRIMARY KEY, "
            + "lab_id VARCHAR(64) NOT NULL, "
            + "student_id VARCHAR(64) NOT NULL, "
            + "sort_order INT NOT NULL DEFAULT 0, "
            + "title VARCHAR(200) NOT NULL, "
            + "description TEXT, "
            + "status VARCHAR(32) NOT NULL DEFAULT 'not_started', "
            + "mentor_suggestion TEXT, "
            + "mentor_id VARCHAR(64), "
            + "suggestion_status VARCHAR(32) NOT NULL DEFAULT 'none', "
            + "created_at TIMESTAMP NOT NULL, "
            + "updated_at TIMESTAMP NOT NULL)");
    jdbc.registerAndResolve(
        "student_resource_events",
        "CREATE TABLE IF NOT EXISTS student_resource_events ("
            + "id VARCHAR(36) PRIMARY KEY, "
            + "lab_id VARCHAR(64) NOT NULL, "
            + "student_id VARCHAR(64) NOT NULL, "
            + "resource_type VARCHAR(32) NOT NULL, "
            + "resource_id VARCHAR(64) NOT NULL, "
            + "resource_title VARCHAR(255) NOT NULL, "
            + "action VARCHAR(32) NOT NULL, "
            + "created_at TIMESTAMP NOT NULL)");
  }

  private Map<String, Object> loadThesisWithAccess(String actor, String thesisId, boolean mentorOnly) {
    var thesis = access.found(db.get("theses", thesisId));
    String labId = str(thesis, "lab_id");
    String studentId = str(thesis, "student_id");
    if (mentorOnly) {
      require(access.member(actor, labId, "mentor"), 403, "FORBIDDEN", "只有导师可以编辑课题方向要求");
      access.student(actor, studentId, labId, true);
    } else if (!eq(actor, studentId)) {
      access.student(actor, studentId, labId, true);
    } else {
      require(access.member(actor, labId, null), 403, "FORBIDDEN", "无权查看该论文档案");
    }
    return thesis;
  }

  private String userDisplayName(String userId) {
    if (userId == null || userId.isBlank()) return "导师";
    var user = db.get("users", userId);
    if (user == null) return "导师";
    String name = str(user, "display_name");
    return (name != null && !name.isBlank()) ? name : Objects.toString(user.get("username"), "导师");
  }

  private List<Map<String, Object>> labGuidanceRules(String labId) {
    var out = new ArrayList<Map<String, Object>>();
    for (var row : db.query("stage_rule_sets", "WHERE lab_id=? ORDER BY effective_at DESC", labId)) {
      var rules = obj(row.get("rules_json"));
      if (rules.isEmpty()) continue;
      out.add(map(
          "id", row.get("id"),
          "title", Objects.toString(rules.get("title"), "课题组科研指导"),
          "phase", Objects.toString(rules.get("phase"), "通用要求"),
          "content", Objects.toString(rules.get("content"), ""),
          "requirements", list(rules.get("requirements"))));
    }
    return out;
  }

  /** 读取论文对应的导师最新研究方向宪章；若尚未手动编辑，则根据已有批注与阶段目标生成初始视图 */
  public Map<String, Object> getCharter(String actor, String thesisId) {
    var thesis = loadThesisWithAccess(actor, thesisId, false);
    String labId = str(thesis, "lab_id");
    String studentId = str(thesis, "student_id");
    var rows =
        jdbc.queryForList("SELECT * FROM research_charters WHERE thesis_id = ?", thesisId);
    if (!rows.isEmpty()) {
      var r = rows.get(0);
      return map(
          "id", r.get("id"),
          "thesis_id", thesisId,
          "lab_id", labId,
          "student_id", studentId,
          "title", r.get("title"),
          "focus_direction", r.get("focus_direction"),
          "red_lines", r.get("red_lines"),
          "version", ((Number) r.get("version")).intValue(),
          "updated_by_name", userDisplayName(Objects.toString(r.get("updated_by"), "")),
          "updated_at", r.get("updated_at").toString(),
          "custom_locked", true,
          "guidance_count", labGuidanceRules(labId).size());
    }

    // 根据最新导师稿件反馈与活跃阶段生成默认初始方向
    String latestFeedback = "";
    var revs = db.query("thesis_revisions", "WHERE thesis_id=? ORDER BY revision_number DESC", thesisId);
    for (var rev : revs) {
      var fbs = db.query("thesis_feedback", "WHERE revision_id=? ORDER BY created_at DESC", rev.get("id"));
      if (!fbs.isEmpty()) {
        latestFeedback = Objects.toString(fbs.get(0).get("content"), "");
        break;
      }
    }
    String defaultDirection =
        latestFeedback.isBlank()
            ? "围绕《" + str(thesis, "title") + "》聚焦核心研究问题，先完成前置数据与方法验证，再推进结论写作。"
            : latestFeedback;
    String defaultRedLines =
        "1. 紧扣当前阶段目标，不擅自更换研究问题或扩题；\n"
            + "2. 明确区分预设/模拟输入与实地采集结果，结论不超出数据边界；\n"
            + "3. 关键前置任务未验收前，不在正文中声称已完成实地验证。";
    return map(
        "id", null,
        "thesis_id", thesisId,
        "lab_id", labId,
        "student_id", studentId,
        "title", "当前阶段研究方向与边界",
        "focus_direction", defaultDirection,
        "red_lines", defaultRedLines,
        "version", 1,
        "updated_by_name", "导师默认基线",
        "updated_at", now(),
        "custom_locked", false,
        "guidance_count", labGuidanceRules(labId).size());
  }

  /** 导师实时编辑并锁定最新研究方向与防偏题红线 */
  public Map<String, Object> upsertCharter(String actor, String thesisId, Map<String, Object> body) {
    var thesis = loadThesisWithAccess(actor, thesisId, true);
    String labId = str(thesis, "lab_id");
    String studentId = str(thesis, "student_id");
    String focus = Objects.toString(body.get("focus_direction"), "").trim();
    String redLines = Objects.toString(body.get("red_lines"), "").trim();
    String title = Objects.toString(body.get("title"), "导师最新研究方向要求").trim();
    require(!focus.isEmpty(), 422, "VALIDATION_ERROR", "请填写当前核心研究方向");
    if (redLines.isEmpty()) {
      redLines = "紧扣上述研究方向推进，结论与实验数据口径保持一致。";
    }
    var existing =
        jdbc.queryForList("SELECT id, version FROM research_charters WHERE thesis_id = ?", thesisId);
    Timestamp ts = Timestamp.from(Instant.now());
    if (existing.isEmpty()) {
      String id = uid();
      jdbc.update(
          "INSERT INTO research_charters (id, lab_id, student_id, thesis_id, title, focus_direction, red_lines, version, updated_by, updated_at) "
              + "VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?, ?)",
          id, labId, studentId, thesisId, title, focus, redLines, actor, ts);
    } else {
      int nextVer = ((Number) existing.get(0).get("version")).intValue() + 1;
      jdbc.update(
          "UPDATE research_charters SET title=?, focus_direction=?, red_lines=?, version=?, updated_by=?, updated_at=? WHERE thesis_id=?",
          title, focus, redLines, nextVer, actor, ts, thesisId);
    }
    return getCharter(actor, thesisId);
  }

  /** 列出当前用户所属实验室的共享知识库（支持关键词与分类过滤）及导师通用科研指导 */
  public Map<String, Object> listExemplars(String actor, String requestedLabId) {
    return listExemplars(actor, requestedLabId, null, null);
  }

  public Map<String, Object> listExemplars(
      String actor, String requestedLabId, String keyword, String category) {
    var labs =
        identity.memberships(actor).stream()
            .filter(m -> !Boolean.FALSE.equals(m.get("active")))
            .map(m -> str(m, "lab_id"))
            .filter(Objects::nonNull)
            .distinct()
            .toList();
    require(!labs.isEmpty(), 403, "FORBIDDEN", "加入实验室后可查看组内共享知识库");
    String labId = (requestedLabId != null && !requestedLabId.isBlank()) ? requestedLabId : labs.get(0);
    require(labs.contains(labId), 403, "FORBIDDEN", "不能查看其他实验室的知识库");

    var rows =
        jdbc.queryForList(
            "SELECT * FROM lab_exemplars WHERE lab_id = ? ORDER BY created_at DESC", labId);
    String kw = keyword == null ? "" : keyword.trim().toLowerCase(Locale.ROOT);
    String cat = category == null ? "" : category.trim().toLowerCase(Locale.ROOT);
    var items = new ArrayList<Map<String, Object>>();
    for (var r : rows) {
      String rCat = Objects.toString(r.get("category"), "weekly_report");
      String title = Objects.toString(r.get("title"), "");
      String takeaway = Objects.toString(r.get("takeaway"), "");
      String excerpt = Objects.toString(r.get("excerpt"), "");
      if (!cat.isEmpty() && !"all".equals(cat) && !cat.equalsIgnoreCase(rCat)) {
        continue;
      }
      if (!kw.isEmpty()
          && !(title + " " + takeaway + " " + excerpt).toLowerCase(Locale.ROOT).contains(kw)) {
        continue;
      }
      items.add(map(
          "id", r.get("id"),
          "lab_id", r.get("lab_id"),
          "category", rCat,
          "title", title,
          "anonymous_source", r.get("anonymous_source"),
          "takeaway", takeaway,
          "excerpt", excerpt,
          "curated_by_name", userDisplayName(Objects.toString(r.get("curated_by"), "")),
          "created_at", r.get("created_at").toString()));
    }
    return map("lab_id", labId, "items", items, "guidance_items", labGuidanceRules(labId));
  }

  /** 导师或同实验室学生脱敏分享优秀周报、论文修改、好文资料或求职经验至实验室共享知识库 */
  public Map<String, Object> createExemplar(String actor, Map<String, Object> body) {
    var activeMemberships =
        identity.memberships(actor).stream()
            .filter(m -> !Boolean.FALSE.equals(m.get("active")))
            .toList();
    var allLabs =
        activeMemberships.stream()
            .map(m -> str(m, "lab_id"))
            .filter(Objects::nonNull)
            .distinct()
            .toList();
    require(!allLabs.isEmpty(), 403, "FORBIDDEN", "请先加入实验室后再分享内容");
    String labId = str(body, "lab_id");
    if (labId == null || labId.isBlank()) labId = allLabs.get(0);
    require(allLabs.contains(labId), 403, "FORBIDDEN", "不能向其他实验室知识库发布内容");
    final String targetLabId = labId;
    boolean isMentor =
        activeMemberships.stream()
            .anyMatch(m -> eq(m.get("lab_id"), targetLabId) && eq(m.get("role"), "mentor"));

    String category = Objects.toString(body.get("category"), "weekly_report").trim();
    String title = Objects.toString(body.get("title"), "").trim();
    String takeaway = Objects.toString(body.get("takeaway"), "").trim();
    String rawExcerpt = Objects.toString(body.get("excerpt"), "").trim();
    require(!title.isEmpty() && !takeaway.isEmpty(), 422, "VALIDATION_ERROR", "请填写标题与可复用要点");

    // 自动脱敏：去除可能残留的学号、手机号与长串数字编号
    String safeExcerpt =
        (rawExcerpt.isEmpty() ? takeaway : rawExcerpt)
            .replaceAll("\\b\\d{8,}\\b", "[已脱敏编号]")
            .replaceAll("学号[:：]?\\s*[A-Za-z0-9]+", "学号[已脱敏]");
    String roleTag = isMentor ? "导师推荐" : "同组分享";
    String anonLabel = switch (category) {
      case "thesis_revision" -> "论文修订范例（" + roleTag + " · 已隐去隐私）";
      case "experiment" -> "规范实验记录（" + roleTag + " · 已隐去隐私）";
      case "paper_share" -> "好文与资料共享（" + roleTag + "）";
      case "career_experience" -> "求职与升学经验（" + roleTag + " · 已隐去隐私）";
      default -> "优秀周报范例（" + roleTag + " · 已隐去隐私）";
    };

    String id = uid();
    Timestamp ts = Timestamp.from(Instant.now());
    jdbc.update(
        "INSERT INTO lab_exemplars (id, lab_id, category, title, anonymous_source, takeaway, excerpt, curated_by, created_at) "
            + "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
        id, targetLabId, category, title, anonLabel, takeaway, safeExcerpt, actor, ts);
    return map(
        "id", id,
        "lab_id", targetLabId,
        "category", category,
        "title", title,
        "anonymous_source", anonLabel,
        "takeaway", takeaway,
        "excerpt", safeExcerpt,
        "curated_by_name", userDisplayName(actor),
        "created_at", ts.toString());
  }

  /** 交稿前自查：导师最新方向红线 + 课题组通用科研指导 + 真实实验库交叉查账 + 匹配同组师兄师姐典范 */
  public Map<String, Object> preflightAudit(
      String actor, String thesisId, Map<String, Object> body) {
    var thesis = loadThesisWithAccess(actor, thesisId, false);
    String labId = str(thesis, "lab_id");
    String studentId = str(thesis, "student_id");
    String draftSummary = Objects.toString(body.get("draft_summary"), "").trim();
    String revisionId = Objects.toString(body.get("revision_id"), "");
    if (!revisionId.isBlank()) {
      require(!db.query("thesis_revisions", "WHERE thesis_id=? AND id=?", thesisId, revisionId).isEmpty(),
          422, "VALIDATION_ERROR", "所选稿件不属于当前论文");
    }

    var charter = getCharter(actor, thesisId);
    var guidanceList = labGuidanceRules(labId);
    var checks = new ArrayList<Map<String, Object>>();
    int score = 100;

    // 1. 导师最新方向红线校验（防偏题与防过度外推）
    String focus = Objects.toString(charter.get("focus_direction"), "");
    String redLines = Objects.toString(charter.get("red_lines"), "");
    String thesisTitle = Objects.toString(thesis.get("title"), "");
    boolean hasBoundaryClarifier =
        draftSummary.matches("(?is).*(预设|模拟|非真实|流程验证|尚未实地|尚未采集|局限|边界|不外推|不作为真实).*");
    boolean hasOverclaim =
        draftSummary.matches(
            "(?is).*(真实食堂拥堵|全校真实排队|显著优于真实|证明真实效果|直接推广全校|换个方向|改做其他|改做外卖|晚高峰|真实显著|显著降低|显著下降|完全解决|证明有效|彻底解决|真实改善|已显著提升).*");
    if (draftSummary.isEmpty()) {
      score -= 18;
      checks.add(map(
          "category", "方向对齐",
          "status", "warn",
          "title", "尚未填写本次修改说明",
          "detail", "建议先写清本稿回应了导师哪条最新要求，再提交预审。",
          "suggestion", "对照导师最新方向要求，逐条列出本次修改位置与结论范围。",
          "source_label", "导师要求 v" + charter.get("version")));
    } else if (hasOverclaim && !hasBoundaryClarifier) {
      score -= 34;
      checks.add(map(
          "category", "偏题与越界拦截",
          "status", "block",
          "title", "疑似超出导师最新研究边界",
          "detail", "草稿表述包含“显著改善/完全解决”等强结论或跨场景扩题内容，且未界定数据来源边界，与导师最新锁定要求冲突。",
          "suggestion", "收紧表述边界：明确当前数据属于流程验证还是实地采样，避免超出已有样本做过度推断。",
          "source_label", "导师要求 v" + charter.get("version")));
    } else {
      checks.add(map(
          "category", "方向对齐",
          "status", "pass",
          "title", "研究范围核对",
          "detail", "对照导师要求：" + ExperienceRanking.clip(focus, 46),
          "suggestion", "",
          "source_label", "导师要求 v" + charter.get("version")));
    }

    // 2. 课题组导师通用科研指导库（/guidance）相关性匹配（杜绝不同子课题张冠李戴）
    List<Map<String, Object>> rankedGuidance = rankGuidanceForThesis(guidanceList, thesisTitle, focus);
    if (!rankedGuidance.isEmpty()) {
      var topGuide = rankedGuidance.get(0);
      boolean topicMatched = Boolean.TRUE.equals(topGuide.get("_matched"));
      String guideTitle = Objects.toString(topGuide.get("title"), "课题组通用科研指导");
      checks.add(map(
          "category", "导师通用经验库",
          "status", "pass",
          "title",
          topicMatched
              ? "已对照课题组指导《" + guideTitle + "》"
              : "已联动课题组 " + guidanceList.size() + " 份通用科研指导",
          "detail",
          topicMatched
              ? "已自动匹配与本课题最相关的导师指导（共沉淀 " + guidanceList.size() + " 份课题组指导与准备清单）。"
              : "本次预审已同步参考导师沉淀的通用写作、周报与实验规范（共 " + guidanceList.size() + " 份）。",
          "suggestion", "",
          "source_label", "课题组科研指导库"));
    }

    // 3. 真实实验库交叉查账（防数据夸大与口径漂移）
    var exps =
        db.query(
            "experiments",
            "WHERE owner_id=? AND lab_id=? ORDER BY created_at DESC",
            studentId,
            labId);
    int confirmedCount = 0;
    boolean hasSimulatedDisclaimer = false;
    String expDigest = "";
    for (var exp : exps) {
      if ("confirmed".equals(str(exp, "status"))) {
        confirmedCount++;
        var revs =
            db.query(
                "experiment_revisions",
                "WHERE experiment_id=? ORDER BY revision DESC",
                exp.get("id"));
        if (!revs.isEmpty()) {
          String resText = Objects.toString(revs.get(0).get("results_text"), "");
          if (expDigest.isEmpty()) expDigest = ExperienceRanking.clip(resText, 64);
          if (resText.matches("(?is).*(预设|非真实|模拟|尚未实地).*")) {
            hasSimulatedDisclaimer = true;
          }
        }
      }
    }
    if (confirmedCount == 0) {
      score -= 15;
      checks.add(map(
          "category", "实验数据查账",
          "status", "warn",
          "title", "暂无已确认的实验记录",
          "detail", "当前论文缺少关联的已确认实验结果，建议先在「工作 → 实验记录」中确认原始数据。",
          "suggestion", "补充并确认至少 1 条实验记录，让正文数据有据可查。",
          "source_label", "实验记录库"));
    } else if (hasSimulatedDisclaimer
        && !hasBoundaryClarifier
        && draftSummary.matches("(?is).*(实地采集已完成|真实采集结果|真实显著|显著降低|显著下降|完全解决|证明真实).*")) {
      score -= 28;
      checks.add(map(
          "category", "实验数据查账",
          "status", "block",
          "title", "修改说明与实验库记录不一致",
          "detail", "实验库记录标明当前数据属于预设输入验证，但修改说明直接宣称真实显著改善或已完成实地采集。",
          "suggestion", "修正修改说明，写明数据来源与后续采集计划。",
          "source_label", "实验记录交叉核验"));
    } else {
      checks.add(map(
          "category", "实验数据查账",
          "status", "pass",
          "title", "已核对 " + confirmedCount + " 条已确认实验记录",
          "detail", expDigest.isEmpty() ? "已有实验记录可供核对。" : "最新确认记录摘要：" + expDigest,
          "suggestion", "",
          "source_label", "实验记录交叉核验"));
    }

    // 4. 前置任务完成度与多稿意见闭环校验
    var tasks =
        db.query("tasks", "WHERE student_id=? AND lab_id=? ORDER BY created_at DESC", studentId, labId);
    long pendingTasks =
        tasks.stream().filter(t -> !Set.of("completed", "cancelled").contains(str(t, "status"))).count();
    if (pendingTasks > 0) {
      score -= 8;
      checks.add(map(
          "category", "阶段任务核验",
          "status", "warn",
          "title", "还有 " + pendingTasks + " 项关联任务正在推进中",
          "detail", "交稿时可在修改说明中注明哪些任务已完成、哪些计划在下一阶段补齐，方便导师快速拍板。",
          "suggestion", "在修改说明中同步标注当前未完成任务的预计节点。",
          "source_label", "阶段任务进度"));
    } else {
      checks.add(map(
          "category", "阶段任务核验",
          "status", "pass",
          "title", "当前阶段关联任务均已收口",
          "detail", "所有关联任务已完成，无受阻项。",
          "suggestion", "",
          "source_label", "阶段任务进度"));
    }

    score = Math.max(35, Math.min(100, score));
    boolean hasBlock = checks.stream().anyMatch(c -> "block".equals(c.get("status")));
    String verdict = (hasBlock || score < 75) ? "revise_first" : "ready";
    String verdictText =
        "ready".equals(verdict)
            ? "已完成修改说明与已有记录核对"
            : "请查看需要补充或核对的项目";

    // 匹配同组师兄师姐典范供参考
    var exemplars = relevantExemplars(actor, labId, thesisTitle + " " + focus + " " + draftSummary);

    var result = map(
        "thesis_id", thesisId,
        "score", score,
        "verdict", verdict,
        "verdict_text", verdictText,
        "charter_version", charter.get("version"),
        "checks", checks,
        "matched_guidance", rankedGuidance.stream().limit(3).toList(),
        "recommended_exemplars", exemplars,
        "red_lines_preview", ExperienceRanking.clip(redLines, 120));
    result.put("checked_material", "修改说明与已有记录");
    result.put("revision_id", revisionId);
    if (draftSummary.isEmpty()) result.remove("score");
    return result;
  }

  private List<Map<String, Object>> relevantExemplars(String actor, String labId, String query) {
    var candidates = new ArrayList<Map<String, Object>>();
    for (var value : list(listExemplars(actor, labId).get("items"))) {
      var row = new LinkedHashMap<>(obj(value));
      if ("career_experience".equals(row.get("category"))) continue;
      row.put("lesson", Objects.toString(row.get("takeaway"), "") + " " + Objects.toString(row.get("excerpt"), ""));
      row.put("topic", Objects.toString(row.get("title"), ""));
      String created = Objects.toString(row.get("created_at"), "");
      try {
        row.put("observed_at", java.time.LocalDateTime.parse(created.replace(' ', 'T')).toInstant(java.time.ZoneOffset.ofHours(8)).toString());
      } catch (java.time.format.DateTimeParseException e) {
        row.put("observed_at", java.time.Instant.now().toString());
      }
      candidates.add(row);
    }
    return ExperienceRanking.select(candidates, query, 2, java.time.Instant.now());
  }

  /** 按论文标题与当前研究方向对课题组指导做相关性排序，优先匹配同主题或通用写作规范，避免跨子课题张冠李戴 */
  private List<Map<String, Object>> rankGuidanceForThesis(
      List<Map<String, Object>> guidanceList, String thesisTitle, String focus) {
    String ctx = (thesisTitle + " " + focus).toLowerCase(Locale.ROOT);
    List<String> keywords = new ArrayList<>();
    for (int i = 0; i + 2 <= thesisTitle.length(); i++) {
      String bg = thesisTitle.substring(i, i + 2).trim();
      if (bg.length() == 2 && !bg.matches(".*(研究|时间|分析|方法|系统|设计|基于).*")) {
        keywords.add(bg);
      }
    }
    var scored = new ArrayList<Map.Entry<Integer, Map<String, Object>>>();
    for (var g : guidanceList) {
      String title = Objects.toString(g.get("title"), "");
      String phase = Objects.toString(g.get("phase"), "");
      String content = Objects.toString(g.get("content"), "");
      String hay = (title + " " + phase + " " + content).toLowerCase(Locale.ROOT);
      int s = 0;
      for (String kw : keywords) {
        if (title.contains(kw)) s += 8;
        else if (hay.contains(kw)) s += 3;
      }
      boolean isGeneral =
          phase.contains("论文写作")
              || phase.contains("通用")
              || phase.contains("阶段验收")
              || title.contains("论文写作")
              || title.contains("反馈落实")
              || title.contains("实验记录要能复查");
      if (s == 0 && isGeneral) {
        s = 2;
      }
      var copy = new LinkedHashMap<>(g);
      copy.put("_matched", s >= 2);
      scored.add(Map.entry(s, copy));
    }
    scored.sort((a, b) -> Integer.compare(b.getKey(), a.getKey()));
    return scored.stream().map(Map.Entry::getValue).toList();
  }

  /** 开启 3 视角模拟盲审/答辩拷问（方法论审稿人 / 数据核验官 / 导师视角） */
  public Map<String, Object> adversarialReview(String actor, String thesisId) {
    var thesis = loadThesisWithAccess(actor, thesisId, false);
    String labId = str(thesis, "lab_id");
    String studentId = str(thesis, "student_id");
    String title = str(thesis, "title");
    var charter = getCharter(actor, thesisId);

    var tasks =
        db.query("tasks", "WHERE student_id=? AND lab_id=? ORDER BY created_at DESC", studentId, labId);
    String pendingTaskTitle =
        tasks.stream()
            .filter(t -> !Set.of("completed", "cancelled").contains(str(t, "status")))
            .map(t -> str(t, "title"))
            .filter(Objects::nonNull)
            .findFirst()
            .orElse("补充基线对照与参数消融实验");

    var exemplars = relevantExemplars(actor, labId, title + " " + Objects.toString(charter.get("focus_direction"), ""));
    String peerTip =
        exemplars.isEmpty()
            ? "先坦诚说明当前数据范围，再给出明确的下一阶段验证步骤与量化验收标准。"
            : "参考本组优秀范例《" + obj(exemplars.get(0)).get("title") + "》：" + obj(exemplars.get(0)).get("takeaway");

    var challenges = List.of(
        map(
            "id", "rev-methodology",
            "role_name", "研究方法",
            "severity", "high",
            "question", "请结合《" + title + "》说明如何设计多组对照与异常波动分析，并说明「" + pendingTaskTitle + "」的验证安排。",
            "why_asked", "关联任务库显示仍有未完成任务，答辩评委通常会顺着最薄弱的实验环节追问。",
            "defense_tip", peerTip,
            "suggested_task_title", "补齐" + ExperienceRanking.clip(pendingTaskTitle, 24) + "与对照分析",
            "suggested_task_desc", "针对盲审方法论质疑，补充对照指标、边界条件说明并留存可复现实验记录。"),
        map(
            "id", "rev-data-audit",
            "role_name", "数据核对",
            "severity", "high",
            "question", "请直接说明正文中的关键统计数据来自模拟预设还是真实实地采样？如果尚未完成实地采集，论文结论的适用边界该如何界定才不构成过度推断？",
            "why_asked", "练习说明统计数据的来源及结论适用范围。",
            "defense_tip", "明确区分“流程验证数据”与“实地观察数据”，在方法与局限章节用独立小节写清样本边界。",
            "suggested_task_title", "核对正文数据口径与局限性边界说明",
            "suggested_task_desc", "逐条核对论文中出现的统计数值与实验记录库，补全数据来源与适用范围说明。"),
        map(
            "id", "rev-mentor-focus",
            "role_name", "导师要求",
            "severity", "medium",
            "question", "对照导师当前锁定的研究方向（v" + charter.get("version") + "），你下一阶段最优先应该收口哪一件可交付成果，避免在次要细节上分散精力？",
            "why_asked", "聚焦导师要求：" + ExperienceRanking.clip(Objects.toString(charter.get("focus_direction"), ""), 60),
            "defense_tip", "按「当前已确认成果 → 导师最新要求 → 下一周可验收交付件」三段式作答，展示清晰推进节奏。",
            "suggested_task_title", "按导师最新方向整理阶段验收清单",
            "suggested_task_desc", "对照导师要求 v" + charter.get("version") + "，逐项列出待验收交付件与时间节点。"));

    return map(
        "thesis_id", thesisId,
        "thesis_title", title,
        "charter_version", charter.get("version"),
        "challenges", challenges);
  }

  /** 学生在模拟答辩中提交口头/文字应答，即时给出评分与改进建议 */
  public Map<String, Object> evaluateDefenseAnswer(
      String actor, String thesisId, Map<String, Object> body) {
    loadThesisWithAccess(actor, thesisId, false);
    String answer = Objects.toString(body.get("answer"), "").trim();
    require(!answer.isEmpty(), 422, "VALIDATION_ERROR", "请先输入你的模拟回答");

    int score = 68;
    var strengths = new ArrayList<String>();
    var improvements = new ArrayList<String>();

    if (answer.length() >= 30) {
      score += 8;
      strengths.add("回应较完整，给出了基本逻辑展开");
    } else {
      improvements.add("回答偏简短，建议补充具体数据口径或执行步骤");
    }
    if (answer.matches("(?is).*(边界|局限|预设|模拟|非真实|适用范围|来源).*")) {
      score += 10;
      strengths.add("坦诚界定了数据来源与结论边界，有效规避学术越界质疑");
    } else {
      improvements.add("建议主动点明数据边界与局限，不要回避样本范围问题");
    }
    if (answer.matches("(?is).*(下一步|计划|任务|采集|对照|验收|观察表|导师).*")) {
      score += 10;
      strengths.add("给出了明确、可落地的后续验证安排");
    } else {
      improvements.add("答辩结尾建议落到下一步可验收的具体动作与时间点");
    }
    if (answer.matches("(?is).*(6\\.25|中位数|均值|基线|消融|指标|样本).*")) {
      score += 4;
      strengths.add("引用了具体指标或实验概念支撑论点");
    }
    score = Math.min(98, score);
    String verdict = score >= 85 ? "应答扎实，可直接用于正式答辩" : "基本过关，按以下要点打磨后更有说服力";
    return map(
        "score", score,
        "verdict", verdict,
        "strengths", strengths,
        "improvements", improvements);
  }

  /** 评估某位学生近期与 AI 助教的对话掌握度（struggling: 遇到困难未掌握 / needs_decision: 频繁提问基本掌握待拍板 / smooth: 掌握良好或无需频繁求助） */
  public Map<String, Object> evaluateStudentAiDialogue(String studentId, String labId) {
    Instant cutoff = Instant.now().minusSeconds(14L * 86400L);
    var runs =
        db.query(
            "agent_runs",
            "WHERE student_id=? AND lab_id=? AND requested_by=? ORDER BY created_at DESC",
            studentId,
            labId,
            studentId);
    var questions = new ArrayList<String>();
    boolean strugglingSignal = false;
    int totalRecent = 0;
    for (var r : runs) {
      try {
        if (r.get("created_at") != null && instant(r.get("created_at")).isBefore(cutoff)) continue;
      } catch (Exception ignored) {
      }
      String q = str(obj(r.get("input")), "question");
      if (q == null || q.isBlank()) continue;
      totalRecent++;
      if (questions.size() < 6) questions.add(q.trim());
      var res = obj(r.get("result"));
      String outcome = str(res, "outcome");
      if ("insufficient_evidence".equals(outcome) || "needs_input".equals(outcome)) {
        strugglingSignal = true;
      }
      if (q.matches(".*(不会|卡住|报错|失败|不懂|受阻|困难|没思路|走不通|怎么弄|求助).*")) {
        strugglingSignal = true;
      }
    }
    String state =
        strugglingSignal
            ? "struggling"
            : (totalRecent >= 2 ? "needs_decision" : "smooth");
    return map(
        "state", state,
        "recent_question_count", totalRecent,
        "recent_questions", questions,
        "struggling", strugglingSignal);
  }

  /** 导师端全组科研健康雷达与本周学生进展（结合任务困难标记 + AI 助教对话掌握度评估） */
  public Map<String, Object> labRadar(String actor) {
    var mentorLabs =
        identity.memberships(actor).stream()
            .filter(m -> eq(m.get("role"), "mentor"))
            .map(m -> str(m, "lab_id"))
            .filter(Objects::nonNull)
            .distinct()
            .toList();
    require(!mentorLabs.isEmpty(), 403, "FORBIDDEN", "只有导师可以查看全组科研雷达");

    var mentorships =
        db.query("mentorships", "WHERE mentor_id=? AND active=true", actor);
    var studentCards = new ArrayList<Map<String, Object>>();
    var agenda = new ArrayList<Map<String, Object>>();
    int redCount = 0, amberCount = 0, greenCount = 0;

    for (var ms : mentorships) {
      String sid = str(ms, "student_id");
      String labId = str(ms, "lab_id");
      var user = db.get("users", sid);
      if (user == null) continue;
      String name = userDisplayName(sid);

      var tasks = db.query("tasks", "WHERE student_id=? AND lab_id=?", sid, labId);
      int inProgress = 0, blocked = 0, completed = 0, awaitingReview = 0;
      for (var t : tasks) {
        String st = str(t, "status");
        if ("completed".equals(st)) completed++;
        else if ("blocked".equals(st)) blocked++;
        else if ("in_progress".equals(st)) inProgress++;
        else if ("submitted".equals(st)) awaitingReview++;
      }

      var dialogue = evaluateStudentAiDialogue(sid, labId);
      String aiState = Objects.toString(dialogue.get("state"), "smooth");
      int aiQuestionCount = ((Number) dialogue.getOrDefault("recent_question_count", 0)).intValue();

      var exps = db.query("experiments", "WHERE owner_id=? AND lab_id=? AND status='confirmed'", sid, labId);
      int confirmedExps = exps.size();
      var theses = db.query("theses", "WHERE student_id=? AND lab_id=?", sid, labId);

      String health;
      String headline;
      int priority;
      if (blocked > 0 || "struggling".equals(aiState)) {
        health = "red";
        redCount++;
        priority = 1;
        if (blocked > 0 && "struggling".equals(aiState)) {
          headline = "有 " + blocked + " 项任务标记困难，且向 AI 助教求助反映存在卡点";
        } else if (blocked > 0) {
          headline = "有 " + blocked + " 项任务标记遇到困难，需导师指导疏通";
        } else {
          headline = "近期与 AI 助教对话显示关键概念/步骤遇到困难，建议当面疏通";
        }
      } else if ("needs_decision".equals(aiState) || awaitingReview > 0) {
        health = "amber";
        amberCount++;
        priority = 2;
        if ("needs_decision".equals(aiState) && awaitingReview > 0) {
          headline = "已提交 " + awaitingReview + " 项任务待验收，近期向 AI 助教咨询 " + aiQuestionCount + " 次（掌握尚可，待导师拍板）";
        } else if ("needs_decision".equals(aiState)) {
          headline = "近期向 AI 助教提问 " + aiQuestionCount + " 次，整体掌握尚可，待导师确认下一步方向";
        } else {
          headline = "有 " + awaitingReview + " 项任务已提交，待导师审阅拍板";
        }
      } else {
        health = "green";
        greenCount++;
        priority = 3;
        headline = "节奏平稳，已完成 " + completed + " 项任务"
            + (inProgress > 0 ? "、推进中 " + inProgress + " 项" : "")
            + (aiQuestionCount > 0 ? "，AI 助教评估掌握良好" : "");
      }

      studentCards.add(map(
          "student_id", sid,
          "lab_id", labId,
          "name", name,
          "health", health,
          "priority", priority,
          "headline", headline,
          "in_progress", inProgress,
          "blocked", blocked,
          "awaiting_review", awaitingReview,
          "completed", completed,
          "ai_question_count", aiQuestionCount,
          "ai_dialogue_state", aiState,
          "confirmed_experiments", confirmedExps,
          "thesis_count", theses.size()));
    }

    studentCards.sort(Comparator.comparingInt(c -> ((Number) c.get("priority")).intValue()));
    for (var card : studentCards) {
      String action = switch (Objects.toString(card.get("health"), "green")) {
        case "red" -> "点击查看当周任务并协助疏通困难卡点";
        case "amber" -> "点击查看当周任务并确认推进方案";
        default -> "推进平稳，可点击查看任务详情并给予鼓励或建议";
      };
      agenda.add(map(
          "student_id", card.get("student_id"),
          "student_name", card.get("name"),
          "health", card.get("health"),
          "topic", card.get("name") + "：" + card.get("headline"),
          "action", action));
    }

    return map(
        "summary", map(
            "total_students", studentCards.size(),
            "red", redCount,
            "amber", amberCount,
            "green", greenCount),
        "students", studentCards,
        "meeting_agenda", agenda);
  }

  /** 导师端「本周全组简报」：自动对照每位学生上周遗留 Todo 闭环情况、本周完成事项、论文进展与当前卡点 */
  public Map<String, Object> mentorWeeklyBrief(String actor) {
    var mentorLabs =
        identity.memberships(actor).stream()
            .filter(m -> eq(m.get("role"), "mentor"))
            .map(m -> str(m, "lab_id"))
            .filter(Objects::nonNull)
            .distinct()
            .toList();
    require(!mentorLabs.isEmpty(), 403, "FORBIDDEN", "只有导师可以生成本周全组简报");

    var mentorships = db.query("mentorships", "WHERE mentor_id=? AND active=true", actor);
    var studentBriefs = new ArrayList<Map<String, Object>>();
    var md = new StringBuilder();
    md.append("【本周实验室进展简报】\n");
    md.append("生成时间：").append(now().substring(0, 10)).append(" · 共 ")
        .append(mentorships.size()).append(" 位同学\n\n");

    int totalCarryover = 0;
    int totalCarryoverDone = 0;
    int totalCompletedAll = 0;
    int totalBlockersAll = 0;

    for (var ms : mentorships) {
      String sid = str(ms, "student_id");
      String labId = str(ms, "lab_id");
      if (db.get("users", sid) == null) continue;
      String name = userDisplayName(sid);

      var tasks = db.query("tasks", "WHERE student_id=? AND lab_id=? ORDER BY created_at DESC", sid, labId);
      var activeTasks = tasks.stream().filter(t -> !"cancelled".equals(str(t, "status"))).toList();
      var doneTitles = new ArrayList<String>();
      var blockerTitles = new ArrayList<String>();
      var activeTitles = new ArrayList<String>();
      for (var t : activeTasks) {
        String st = str(t, "status");
        String title = Objects.toString(t.get("title"), "未命名任务");
        if ("completed".equals(st)) {
          doneTitles.add(title);
        } else if ("blocked".equals(st)) {
          blockerTitles.add(title);
        } else {
          activeTitles.add(title);
        }
      }

      int carryoverTotal = activeTasks.size();
      int carryoverDone = doneTitles.size();
      totalCarryover += carryoverTotal;
      totalCarryoverDone += carryoverDone;
      totalCompletedAll += carryoverDone;
      totalBlockersAll += blockerTitles.size();

      var exps = db.query("experiments", "WHERE owner_id=? AND lab_id=? AND status='confirmed'", sid, labId);
      var reports = db.query("weekly_reports", "WHERE student_id=? AND lab_id=? ORDER BY created_at DESC", sid, labId);
      String latestReportStatus = reports.isEmpty() ? "本周暂未提交周报" : switch (Objects.toString(reports.get(0).get("status"), "")) {
        case "submitted" -> "已提交周报，待导师审阅";
        case "reviewed" -> "本周周报已阅";
        case "changes_requested" -> "周报退回修改中";
        default -> "周报草稿编辑中";
      };

      var theses = db.query("theses", "WHERE student_id=? AND lab_id=? ORDER BY created_at DESC", sid, labId);
      String thesisSummary = "暂无进行中论文";
      if (!theses.isEmpty()) {
        var th = theses.get(0);
        var revs = db.query("thesis_revisions", "WHERE thesis_id=? ORDER BY revision_number DESC", th.get("id"));
        int revNo = revs.isEmpty() ? 0 : ((Number) revs.get(0).get("revision_number")).intValue();
        thesisSummary = "《" + str(th, "title") + "》" + (revNo > 0 ? "（第 " + revNo + " 稿）" : "");
      }

      String carryoverText = carryoverTotal == 0
          ? "暂无遗留待办"
          : "遗留待办闭环 " + carryoverDone + "/" + carryoverTotal + " 项";
      String thisWeekText = doneTitles.isEmpty()
          ? (exps.isEmpty() ? "本周推进中：" + (activeTitles.isEmpty() ? "常规准备" : String.join("、", activeTitles.stream().limit(2).toList()))
              : "已确认 " + exps.size() + " 条实验记录")
          : "已完成：" + String.join("、", doneTitles.stream().limit(2).toList())
              + (exps.isEmpty() ? "" : "；已确认 " + exps.size() + " 条实验");
      String blockerText = blockerTitles.isEmpty()
          ? (activeTitles.size() >= 3 ? activeTitles.size() + " 项任务并行，建议组会确认优先级" : "暂无明显阻塞")
          : "受阻项：" + String.join("、", blockerTitles.stream().limit(2).toList());

      studentBriefs.add(map(
          "student_id", sid,
          "student_name", name,
          "carryover_total", carryoverTotal,
          "carryover_completed", carryoverDone,
          "carryover_summary", carryoverText,
          "this_week_summary", thisWeekText,
          "blocker_summary", blockerText,
          "thesis_summary", thesisSummary,
          "report_status", latestReportStatus,
          "has_blocker", !blockerTitles.isEmpty()));

      md.append("• ").append(name).append("｜").append(carryoverText).append("\n")
          .append("  - 本周进展：").append(thisWeekText).append("\n")
          .append("  - 论文/周报：").append(thesisSummary).append(" · ").append(latestReportStatus).append("\n")
          .append("  - 卡点提醒：").append(blockerText).append("\n");
    }

    int rate = totalCarryover == 0 ? 100 : (int) Math.round(totalCarryoverDone * 100.0 / totalCarryover);
    var conciseParts = new ArrayList<String>();
    int aiActiveStudents = 0;
    var stuckNames = new ArrayList<String>();
    for (var ms : mentorships) {
      String sid = str(ms, "student_id");
      String labId = str(ms, "lab_id");
      if (db.get("users", sid) == null) continue;
      var dlg = evaluateStudentAiDialogue(sid, labId);
      int qCnt = ((Number) dlg.getOrDefault("recent_question_count", 0)).intValue();
      if (qCnt > 0) aiActiveStudents++;
      if ("struggling".equals(dlg.get("state"))) stuckNames.add(userDisplayName(sid));
    }
    conciseParts.add(
        "本周课题组共 "
            + studentBriefs.size()
            + " 位同学推进科研工作，累计完成任务 "
            + totalCompletedAll
            + " 项（整体推进闭环率 "
            + rate
            + "%）。");
    for (var sbItem : studentBriefs) {
      conciseParts.add(
          sbItem.get("student_name")
              + "："
              + sbItem.get("this_week_summary")
              + (Boolean.TRUE.equals(sbItem.get("has_blocker"))
                  ? "（" + sbItem.get("blocker_summary") + "）"
                  : ""));
    }
    if (aiActiveStudents > 0) {
      conciseParts.add(
          "AI 助教协同方面，本周共有 "
              + aiActiveStudents
              + " 位同学向 AI 助教发起专题研讨"
              + (stuckNames.isEmpty()
                  ? "，整体理解与吸收较为顺畅。"
                  : "，其中 " + String.join("、", stuckNames) + " 在关键环节仍有疑问，建议组会重点疏通。"));
    } else if (totalBlockersAll > 0) {
      conciseParts.add("目前仍有 " + totalBlockersAll + " 项任务标记遇到困难，建议导师优先针对性指导。");
    } else {
      conciseParts.add("全组整体节奏平稳，无明显阻塞风险。");
    }
    String conciseBrief = String.join(" ", conciseParts);
    return map(
        "generated_at", now(),
        "mentor_name", userDisplayName(actor),
        "overview", map(
            "student_count", studentBriefs.size(),
            "carryover_rate_pct", rate,
            "completed_tasks", totalCompletedAll,
            "blocker_count", totalBlockersAll),
        "students", studentBriefs,
        "concise_brief", conciseBrief,
        "markdown_brief", md.toString().trim());
  }

  // =========================================================================
  // 导师专属：实验室考勤/迟到标记与统计分析（默认正常到勤、支持撤销误标、昨日播报、按学历年级与时间范围统计）
  // =========================================================================

  public static String normalizeDegreeCode(String raw) {
    if (raw == null) return "";
    String v = raw.trim().toLowerCase(Locale.ROOT);
    if (Set.of("undergraduate", "bachelor", "本科", "本科生").contains(v)) return "undergraduate";
    if (Set.of("master", "graduate", "postgraduate", "硕士", "硕士生", "研究生").contains(v)) return "master";
    return "";
  }

  public static String degreeDisplayLabel(String code) {
    return switch (normalizeDegreeCode(code)) {
      case "undergraduate" -> "本科生";
      case "master" -> "研究生";
      default -> "未设置学历";
    };
  }

  public static Integer normalizeEnrollmentYear(Object raw) {
    if (raw == null) return null;
    String s = raw.toString().trim().replace("级", "").trim();
    if (s.isEmpty()) return null;
    try {
      int n = Integer.parseInt(s);
      if (n >= 0 && n <= 99) n += 2000;
      if (n >= 1990 && n <= 2100) return n;
    } catch (NumberFormatException ignored) {
    }
    return null;
  }

  public static String gradeDisplayLabel(Integer year) {
    if (year == null) return "未设置年级";
    String ys = String.valueOf(year);
    return (ys.length() == 4 ? ys.substring(2) : ys) + "级";
  }

  private Map<String, Object> studentProfileMeta(String studentId) {
    var d = details.get("student:" + studentId);
    String deg = normalizeDegreeCode(str(d, "degree"));
    Integer yr = normalizeEnrollmentYear(d.get("enrollment_year"));
    return map(
        "degree", deg,
        "degree_label", degreeDisplayLabel(deg),
        "enrollment_year", yr,
        "grade_label", gradeDisplayLabel(yr));
  }

  public Map<String, Object> markTardiness(String actor, Map<String, Object> body) {
    var mentorLabs =
        identity.memberships(actor).stream()
            .filter(m -> eq(m.get("role"), "mentor"))
            .map(m -> str(m, "lab_id"))
            .filter(Objects::nonNull)
            .distinct()
            .toList();
    require(!mentorLabs.isEmpty(), 403, "FORBIDDEN", "只有导师可以标记实验室迟到");
    String studentId = str(body, "student_id");
    require(studentId != null && !studentId.isBlank(), 422, "VALIDATION_ERROR", "请选择需要标记的学生");

    var msRows =
        db.query("mentorships", "WHERE mentor_id=? AND student_id=? AND active=true", actor, studentId);
    require(!msRows.isEmpty(), 403, "FORBIDDEN", "只能标记自己指导的学生");
    String labId = str(msRows.get(0), "lab_id");

    String occurredAt = Objects.toString(body.get("occurred_at"), "").trim();
    if (occurredAt.isEmpty()) {
      occurredAt = LocalDateTime.now().format(DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm"));
    }
    String dayPrefix = occurredAt.length() >= 10 ? occurredAt.substring(0, 10) : LocalDate.now().toString();
    String note = Objects.toString(body.get("note"), "").trim();
    if (note.isEmpty()) note = "实验室巡查标记迟到";

    // 同一学生同一天已标记过则幂等返回，不重复累加当天记录
    var existingToday =
        jdbc.queryForList(
            "SELECT * FROM lab_tardiness WHERE mentor_id=? AND student_id=? AND occurred_at LIKE ? ORDER BY created_at DESC",
            actor,
            studentId,
            dayPrefix + "%");
    if (!existingToday.isEmpty()) {
      var ex = existingToday.get(0);
      return map(
          "id", ex.get("id"),
          "lab_id", ex.get("lab_id"),
          "student_id", studentId,
          "student_name", userDisplayName(studentId),
          "mentor_name", userDisplayName(actor),
          "occurred_at", Objects.toString(ex.get("occurred_at"), occurredAt),
          "note", Objects.toString(ex.get("note"), note),
          "created_at", ex.get("created_at").toString());
    }

    String id = uid();
    Timestamp ts = Timestamp.from(Instant.now());
    jdbc.update(
        "INSERT INTO lab_tardiness (id, lab_id, student_id, mentor_id, occurred_at, note, created_at) "
            + "VALUES (?, ?, ?, ?, ?, ?, ?)",
        id, labId, studentId, actor, occurredAt, note, ts);

    return map(
        "id", id,
        "lab_id", labId,
        "student_id", studentId,
        "student_name", userDisplayName(studentId),
        "mentor_name", userDisplayName(actor),
        "occurred_at", occurredAt,
        "note", note,
        "created_at", ts.toString());
  }

  public Map<String, Object> cancelTardiness(String actor, String tardinessId) {
    var rows = jdbc.queryForList("SELECT * FROM lab_tardiness WHERE id=?", tardinessId);
    require(!rows.isEmpty(), 404, "NOT_FOUND", "未找到该迟到记录");
    var r = rows.get(0);
    String sid = Objects.toString(r.get("student_id"), "");
    String labId = Objects.toString(r.get("lab_id"), "");
    require(access.member(actor, labId, "mentor"), 403, "FORBIDDEN", "只有导师可以取消迟到标记");
    access.student(actor, sid, labId, true);
    jdbc.update("DELETE FROM lab_tardiness WHERE id=?", tardinessId);
    return map("cancelled", true, "id", tardinessId, "student_id", sid);
  }

  public Map<String, Object> cancelTodayTardiness(String actor, String studentId, String dateOpt) {
    var msRows =
        db.query("mentorships", "WHERE mentor_id=? AND student_id=? AND active=true", actor, studentId);
    require(!msRows.isEmpty(), 403, "FORBIDDEN", "只能操作自己指导的学生");
    String targetDate =
        (dateOpt == null || dateOpt.isBlank()) ? LocalDate.now().toString() : dateOpt.trim().substring(0, Math.min(10, dateOpt.trim().length()));
    int deleted =
        jdbc.update(
            "DELETE FROM lab_tardiness WHERE mentor_id=? AND student_id=? AND occurred_at LIKE ?",
            actor,
            studentId,
            targetDate + "%");
    return map("cancelled", deleted > 0, "deleted_count", deleted, "student_id", studentId, "date", targetDate);
  }

  public Map<String, Object> listTardiness(String actor, String requestedStudentId) {
    return listTardiness(actor, requestedStudentId, null, null, null, null);
  }

  public Map<String, Object> listTardiness(
      String actor,
      String requestedStudentId,
      String degreeFilter,
      String yearFilter,
      String startDate,
      String endDate) {
    var memberships =
        identity.memberships(actor).stream()
            .filter(m -> !Boolean.FALSE.equals(m.get("active")))
            .toList();
    boolean isMentor = memberships.stream().anyMatch(m -> eq(m.get("role"), "mentor"));
    String todayStr = LocalDate.now().toString();
    String yesterdayStr = LocalDate.now().minusDays(1).toString();
    String normDegree = (degreeFilter == null || "all".equalsIgnoreCase(degreeFilter)) ? "" : normalizeDegreeCode(degreeFilter);
    Integer normYear = (yearFilter == null || "all".equalsIgnoreCase(yearFilter)) ? null : normalizeEnrollmentYear(yearFilter);

    List<String> allMentoredIds = List.of();
    List<Map<String, Object>> allMentorRows = List.of();
    List<Map<String, Object>> rows;

    if (isMentor) {
      allMentoredIds =
          db.query("mentorships", "WHERE mentor_id=? AND active=true ORDER BY id", actor).stream()
              .map(m -> str(m, "student_id"))
              .filter(Objects::nonNull)
              .distinct()
              .toList();
      if (allMentoredIds.isEmpty()) {
        return map(
            "is_mentor", true,
            "total_students", 0,
            "yesterday_tardy_count", 0,
            "yesterday_banner", "昨天共有 0 位同学迟到，请继续保持",
            "available_years", List.of(2022, 2023, 2024, 2025, 2026),
            "roster", List.of(),
            "cohort_charts", List.of(),
            "total_count", 0,
            "by_student", List.of(),
            "items", List.of());
      }
      if (requestedStudentId != null && !requestedStudentId.isBlank()) {
        require(allMentoredIds.contains(requestedStudentId), 403, "FORBIDDEN", "无权查看该学生考勤记录");
      }
      allMentorRows =
          jdbc.queryForList(
              "SELECT * FROM lab_tardiness WHERE mentor_id=? ORDER BY occurred_at DESC, created_at DESC",
              actor);
      final List<String> mentoredSnapshot = allMentoredIds;
      rows =
          allMentorRows.stream()
              .filter(
                  r -> {
                    String sid = Objects.toString(r.get("student_id"), "");
                    if (!mentoredSnapshot.contains(sid)) return false;
                    if (requestedStudentId != null && !requestedStudentId.isBlank() && !requestedStudentId.equals(sid)) {
                      return false;
                    }
                    var meta = studentProfileMeta(sid);
                    if (!normDegree.isEmpty() && !normDegree.equals(meta.get("degree"))) return false;
                    if (normYear != null && !normYear.equals(meta.get("enrollment_year"))) return false;
                    String occ = Objects.toString(r.get("occurred_at"), "");
                    String day = occ.length() >= 10 ? occ.substring(0, 10) : "";
                    if (startDate != null && !startDate.isBlank() && !day.isEmpty() && day.compareTo(startDate.trim()) < 0) {
                      return false;
                    }
                    if (endDate != null && !endDate.isBlank() && !day.isEmpty() && day.compareTo(endDate.trim()) > 0) {
                      return false;
                    }
                    return true;
                  })
              .toList();
    } else {
      if (requestedStudentId != null
          && !requestedStudentId.isBlank()
          && !eq(actor, requestedStudentId)) {
        require(false, 403, "FORBIDDEN", "学生只能查看本人的考勤记录");
      }
      rows =
          jdbc.queryForList(
              "SELECT * FROM lab_tardiness WHERE student_id=? ORDER BY occurred_at DESC, created_at DESC",
              actor);
    }

    var items = new ArrayList<Map<String, Object>>();
    var countByStudent = new LinkedHashMap<String, Integer>();
    var latestByStudent = new HashMap<String, String>();
    for (var r : rows) {
      String sid = Objects.toString(r.get("student_id"), "");
      String occ = Objects.toString(r.get("occurred_at"), "");
      countByStudent.merge(sid, 1, Integer::sum);
      latestByStudent.putIfAbsent(sid, occ);
      items.add(map(
          "id", r.get("id"),
          "lab_id", r.get("lab_id"),
          "student_id", sid,
          "student_name", userDisplayName(sid),
          "mentor_name", userDisplayName(Objects.toString(r.get("mentor_id"), "")),
          "occurred_at", occ,
          "note", Objects.toString(r.get("note"), ""),
          "created_at", r.get("created_at").toString()));
    }

    var byStudent = new ArrayList<Map<String, Object>>();
    for (var entry : countByStudent.entrySet()) {
      byStudent.add(map(
          "student_id", entry.getKey(),
          "student_name", userDisplayName(entry.getKey()),
          "count", entry.getValue(),
          "latest_at", latestByStudent.getOrDefault(entry.getKey(), "")));
    }
    byStudent.sort((a, b) -> Integer.compare(((Number) b.get("count")).intValue(), ((Number) a.get("count")).intValue()));

    if (!isMentor) {
      return map(
          "is_mentor", false,
          "total_count", items.size(),
          "by_student", byStudent,
          "items", items);
    }

    // 计算全组昨日迟到人数与提示语（默认无迟到按0人计）
    var yesterdayStudents = new HashSet<String>();
    var todayRecordByStudent = new HashMap<String, Map<String, Object>>();
    for (var r : allMentorRows) {
      String sid = Objects.toString(r.get("student_id"), "");
      if (!allMentoredIds.contains(sid)) continue;
      String occ = Objects.toString(r.get("occurred_at"), "");
      if (occ.startsWith(yesterdayStr)) yesterdayStudents.add(sid);
      if (occ.startsWith(todayStr)) todayRecordByStudent.putIfAbsent(sid, r);
    }
    int totalStudents = allMentoredIds.size();
    int yesterdayCount = yesterdayStudents.size();
    boolean strictNeeded = totalStudents > 0 && (yesterdayCount * 2 >= totalStudents);
    String yesterdayBanner =
        "昨天共有 " + yesterdayCount + " 位同学迟到，" + (strictNeeded ? "请加强监管" : "请继续保持");

    // 构造逐行考勤名单（默认正常到勤）与按同级分组柱状图数据
    var yearSet = new TreeSet<Integer>(List.of(2022, 2023, 2024, 2025, 2026));
    var roster = new ArrayList<Map<String, Object>>();
    var cohortGroups = new LinkedHashMap<String, List<Map<String, Object>>>();
    var cohortLabels = new LinkedHashMap<String, String>();

    for (String sid : allMentoredIds) {
      if (db.get("users", sid) == null) continue;
      var meta = studentProfileMeta(sid);
      Integer yr = (Integer) meta.get("enrollment_year");
      if (yr != null) yearSet.add(yr);
      String deg = Objects.toString(meta.get("degree"), "");
      String degLabel = Objects.toString(meta.get("degree_label"), "未设置学历");
      String gradeLabel = Objects.toString(meta.get("grade_label"), "未设置年级");

      if (requestedStudentId != null && !requestedStudentId.isBlank() && !requestedStudentId.equals(sid)) continue;
      if (!normDegree.isEmpty() && !normDegree.equals(deg)) continue;
      if (normYear != null && !normYear.equals(yr)) continue;

      var todayRec = todayRecordByStudent.get(sid);
      int rangeCount = countByStudent.getOrDefault(sid, 0);
      roster.add(map(
          "student_id", sid,
          "student_name", userDisplayName(sid),
          "degree", deg,
          "degree_label", degLabel,
          "enrollment_year", yr,
          "grade_label", gradeLabel,
          "today_tardy", todayRec != null,
          "today_record_id", todayRec == null ? null : todayRec.get("id"),
          "today_occurred_at", todayRec == null ? null : todayRec.get("occurred_at"),
          "total_tardy_count", rangeCount,
          "latest_at", latestByStudent.getOrDefault(sid, "")));

      String cohortKey = (yr == null ? "unset" : yr.toString()) + ":" + (deg.isEmpty() ? "unset" : deg);
      String cohortLabel =
          (yr == null && deg.isEmpty())
              ? "未设置年级与学历"
              : (gradeLabel + (deg.isEmpty() ? "" : degLabel));
      cohortLabels.putIfAbsent(cohortKey, cohortLabel);
      cohortGroups
          .computeIfAbsent(cohortKey, k -> new ArrayList<>())
          .add(map(
              "student_id", sid,
              "student_name", userDisplayName(sid),
              "tardy_count", rangeCount));
    }

    var cohortCharts = new ArrayList<Map<String, Object>>();
    for (var entry : cohortGroups.entrySet()) {
      cohortCharts.add(map(
          "cohort_key", entry.getKey(),
          "cohort_label", cohortLabels.get(entry.getKey()),
          "bars", entry.getValue()));
    }

    return map(
        "is_mentor", true,
        "total_students", totalStudents,
        "yesterday_tardy_count", yesterdayCount,
        "yesterday_need_supervision", strictNeeded,
        "yesterday_banner", yesterdayBanner,
        "available_years", new ArrayList<>(yearSet),
        "roster", roster,
        "cohort_charts", cohortCharts,
        "total_count", items.size(),
        "by_student", byStudent,
        "items", items);
  }

  // =========================================================================
  // Word (.docx) 周报一键扔入自动提取 + 导师全组汇总筛选与直接回复
  // =========================================================================

  private Path wordReportsDir() {
    Path dir = Path.of("data", "word-reports-store");
    try {
      Files.createDirectories(dir);
    } catch (Exception ignored) {
    }
    return dir;
  }

  /** 使用 JDK 原生 ZipInputStream 解析 .docx 中的 word/document.xml，提取全部干净段落文本 */
  static List<String> extractDocxParagraphs(byte[] bytes) {
    var paragraphs = new ArrayList<String>();
    if (bytes == null || bytes.length == 0) return paragraphs;
    try (var zis = new ZipInputStream(new ByteArrayInputStream(bytes))) {
      ZipEntry entry;
      while ((entry = zis.getNextEntry()) != null) {
        if ("word/document.xml".equals(entry.getName())) {
          String xml = new String(zis.readAllBytes(), StandardCharsets.UTF_8);
          Matcher pm = Pattern.compile("<w:p[\\s>].*?</w:p>", Pattern.DOTALL).matcher(xml);
          while (pm.find()) {
            String pXml = pm.group();
            StringBuilder sb = new StringBuilder();
            Matcher tm = Pattern.compile("<w:t[^>]*>(.*?)</w:t>", Pattern.DOTALL).matcher(pXml);
            while (tm.find()) {
              sb.append(tm.group(1));
            }
            String text =
                sb.toString()
                    .replace("&amp;", "&")
                    .replace("&lt;", "<")
                    .replace("&gt;", ">")
                    .replace("&quot;", "\"")
                    .replace("&apos;", "'")
                    .replaceAll("\\s+", " ")
                    .trim();
            if (!text.isEmpty()) paragraphs.add(text);
          }
          break;
        }
      }
    } catch (Exception ignored) {
      // 若为纯文本或非标准格式，降级按 UTF-8 文本行解析
      String fallback = new String(bytes, StandardCharsets.UTF_8);
      for (String line : fallback.split("\\r?\\n")) {
        String s = line.trim();
        if (!s.isEmpty() && s.length() < 400) paragraphs.add(s);
      }
    }
    return paragraphs;
  }

  public Map<String, Object> uploadWordReport(
      String actor, String rawFileName, byte[] bytes, String requestedWeek) {
    var memberships =
        identity.memberships(actor).stream()
            .filter(m -> !Boolean.FALSE.equals(m.get("active")))
            .toList();
    require(!memberships.isEmpty(), 403, "FORBIDDEN", "请先加入实验室后再提交周报");
    String labId = str(memberships.get(0), "lab_id");
    require(bytes != null && bytes.length > 0, 422, "VALIDATION_ERROR", "请选择有效的 Word (.docx) 周报文件");

    String fileName =
        (rawFileName == null || rawFileName.isBlank()) ? "周报.docx" : Path.of(rawFileName).getFileName().toString();
    String weekLabel =
        (requestedWeek != null && !requestedWeek.isBlank())
            ? requestedWeek.trim()
            : LocalDate.now().format(DateTimeFormatter.ofPattern("yyyy-MM-dd")) + " 周";

    List<String> paras = extractDocxParagraphs(bytes);
    var doneList = new ArrayList<String>();
    var issueList = new ArrayList<String>();
    var nextList = new ArrayList<String>();
    String section = "done";
    for (String p : paras) {
      if (p.length() <= 12 && p.matches("^[一二三四五1-5、.．\\s]*(遇到问题|存在问题|主要问题|困难与卡点|存在困难|困难|卡点|风险)[:：]?$")) {
        section = "issues";
        continue;
      }
      if (p.length() <= 12 && p.matches("^[一二三四五1-5、.．\\s]*(下周计划|下一步计划|下周安排|后续计划|下一步)[:：]?$")) {
        section = "next";
        continue;
      }
      if (p.length() <= 12 && p.matches("^[一二三四五1-5、.．\\s]*(本周完成|本周进展|本周工作|工作内容|工作总结)[:：]?$")) {
        section = "done";
        continue;
      }
      if ("issues".equals(section) || p.matches(".*(卡住|受阻|遇到问题|困难|尚缺).*")) {
        if (issueList.size() < 4) issueList.add(p);
      } else if ("next".equals(section) || p.matches(".*(下周计划|下一步|拟于|准备开展).*")) {
        if (nextList.size() < 4) nextList.add(p);
      } else {
        if (doneList.size() < 5) doneList.add(p);
      }
    }

    String doneText = doneList.isEmpty() ? "已上传 Word 周报原件，点击即可打开查看全文。" : String.join("；", doneList);
    String issueText = issueList.isEmpty() ? "未提及明显阻塞问题" : String.join("；", issueList);
    String nextText = nextList.isEmpty() ? "按当前阶段任务继续推进" : String.join("；", nextList);
    String summary =
        paras.isEmpty()
            ? "已归档 Word 文件《" + fileName + "》（共 " + bytes.length + " 字节）"
            : ExperienceRanking.clip(String.join(" ", paras), 220);

    String id = uid();
    Path stored = wordReportsDir().resolve(id + ".docx");
    try {
      Files.write(stored, bytes);
    } catch (Exception e) {
      throw new RuntimeException("保存 Word 周报文件失败：" + e.getMessage(), e);
    }

    Timestamp ts = Timestamp.from(Instant.now());
    jdbc.update(
        "INSERT INTO lab_word_reports (id, lab_id, student_id, week_label, file_name, stored_path, "
            + "extracted_summary, extracted_done, extracted_issues, extracted_next, status, created_at) "
            + "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'submitted', ?)",
        id,
        labId,
        actor,
        weekLabel,
        fileName,
        stored.toAbsolutePath().toString(),
        summary,
        ExperienceRanking.clip(doneText, 300),
        ExperienceRanking.clip(issueText, 240),
        ExperienceRanking.clip(nextText, 240),
        ts);

    return map(
        "id", id,
        "lab_id", labId,
        "student_id", actor,
        "student_name", userDisplayName(actor),
        "week_label", weekLabel,
        "file_name", fileName,
        "extracted_summary", summary,
        "extracted_done", ExperienceRanking.clip(doneText, 300),
        "extracted_issues", ExperienceRanking.clip(issueText, 240),
        "extracted_next", ExperienceRanking.clip(nextText, 240),
        "status", "submitted",
        "mentor_reply", "",
        "replied_by_name", "",
        "created_at", ts.toString());
  }

  public Map<String, Object> listWordReports(
      String actor, String studentId, String status, String weekLabel) {
    var memberships =
        identity.memberships(actor).stream()
            .filter(m -> !Boolean.FALSE.equals(m.get("active")))
            .toList();
    boolean isMentor = memberships.stream().anyMatch(m -> eq(m.get("role"), "mentor"));
    List<Map<String, Object>> rows;
    if (isMentor) {
      var mentoredIds =
          db.query("mentorships", "WHERE mentor_id=? AND active=true", actor).stream()
              .map(m -> str(m, "student_id"))
              .filter(Objects::nonNull)
              .distinct()
              .toList();
      if (mentoredIds.isEmpty()) {
        return map("is_mentor", true, "students", List.of(), "items", List.of());
      }
      var allRows = jdbc.queryForList("SELECT * FROM lab_word_reports ORDER BY created_at DESC");
      rows =
          allRows.stream()
              .filter(r -> mentoredIds.contains(Objects.toString(r.get("student_id"), "")))
              .toList();
    } else {
      rows =
          jdbc.queryForList(
              "SELECT * FROM lab_word_reports WHERE student_id=? ORDER BY created_at DESC", actor);
    }

    var items = new ArrayList<Map<String, Object>>();
    var studentOptions = new LinkedHashMap<String, String>();
    for (var r : rows) {
      String sid = Objects.toString(r.get("student_id"), "");
      String sname = userDisplayName(sid);
      studentOptions.putIfAbsent(sid, sname);
      String rStatus = Objects.toString(r.get("status"), "submitted");
      String rWeek = Objects.toString(r.get("week_label"), "");
      if (studentId != null && !studentId.isBlank() && !studentId.equals(sid)) continue;
      if (status != null && !status.isBlank() && !"all".equalsIgnoreCase(status) && !status.equalsIgnoreCase(rStatus)) continue;
      if (weekLabel != null && !weekLabel.isBlank() && !rWeek.contains(weekLabel)) continue;
      items.add(map(
          "id", r.get("id"),
          "lab_id", r.get("lab_id"),
          "student_id", sid,
          "student_name", sname,
          "week_label", rWeek,
          "file_name", r.get("file_name"),
          "extracted_summary", Objects.toString(r.get("extracted_summary"), ""),
          "extracted_done", Objects.toString(r.get("extracted_done"), ""),
          "extracted_issues", Objects.toString(r.get("extracted_issues"), ""),
          "extracted_next", Objects.toString(r.get("extracted_next"), ""),
          "status", rStatus,
          "mentor_replied_unread", Boolean.TRUE.equals(details.get("word_report:" + r.get("id")).get("mentor_replied_unread")),
          "mentor_reply", Objects.toString(r.get("mentor_reply"), ""),
          "replied_by_name", r.get("replied_by") == null ? "" : userDisplayName(r.get("replied_by").toString()),
          "replied_at", r.get("replied_at") == null ? "" : r.get("replied_at").toString(),
          "created_at", r.get("created_at").toString()));
    }
    var students =
        studentOptions.entrySet().stream()
            .map(e -> map("id", e.getKey(), "name", e.getValue()))
            .toList();
    return map("is_mentor", isMentor, "students", students, "items", items);
  }

  public Map<String, Object> loadWordReportFile(String actor, String reportId) {
    var rows = jdbc.queryForList("SELECT * FROM lab_word_reports WHERE id=?", reportId);
    require(!rows.isEmpty(), 404, "NOT_FOUND", "未找到该周报记录");
    var r = rows.get(0);
    String sid = Objects.toString(r.get("student_id"), "");
    String labId = Objects.toString(r.get("lab_id"), "");
    if (!eq(actor, sid)) {
      access.student(actor, sid, labId, true);
    }
    Path path = Path.of(Objects.toString(r.get("stored_path"), ""));
    require(Files.exists(path), 404, "NOT_FOUND", "原始 Word 文件不存在");
    try {
      return map("file_name", Objects.toString(r.get("file_name"), "周报.docx"), "bytes", Files.readAllBytes(path));
    } catch (Exception e) {
      throw new RuntimeException("读取 Word 文件失败：" + e.getMessage(), e);
    }
  }

  public Map<String, Object> replyWordReport(String actor, String reportId, Map<String, Object> body) {
    var rows = jdbc.queryForList("SELECT * FROM lab_word_reports WHERE id=?", reportId);
    require(!rows.isEmpty(), 404, "NOT_FOUND", "未找到该周报记录");
    var r = rows.get(0);
    String sid = Objects.toString(r.get("student_id"), "");
    String labId = Objects.toString(r.get("lab_id"), "");
    require(access.member(actor, labId, "mentor"), 403, "FORBIDDEN", "只有导师可以回复周报");
    access.student(actor, sid, labId, true);

    String reply = Objects.toString(body.get("reply"), "").trim();
    require(!reply.isEmpty(), 422, "VALIDATION_ERROR", "请填写回复意见");
    String status = Objects.toString(body.get("status"), "reviewed").trim();
    if (!Set.of("reviewed", "changes_requested").contains(status)) {
      status = "reviewed";
    }
    Timestamp ts = Timestamp.from(Instant.now());
    jdbc.update(
        "UPDATE lab_word_reports SET status=?, mentor_reply=?, replied_by=?, replied_at=? WHERE id=?",
        status,
        reply,
        actor,
        ts,
        reportId);
    details.put("word_report:" + reportId, map("mentor_replied_unread", true));
    return map(
        "id", reportId,
        "status", status,
        "mentor_replied_unread", true,
        "mentor_reply", reply,
        "replied_by_name", userDisplayName(actor),
        "replied_at", ts.toString());
  }

  public Map<String, Object> markWordReportReplyRead(String actor, String reportId) {
    var rows = jdbc.queryForList("SELECT * FROM lab_word_reports WHERE id=?", reportId);
    require(!rows.isEmpty(), 404, "NOT_FOUND", "未找到该周报记录");
    var r = rows.get(0);
    if (eq(actor, Objects.toString(r.get("student_id"), ""))) {
      details.put("word_report:" + reportId, map("mentor_replied_unread", false));
    }
    return map("id", reportId, "mentor_replied_unread", false);
  }

  public Map<String, Object> getWordReport(String actor, String reportId) {
    var rows = jdbc.queryForList("SELECT * FROM lab_word_reports WHERE id=?", reportId);
    require(!rows.isEmpty(), 404, "NOT_FOUND", "未找到该周报记录");
    var r = rows.get(0);
    String sid = Objects.toString(r.get("student_id"), "");
    String labId = Objects.toString(r.get("lab_id"), "");
    if (!eq(actor, sid)) {
      access.student(actor, sid, labId, true);
    } else {
      details.put("word_report:" + reportId, map("mentor_replied_unread", false));
    }
    return map(
        "id", r.get("id"),
        "lab_id", labId,
        "student_id", sid,
        "student_name", userDisplayName(sid),
        "week_label", Objects.toString(r.get("week_label"), ""),
        "file_name", r.get("file_name"),
        "extracted_summary", Objects.toString(r.get("extracted_summary"), ""),
        "extracted_done", Objects.toString(r.get("extracted_done"), ""),
        "extracted_issues", Objects.toString(r.get("extracted_issues"), ""),
        "extracted_next", Objects.toString(r.get("extracted_next"), ""),
        "status", Objects.toString(r.get("status"), "submitted"),
        "mentor_replied_unread", Boolean.TRUE.equals(details.get("word_report:" + reportId).get("mentor_replied_unread")),
        "mentor_reply", Objects.toString(r.get("mentor_reply"), ""),
        "replied_by_name", r.get("replied_by") == null ? "" : userDisplayName(r.get("replied_by").toString()),
        "replied_at", r.get("replied_at") == null ? "" : r.get("replied_at").toString(),
        "created_at", r.get("created_at").toString());
  }

  public Map<String, Object> deleteWordReport(String actor, String reportId) {
    var rows = jdbc.queryForList("SELECT * FROM lab_word_reports WHERE id=?", reportId);
    require(!rows.isEmpty(), 404, "NOT_FOUND", "未找到该周报记录");
    var r = rows.get(0);
    String sid = Objects.toString(r.get("student_id"), "");
    String labId = Objects.toString(r.get("lab_id"), "");
    if (!eq(actor, sid)) {
      access.student(actor, sid, labId, true);
    }
    String stored = Objects.toString(r.get("stored_path"), "");
    if (!stored.isBlank()) {
      try {
        Files.deleteIfExists(Path.of(stored));
      } catch (Exception ignored) {
      }
    }
    jdbc.update("DELETE FROM lab_word_reports WHERE id=?", reportId);
    return map("deleted", true);
  }

  // =========================================================================
  // 学生个人学籍设置（本科生/研究生 + xx级）与绑定导师/实验室详情
  // =========================================================================

  public Map<String, Object> getMyProfile(String actor) {
    var user = access.found(db.get("users", actor));
    var meta = studentProfileMeta(actor);
    var ms = db.query("mentorships", "WHERE student_id=? AND active=true", actor);
    String labId = "";
    String labName = "";
    String mentorId = "";
    String mentorName = "";
    if (!ms.isEmpty()) {
      labId = Objects.toString(ms.get(0).get("lab_id"), "");
      mentorId = Objects.toString(ms.get(0).get("mentor_id"), "");
      mentorName = userDisplayName(mentorId);
      var lab = db.get("labs", labId);
      if (lab != null) labName = Objects.toString(lab.get("name"), "");
    } else {
      var mems = identity.memberships(actor);
      if (!mems.isEmpty()) {
        labId = Objects.toString(mems.get(0).get("lab_id"), "");
        var lab = db.get("labs", labId);
        if (lab != null) labName = Objects.toString(lab.get("name"), "");
      }
    }
    return map(
        "user_id", actor,
        "username", user.get("username"),
        "display_name", user.get("display_name"),
        "account_role", user.get("account_role"),
        "degree", meta.get("degree"),
        "degree_label", meta.get("degree_label"),
        "enrollment_year", meta.get("enrollment_year"),
        "grade_label", meta.get("grade_label"),
        "lab_id", labId,
        "lab_name", labName,
        "mentor_id", mentorId,
        "mentor_name", mentorName);
  }

  public Map<String, Object> updateMyProfile(String actor, Map<String, Object> body) {
    access.found(db.get("users", actor));
    String deg = normalizeDegreeCode(str(body, "degree"));
    require(!deg.isEmpty(), 422, "VALIDATION_ERROR", "请选择本科生或研究生");
    Integer yr = normalizeEnrollmentYear(body.get("enrollment_year") != null ? body.get("enrollment_year") : body.get("grade"));
    require(yr != null, 422, "VALIDATION_ERROR", "请选择有效的入学年级（如 2023 或 25级）");
    details.put("student:" + actor, map("degree", deg, "enrollment_year", yr));
    return getMyProfile(actor);
  }

  // =========================================================================
  // 新版科研进度卡片流（学生自定阶段卡片 + 状态自动流转 + 导师建议与强制采纳锁）
  // =========================================================================

  private String resolveLabForStudent(String actor, String studentId, boolean mentorAction) {
    if (eq(actor, studentId) && !mentorAction) {
      var ms = db.query("mentorships", "WHERE student_id=? AND active=true", studentId);
      if (!ms.isEmpty()) return str(ms.get(0), "lab_id");
      var mems = identity.memberships(studentId);
      require(!mems.isEmpty(), 403, "FORBIDDEN", "请先加入实验室");
      return str(mems.get(0), "lab_id");
    }
    return access.lab(actor, studentId, true);
  }

  private void ensureNoUnadoptedSuggestionLock(String studentId, String editingCardId) {
    var pending =
        jdbc.queryForList(
            "SELECT id, title FROM research_plan_cards WHERE student_id=? AND suggestion_status='pending'",
            studentId);
    for (var p : pending) {
      String pid = Objects.toString(p.get("id"), "");
      if (editingCardId == null || !pid.equals(editingCardId)) {
        throw new cn.yanji.core.AppError(
            409,
            "SUGGESTION_NOT_ADOPTED",
            "阶段「" + Objects.toString(p.get("title"), "") + "」有未采纳的导师建议，请先点击「采纳」后再操作其他卡片");
      }
    }
  }

  private Map<String, Object> formatProgressCard(Map<String, Object> r) {
    String status = Objects.toString(r.get("status"), "not_started");
    String statusLabel = switch (status) {
      case "in_progress" -> "正在推进";
      case "completed" -> "已完成";
      default -> "未开始";
    };
    String suggestion = Objects.toString(r.get("mentor_suggestion"), "");
    String sugStatus = Objects.toString(r.get("suggestion_status"), "none");
    return map(
        "id", r.get("id"),
        "lab_id", r.get("lab_id"),
        "student_id", r.get("student_id"),
        "student_name", userDisplayName(Objects.toString(r.get("student_id"), "")),
        "sort_order", ((Number) r.get("sort_order")).intValue(),
        "title", Objects.toString(r.get("title"), ""),
        "description", Objects.toString(r.get("description"), ""),
        "status", status,
        "status_label", statusLabel,
        "mentor_suggestion", suggestion,
        "mentor_id", r.get("mentor_id"),
        "mentor_name", r.get("mentor_id") == null ? "" : userDisplayName(r.get("mentor_id").toString()),
        "suggestion_status", sugStatus,
        "created_at", r.get("created_at").toString(),
        "updated_at", r.get("updated_at").toString());
  }

  public Map<String, Object> listProgressCards(String actor, String requestedStudentId) {
    String sid = (requestedStudentId == null || requestedStudentId.isBlank()) ? actor : requestedStudentId.trim();
    if (!eq(actor, sid)) {
      access.lab(actor, sid, true);
    }
    var rows =
        jdbc.queryForList(
            "SELECT * FROM research_plan_cards WHERE student_id=? ORDER BY sort_order ASC, created_at ASC",
            sid);
    // 若该学生首次使用新版科研进度且旧 stages 表有历史阶段，自动平滑迁移初始化，避免空白
    if (rows.isEmpty()) {
      var legacyStages = db.query("stages", "WHERE student_id=? ORDER BY created_at ASC", sid);
      if (!legacyStages.isEmpty()) {
        int idx = 0;
        boolean hasActive = false;
        for (var st : legacyStages) {
          String legStatus = str(st, "status");
          String mapped;
          if ("accepted".equals(legStatus)) mapped = "completed";
          else if (!hasActive) {
            mapped = "in_progress";
            hasActive = true;
          } else {
            mapped = "not_started";
          }
          Timestamp ts = Timestamp.from(Instant.now());
          jdbc.update(
              "INSERT INTO research_plan_cards (id, lab_id, student_id, sort_order, title, description, status, suggestion_status, created_at, updated_at) "
                  + "VALUES (?, ?, ?, ?, ?, ?, ?, 'none', ?, ?)",
              uid(),
              st.get("lab_id"),
              sid,
              idx++,
              Objects.toString(st.get("title"), "科研阶段 " + idx),
              Objects.toString(st.get("goal"), ""),
              mapped,
              ts,
              ts);
        }
        rows =
            jdbc.queryForList(
                "SELECT * FROM research_plan_cards WHERE student_id=? ORDER BY sort_order ASC, created_at ASC",
                sid);
      }
    }
    var items = rows.stream().map(this::formatProgressCard).toList();
    boolean hasPendingSuggestion =
        items.stream().anyMatch(c -> "pending".equals(c.get("suggestion_status")));
    return map(
        "student_id", sid,
        "student_name", userDisplayName(sid),
        "locked_by_suggestion", hasPendingSuggestion,
        "items", items);
  }

  public Map<String, Object> createProgressCard(String actor, Map<String, Object> body) {
    String sid = str(body, "student_id");
    if (sid == null || sid.isBlank()) sid = actor;
    require(eq(actor, sid), 403, "FORBIDDEN", "科研计划阶段由学生本人创建");
    String labId = resolveLabForStudent(actor, sid, false);
    ensureNoUnadoptedSuggestionLock(sid, null);

    String title = Objects.toString(body.get("title"), "").trim();
    require(!title.isEmpty() && title.length() <= 200, 422, "VALIDATION_ERROR", "请填写阶段标题（最多200字）");
    String description = Objects.toString(body.get("description"), "").trim();

    var existing =
        jdbc.queryForList(
            "SELECT * FROM research_plan_cards WHERE student_id=? ORDER BY sort_order ASC, created_at ASC",
            sid);
    int nextOrder =
        existing.isEmpty()
            ? 0
            : (((Number) existing.get(existing.size() - 1).get("sort_order")).intValue() + 1);
    // 第一个卡片创建后默认是正在推进，后续默认是未开始
    String defaultStatus = existing.isEmpty() ? "in_progress" : "not_started";
    String reqStatus = Objects.toString(body.get("status"), defaultStatus).trim();
    if (!Set.of("not_started", "in_progress", "completed").contains(reqStatus)) {
      reqStatus = defaultStatus;
    }

    String id = uid();
    Timestamp ts = Timestamp.from(Instant.now());
    jdbc.update(
        "INSERT INTO research_plan_cards (id, lab_id, student_id, sort_order, title, description, status, suggestion_status, created_at, updated_at) "
            + "VALUES (?, ?, ?, ?, ?, ?, ?, 'none', ?, ?)",
        id,
        labId,
        sid,
        nextOrder,
        title,
        description,
        reqStatus,
        ts,
        ts);
    return listProgressCards(actor, sid);
  }

  public Map<String, Object> updateProgressCard(String actor, String cardId, Map<String, Object> body) {
    var rows = jdbc.queryForList("SELECT * FROM research_plan_cards WHERE id=?", cardId);
    require(!rows.isEmpty(), 404, "NOT_FOUND", "阶段卡片不存在");
    var card = rows.get(0);
    String sid = Objects.toString(card.get("student_id"), "");
    require(eq(actor, sid), 403, "FORBIDDEN", "只有学生本人可以编辑科研进度卡片");
    ensureNoUnadoptedSuggestionLock(sid, cardId);

    String title =
        body.containsKey("title")
            ? Objects.toString(body.get("title"), "").trim()
            : Objects.toString(card.get("title"), "");
    require(!title.isEmpty() && title.length() <= 200, 422, "VALIDATION_ERROR", "阶段标题不能为空");
    String description =
        body.containsKey("description")
            ? Objects.toString(body.get("description"), "").trim()
            : Objects.toString(card.get("description"), "");
    String oldStatus = Objects.toString(card.get("status"), "not_started");
    String newStatus =
        body.containsKey("status")
            ? Objects.toString(body.get("status"), oldStatus).trim()
            : oldStatus;
    require(
        Set.of("not_started", "in_progress", "completed").contains(newStatus),
        422,
        "VALIDATION_ERROR",
        "状态必须是 not_started、in_progress 或 completed");

    Timestamp ts = Timestamp.from(Instant.now());
    jdbc.update(
        "UPDATE research_plan_cards SET title=?, description=?, status=?, updated_at=? WHERE id=?",
        title,
        description,
        newStatus,
        ts,
        cardId);

    // 当该卡片被调成已完成时，紧接的下一张未开始卡片自动变为正在推进
    if (!"completed".equals(oldStatus) && "completed".equals(newStatus)) {
      var allCards =
          jdbc.queryForList(
              "SELECT * FROM research_plan_cards WHERE student_id=? ORDER BY sort_order ASC, created_at ASC",
              sid);
      boolean foundCurrent = false;
      for (var c : allCards) {
        if (cardId.equals(Objects.toString(c.get("id"), ""))) {
          foundCurrent = true;
          continue;
        }
        if (foundCurrent) {
          if ("not_started".equals(Objects.toString(c.get("status"), ""))) {
            jdbc.update(
                "UPDATE research_plan_cards SET status='in_progress', updated_at=? WHERE id=?",
                ts,
                c.get("id"));
          }
          break;
        }
      }
    }
    return listProgressCards(actor, sid);
  }

  public Map<String, Object> deleteProgressCard(String actor, String cardId) {
    var rows = jdbc.queryForList("SELECT * FROM research_plan_cards WHERE id=?", cardId);
    require(!rows.isEmpty(), 404, "NOT_FOUND", "阶段卡片不存在");
    var card = rows.get(0);
    String sid = Objects.toString(card.get("student_id"), "");
    String labId = Objects.toString(card.get("lab_id"), "");
    boolean isOwner = eq(actor, sid);
    if (!isOwner) {
      require(access.member(actor, labId, "mentor"), 403, "FORBIDDEN", "无权删除该科研进度卡片");
      access.student(actor, sid, labId, true);
    } else {
      ensureNoUnadoptedSuggestionLock(sid, cardId);
    }
    jdbc.update("DELETE FROM research_plan_cards WHERE id=?", cardId);
    return listProgressCards(actor, sid);
  }

  public Map<String, Object> suggestProgressCard(String actor, String cardId, Map<String, Object> body) {
    var rows = jdbc.queryForList("SELECT * FROM research_plan_cards WHERE id=?", cardId);
    require(!rows.isEmpty(), 404, "NOT_FOUND", "阶段卡片不存在");
    var card = rows.get(0);
    String sid = Objects.toString(card.get("student_id"), "");
    String labId = Objects.toString(card.get("lab_id"), "");
    require(access.member(actor, labId, "mentor"), 403, "FORBIDDEN", "只有导师可以填写科研进度建议");
    access.student(actor, sid, labId, true);

    String suggestion = Objects.toString(body.get("suggestion"), "").trim();
    require(!suggestion.isEmpty() && suggestion.length() <= 2000, 422, "VALIDATION_ERROR", "请填写具体的导师建议");
    Timestamp ts = Timestamp.from(Instant.now());
    jdbc.update(
        "UPDATE research_plan_cards SET mentor_suggestion=?, mentor_id=?, suggestion_status='pending', updated_at=? WHERE id=?",
        suggestion,
        actor,
        ts,
        cardId);
    return listProgressCards(actor, sid);
  }

  public Map<String, Object> adoptProgressCard(String actor, String cardId) {
    var rows = jdbc.queryForList("SELECT * FROM research_plan_cards WHERE id=?", cardId);
    require(!rows.isEmpty(), 404, "NOT_FOUND", "阶段卡片不存在");
    var card = rows.get(0);
    String sid = Objects.toString(card.get("student_id"), "");
    require(eq(actor, sid), 403, "FORBIDDEN", "只有学生本人可以采纳导师建议");
    String desc = Objects.toString(card.get("description"), "").trim();
    String sug = Objects.toString(card.get("mentor_suggestion"), "").trim();
    String mergedDesc = desc;
    if (!sug.isEmpty()) {
      String line = "导师建议：" + sug;
      if (!desc.contains(line)) {
        mergedDesc = desc.isEmpty() ? line : (desc + "\n" + line);
      }
    }
    Timestamp ts = Timestamp.from(Instant.now());
    jdbc.update(
        "UPDATE research_plan_cards SET description=?, mentor_suggestion='', suggestion_status='none', updated_at=? WHERE id=?",
        mergedDesc,
        ts,
        cardId);
    return listProgressCards(actor, sid);
  }

  /** 获取用于注入 AI 助教提示词的「正在推进 + 已完成」科研进度摘要 */
  public List<Map<String, Object>> activeAndCompletedProgressCards(String studentId) {
    var full = listProgressCards(studentId, studentId);
    return list(full.get("items")).stream()
        .map(cn.yanji.core.Data::obj)
        .filter(c -> Set.of("in_progress", "completed").contains(Objects.toString(c.get("status"), "")))
        .toList();
  }

  // =========================================================================
  // 学生阅读 / 下载实验室论文与经验埋点（供导师端 Agent 查询学生资料使用情况）
  // =========================================================================

  public void logResourceEventQuietly(
      String actor, String labId, String resourceType, String resourceId, String title, String action) {
    try {
      if (actor == null || actor.isBlank()) return;
      var u = db.get("users", actor);
      if (u == null || !"student".equals(str(u, "account_role"))) return;
      logResourceEvent(actor, labId, resourceType, resourceId, title, action);
    } catch (Exception ignored) {
    }
  }

  public Map<String, Object> logResourceEvent(
      String actor, String labId, String resourceType, String resourceId, String title, String action) {
    String resolvedLab = (labId == null || labId.isBlank()) ? resolveLabForStudent(actor, actor, false) : labId;
    String id = uid();
    Timestamp ts = Timestamp.from(Instant.now());
    jdbc.update(
        "INSERT INTO student_resource_events (id, lab_id, student_id, resource_type, resource_id, resource_title, action, created_at) "
            + "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
        id,
        resolvedLab,
        actor,
        Objects.toString(resourceType, "paper"),
        Objects.toString(resourceId, ""),
        ExperienceRanking.clip(Objects.toString(title, "实验室资料"), 240),
        Objects.toString(action, "view"),
        ts);
    return map("id", id, "recorded", true);
  }

  public List<Map<String, Object>> listStudentResourceEvents(String studentId, int days) {
    Timestamp cutoff = Timestamp.from(Instant.now().minusSeconds(Math.max(1, days) * 86400L));
    var rows =
        jdbc.queryForList(
            "SELECT * FROM student_resource_events WHERE student_id=? AND created_at >= ? ORDER BY created_at DESC",
            studentId,
            cutoff);
    var seen = new LinkedHashSet<String>();
    var out = new ArrayList<Map<String, Object>>();
    for (var r : rows) {
      String key = r.get("resource_type") + ":" + r.get("resource_id");
      if (!seen.add(key)) continue;
      out.add(map(
          "resource_type", r.get("resource_type"),
          "resource_id", r.get("resource_id"),
          "resource_title", r.get("resource_title"),
          "action", r.get("action"),
          "created_at", r.get("created_at").toString()));
      if (out.size() >= 15) break;
    }
    return out;
  }
}
