package cn.yanji.controller;

import static cn.yanji.core.Data.*;

import cn.yanji.core.AppError;
import cn.yanji.mapper.Repository;
import cn.yanji.service.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.time.DayOfWeek;
import java.time.Instant;
import java.time.LocalDate;
import java.time.temporal.TemporalAdjusters;
import java.util.*;
import org.springframework.core.env.Environment;
import org.springframework.http.ResponseEntity;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.web.bind.annotation.*;

/**
 * 内部 Agent Tool-Calling 专属数据网关（/internal/v1/agent-tools/**）。
 * 严格执行 X-Service-Key + X-Run-Lease + X-Run-Attempt 租约与角色权限校验。
 */
@RestController
@RequestMapping("/internal/v1/agent-tools")
public class InternalAgentToolsController {
  private final Repository db;
  private final CollaborationDetails details;
  private final Access access;
  private final IdentityService identity;
  private final InternalAgentService internal;
  private final RecordService records;
  private final GovernanceService governance;
  private final Environment env;
  private final TransactionTemplate tx;

  public InternalAgentToolsController(
      Repository db,
      CollaborationDetails details,
      Access access,
      IdentityService identity,
      InternalAgentService internal,
      RecordService records,
      GovernanceService governance,
      Environment env,
      PlatformTransactionManager tm) {
    this.db = db;
    this.details = details;
    this.access = access;
    this.identity = identity;
    this.internal = internal;
    this.records = records;
    this.governance = governance;
    this.env = env;
    this.tx = new TransactionTemplate(tm);
  }

  private Map<String, Object> verifyRun(
      String runId, String serviceKey, String leaseToken, String attemptHeader) {
    String configured = env.getProperty("yanji.internal-service-key", "");
    require(configured.length() >= 32, 503, "SERVICE_NOT_CONFIGURED", "内部服务身份尚未配置");
    require(
        serviceKey != null
            && MessageDigest.isEqual(
                configured.getBytes(StandardCharsets.UTF_8),
                serviceKey.getBytes(StandardCharsets.UTF_8)),
        401,
        "SERVICE_UNAUTHORIZED",
        "内部服务身份无效");
    int attempt = 0;
    try {
      if (attemptHeader != null && !attemptHeader.isBlank()) {
        attempt = Integer.parseInt(attemptHeader.trim());
      }
    } catch (NumberFormatException ignored) {
    }
    return internal.verifyActiveRun(runId, leaseToken, attempt);
  }

  private void requireMentorActor(String actor) {
    boolean mentor =
        identity.memberships(actor).stream().anyMatch(m -> eq(m.get("role"), "mentor"));
    require(mentor, 403, "FORBIDDEN", "该工具仅限导师角色调用");
  }

  private String userName(String uid) {
    if (uid == null || uid.isBlank()) return "";
    var u = db.get("users", uid);
    if (u == null) return "";
    String dn = str(u, "display_name");
    return (dn != null && !dn.isBlank()) ? dn : Objects.toString(u.get("username"), "");
  }

  private static String taskStatusLabel(String st) {
    return switch (Objects.toString(st, "todo")) {
      case "in_progress" -> "进行中";
      case "blocked" -> "遇到困难";
      case "submitted" -> "待验收";
      case "completed" -> "已完成";
      default -> "待开始";
    };
  }

  private static String joinReportItems(Object raw) {
    var list = list(raw);
    if (list.isEmpty()) return "";
    var texts = new ArrayList<String>();
    for (Object item : list) {
      if (item instanceof Map<?, ?>) {
        String t = str(obj(item), "text");
        if (t != null && !t.isBlank()) texts.add(t.trim());
      } else if (item != null) {
        String t = item.toString().trim();
        if (!t.isBlank()) texts.add(t);
      }
    }
    return String.join("；", texts);
  }

  /** 工具 1：获取学生近两周任务进展、周报内容、导师评语与当前科研进度 */
  @GetMapping("/{runId}/student-weekly-context")
  public ResponseEntity<?> studentWeeklyContext(
      @PathVariable String runId,
      @RequestHeader(value = "X-Service-Key", required = false) String serviceKey,
      @RequestHeader(value = "X-Run-Lease", required = false) String lease,
      @RequestHeader(value = "X-Run-Attempt", required = false) String attempt) {
    return ResponseEntity.ok(
        tx.execute(
            s -> {
              var run = verifyRun(runId, serviceKey, lease, attempt);
              String sid = str(run, "student_id");
              String labId = str(run, "lab_id");
              LocalDate thisMonday =
                  LocalDate.now().with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY));
              LocalDate lastMonday = thisMonday.minusWeeks(1);

              var taskRows =
                  db.query(
                      "tasks",
                      "WHERE student_id=? AND lab_id=? ORDER BY created_at DESC",
                      sid,
                      labId);
              var tasksOut = new ArrayList<Map<String, Object>>();
              for (var t : taskRows) {
                String tid = str(t, "id");
                String fb =
                    Objects.toString(
                        details.get("task:" + tid).getOrDefault("mentor_feedback", ""), "");
                var exps =
                    db.query(
                        "experiments",
                        "WHERE task_id=? AND owner_id=? ORDER BY created_at DESC",
                        tid,
                        sid);
                var expSummaries =
                    exps.stream()
                        .limit(3)
                        .map(
                            e ->
                                map(
                                    "title", e.get("title"),
                                    "summary",
                                        Objects.toString(
                                            e.get("result_summary"),
                                            Objects.toString(e.get("hypothesis"), "")),
                                    "status", e.get("status")))
                        .toList();
                String createdAt = Objects.toString(t.get("created_at"), "");
                String day = createdAt.length() >= 10 ? createdAt.substring(0, 10) : "";
                String weekTag =
                    !day.isEmpty() && day.compareTo(thisMonday.toString()) >= 0
                        ? "本周"
                        : (!day.isEmpty() && day.compareTo(lastMonday.toString()) >= 0
                            ? "上周"
                            : "近期");
                tasksOut.add(
                    map(
                        "id", tid,
                        "title", t.get("title"),
                        "description", Objects.toString(t.get("description"), ""),
                        "type", Objects.toString(t.get("type"), "other"),
                        "status", t.get("status"),
                        "status_label", taskStatusLabel(str(t, "status")),
                        "due_at", t.get("due_at"),
                        "acceptance_criteria", list(t.get("acceptance_criteria")),
                        "mentor_feedback", fb,
                        "experiments", expSummaries,
                        "week_tag", weekTag,
                        "created_at", createdAt));
              }

              var reportsOut = new ArrayList<Map<String, Object>>();
              var onlineReports =
                  db.query(
                      "weekly_reports",
                      "WHERE student_id=? AND lab_id=? ORDER BY week_start DESC, created_at DESC",
                      sid,
                      labId);
              for (var wr : onlineReports.stream().limit(4).toList()) {
                var revs =
                    db.query(
                        "mentor_reviews",
                        "WHERE report_id=? ORDER BY created_at DESC",
                        wr.get("id"));
                String mentorComment =
                    revs.isEmpty() ? "" : Objects.toString(revs.get(0).get("body"), "");
                reportsOut.add(
                    map(
                        "report_kind", "online",
                        "id", wr.get("id"),
                        "week_label", wr.get("week_start"),
                        "status", wr.get("status"),
                        "done_text", joinReportItems(wr.get("done_items")),
                        "issues_text", joinReportItems(wr.get("issues")),
                        "next_text", joinReportItems(wr.get("next_plan")),
                        "help_text", joinReportItems(wr.get("help_needed")),
                        "mentor_feedback", mentorComment));
              }
              var wordReports = governance.listWordReports(sid, sid, null, null);
              for (Object rawWr : list(wordReports.get("items")).stream().limit(4).toList()) {
                var w = obj(rawWr);
                reportsOut.add(
                    map(
                        "report_kind", "word",
                        "id", w.get("id"),
                        "week_label", w.get("week_label"),
                        "file_name", w.get("file_name"),
                        "status", w.get("status"),
                        "done_text", w.get("extracted_done"),
                        "issues_text", w.get("extracted_issues"),
                        "next_text", w.get("extracted_next"),
                        "mentor_feedback", w.get("mentor_reply")));
              }

              return map(
                  "student_id", sid,
                  "student_name", userName(sid),
                  "current_week_start", thisMonday.toString(),
                  "last_week_start", lastMonday.toString(),
                  "tasks", tasksOut,
                  "reports", reportsOut,
                  "progress_cards", governance.activeAndCompletedProgressCards(sid));
            }));
  }

  /** 工具 2：检索实验室共享资料库（论文、脱敏案例、导师经验） */
  @GetMapping("/{runId}/lab-resources")
  public ResponseEntity<?> labResources(
      @PathVariable String runId,
      @RequestParam(value = "query", required = false) String query,
      @RequestHeader(value = "X-Service-Key", required = false) String serviceKey,
      @RequestHeader(value = "X-Run-Lease", required = false) String lease,
      @RequestHeader(value = "X-Run-Attempt", required = false) String attempt) {
    return ResponseEntity.ok(
        tx.execute(
            s -> {
              var run = verifyRun(runId, serviceKey, lease, attempt);
              String actor = str(run, "requested_by");
              String sid = str(run, "student_id");
              String labId = str(run, "lab_id");

              // 组合用户 query + 学生近期任务标题与周报主题做智能相关性打分
              var seedBuilder = new StringBuilder(Objects.toString(query, ""));
              for (var t :
                  db.query(
                      "tasks",
                      "WHERE student_id=? AND lab_id=? ORDER BY created_at DESC",
                      sid,
                      labId).stream().limit(6).toList()) {
                seedBuilder.append(" ").append(Objects.toString(t.get("title"), ""));
                seedBuilder.append(" ").append(Objects.toString(t.get("description"), ""));
              }
              var terms = LexicalSearch.terms(seedBuilder.toString());

              var rawPapers =
                  db.query(
                      "papers",
                      "WHERE lab_id=? AND revoked_at IS NULL ORDER BY created_at DESC",
                      labId);
              var scoredPapers = new ArrayList<Map<String, Object>>();
              for (var p : rawPapers) {
                if (!access.source(actor, p)) continue;
                String cat =
                    Objects.toString(
                        details.get("paper:" + p.get("id")).getOrDefault("category", "文献学习"),
                        "文献学习");
                String title = Objects.toString(p.get("title"), "");
                String authors = Objects.toString(p.get("authors"), "");
                long score =
                    terms.isEmpty()
                        ? 1L
                        : LexicalSearch.score(title + " " + authors + " " + cat, terms);
                if (query != null
                    && !query.isBlank()
                    && title.toLowerCase(Locale.ROOT).contains(query.trim().toLowerCase(Locale.ROOT))) {
                  score += 20L;
                }
                String fileId = str(p, "file_id");
                scoredPapers.add(
                    map(
                        "paper_id", p.get("id"),
                        "file_id", fileId,
                        "title", title,
                        "authors", authors,
                        "publication_year", p.get("publication_year"),
                        "category", cat,
                        "download_path", fileId == null ? null : ("/files/" + fileId + "/download"),
                        "score", score));
              }
              scoredPapers.sort(
                  (a, b) ->
                      Long.compare(
                          ((Number) b.get("score")).longValue(),
                          ((Number) a.get("score")).longValue()));

              var exemplarRes = governance.listExemplars(actor, labId, null, null);
              var allExemplars =
                  list(exemplarRes.get("items")).stream()
                      .map(cn.yanji.core.Data::obj)
                      .sorted(
                          (a, b) -> {
                            long sa =
                                LexicalSearch.score(
                                    a.get("title") + " " + a.get("takeaway") + " " + a.get("excerpt"),
                                    terms);
                            long sb =
                                LexicalSearch.score(
                                    b.get("title") + " " + b.get("takeaway") + " " + b.get("excerpt"),
                                    terms);
                            return Long.compare(sb, sa);
                          })
                      .limit(5)
                      .toList();

              var ruleRows =
                  db.query(
                      "stage_rule_sets",
                      "WHERE lab_id=? AND archived_at IS NULL ORDER BY created_at DESC",
                      labId);
              var guidances = new ArrayList<Map<String, Object>>();
              for (var r : ruleRows.stream().limit(5).toList()) {
                var rj = obj(r.get("rules_json"));
                guidances.add(
                    map(
                        "id", r.get("id"),
                        "title", Objects.toString(rj.get("title"), Objects.toString(r.get("name"), "导师科研经验")),
                        "content", Objects.toString(rj.get("content"), ""),
                        "requirements", list(rj.get("requirements"))));
              }

              return map(
                  "papers", scoredPapers.stream().limit(6).toList(),
                  "exemplars", allExemplars,
                  "mentor_guidances", guidances);
            }));
  }

  /** 工具 3（导师专属）：查询未看的周报列表（聚合在线周报与 Word 周报） */
  @GetMapping("/{runId}/mentor/unread-reports")
  public ResponseEntity<?> mentorUnreadReports(
      @PathVariable String runId,
      @RequestParam(value = "scope", required = false, defaultValue = "all") String scope,
      @RequestHeader(value = "X-Service-Key", required = false) String serviceKey,
      @RequestHeader(value = "X-Run-Lease", required = false) String lease,
      @RequestHeader(value = "X-Run-Attempt", required = false) String attempt) {
    return ResponseEntity.ok(
        tx.execute(
            s -> {
              var run = verifyRun(runId, serviceKey, lease, attempt);
              String actor = str(run, "requested_by");
              requireMentorActor(actor);

              var msList = db.query("mentorships", "WHERE mentor_id=? AND active=TRUE", actor);
              var mentoredIds = new LinkedHashSet<String>();
              for (var ms : msList) mentoredIds.add(str(ms, "student_id"));

              var unread = new ArrayList<Map<String, Object>>();
              // 1. Word 周报（status = 'submitted' 表示未审阅）
              var wordRes = governance.listWordReports(actor, null, "submitted", null);
              for (Object raw : list(wordRes.get("items"))) {
                var w = obj(raw);
                unread.add(
                    map(
                        "report_kind", "word",
                        "report_id", w.get("id"),
                        "student_id", w.get("student_id"),
                        "student_name", w.get("student_name"),
                        "title", w.get("student_name") + " · " + w.get("file_name"),
                        "file_name", w.get("file_name"),
                        "week_label", w.get("week_label"),
                        "done_summary", w.get("extracted_done"),
                        "issues_summary", w.get("extracted_issues"),
                        "next_summary", w.get("extracted_next"),
                        "status", w.get("status"),
                        "mentor_reply", w.get("mentor_reply"),
                        "created_at", w.get("created_at")));
              }
              // 2. 在线结构化周报（status = 'submitted' 表示待审阅未看）
              for (String sid : mentoredIds) {
                var onlineList =
                    db.query(
                        "weekly_reports",
                        "WHERE student_id=? AND status='submitted' ORDER BY week_start DESC, created_at DESC",
                        sid);
                for (var wr : onlineList) {
                  String sName = userName(sid);
                  String weekStart = Objects.toString(wr.get("week_start"), "");
                  unread.add(
                      map(
                          "report_kind", "online",
                          "report_id", wr.get("id"),
                          "student_id", sid,
                          "student_name", sName,
                          "title", sName + " · " + weekStart + " 周报",
                          "file_name", "",
                          "week_label", weekStart,
                          "done_summary", joinReportItems(wr.get("done_items")),
                          "issues_summary", joinReportItems(wr.get("issues")),
                          "next_summary", joinReportItems(wr.get("next_plan")),
                          "status", "submitted",
                          "mentor_reply", "",
                          "created_at", Objects.toString(wr.get("created_at"), "")));
                }
              }
              unread.sort(
                  (a, b) ->
                      Objects.toString(b.get("created_at"), "")
                          .compareTo(Objects.toString(a.get("created_at"), "")));
              return map("count", unread.size(), "items", unread);
            }));
  }

  /** 工具 4（导师专属）：查询某位同学近两周进度（任务、周报、近期问 AI 的问题、看过的论文与经验） */
  @GetMapping("/{runId}/mentor/student-progress")
  public ResponseEntity<?> mentorStudentProgress(
      @PathVariable String runId,
      @RequestParam(value = "student_query", required = false) String studentQuery,
      @RequestHeader(value = "X-Service-Key", required = false) String serviceKey,
      @RequestHeader(value = "X-Run-Lease", required = false) String lease,
      @RequestHeader(value = "X-Run-Attempt", required = false) String attempt) {
    return ResponseEntity.ok(
        tx.execute(
            s -> {
              var run = verifyRun(runId, serviceKey, lease, attempt);
              String actor = str(run, "requested_by");
              requireMentorActor(actor);

              var msList = db.query("mentorships", "WHERE mentor_id=? AND active=TRUE ORDER BY id", actor);
              require(!msList.isEmpty(), 404, "NOT_FOUND", "当前名下暂无绑定学生");

              String targetSid = null;
              String targetLab = null;
              String q = studentQuery == null ? "" : studentQuery.trim();
              if (!q.isEmpty()) {
                for (var ms : msList) {
                  String sid = str(ms, "student_id");
                  String sname = userName(sid);
                  var u = db.get("users", sid);
                  String uname = u == null ? "" : Objects.toString(u.get("username"), "");
                  if (sid.equalsIgnoreCase(q)
                      || sname.contains(q)
                      || q.contains(sname)
                      || (!uname.isEmpty() && uname.equalsIgnoreCase(q))) {
                    targetSid = sid;
                    targetLab = str(ms, "lab_id");
                    break;
                  }
                }
              }
              if (targetSid == null) {
                String fallbackSid = str(run, "student_id");
                for (var ms : msList) {
                  if (eq(ms.get("student_id"), fallbackSid)) {
                    targetSid = fallbackSid;
                    targetLab = str(ms, "lab_id");
                    break;
                  }
                }
              }
              if (targetSid == null) {
                targetSid = str(msList.get(0), "student_id");
                targetLab = str(msList.get(0), "lab_id");
              }

              LocalDate thisMonday =
                  LocalDate.now().with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY));
              LocalDate lastMonday = thisMonday.minusWeeks(1);
              String twoWeeksCutoff = lastMonday.toString();

              var allTasks =
                  db.query(
                      "tasks",
                      "WHERE student_id=? AND lab_id=? ORDER BY created_at DESC",
                      targetSid,
                      targetLab);
              var tasksOut = new ArrayList<Map<String, Object>>();
              for (var t : allTasks) {
                String createdAt = Objects.toString(t.get("created_at"), "");
                String day = createdAt.length() >= 10 ? createdAt.substring(0, 10) : "";
                boolean inTwoWeeks = day.isEmpty() || day.compareTo(twoWeeksCutoff) >= 0;
                boolean activeTask = !"completed".equals(str(t, "status"));
                if (!inTwoWeeks && !activeTask && tasksOut.size() >= 6) continue;
                String weekTag =
                    !day.isEmpty() && day.compareTo(thisMonday.toString()) >= 0
                        ? "本周"
                        : (!day.isEmpty() && day.compareTo(lastMonday.toString()) >= 0
                            ? "上周"
                            : "当前推进");
                String tid = str(t, "id");
                tasksOut.add(
                    map(
                        "task_id", tid,
                        "title", t.get("title"),
                        "description", Objects.toString(t.get("description"), ""),
                        "status", t.get("status"),
                        "status_label", taskStatusLabel(str(t, "status")),
                        "type", Objects.toString(t.get("type"), "other"),
                        "due_at", t.get("due_at"),
                        "week_tag", weekTag,
                        "mentor_feedback",
                            Objects.toString(
                                details.get("task:" + tid).getOrDefault("mentor_feedback", ""),
                                "")));
                if (tasksOut.size() >= 12) break;
              }

              var recentReports = new ArrayList<Map<String, Object>>();
              for (var wr :
                  db.query(
                          "weekly_reports",
                          "WHERE student_id=? AND lab_id=? AND status<>'draft' ORDER BY week_start DESC",
                          targetSid,
                          targetLab)
                      .stream()
                      .limit(2)
                      .toList()) {
                recentReports.add(
                    map(
                        "report_kind", "online",
                        "report_id", wr.get("id"),
                        "week_label", wr.get("week_start"),
                        "status", wr.get("status"),
                        "done_summary", joinReportItems(wr.get("done_items")),
                        "issues_summary", joinReportItems(wr.get("issues")),
                        "next_summary", joinReportItems(wr.get("next_plan"))));
              }
              var wordList = governance.listWordReports(actor, targetSid, null, null);
              for (Object raw : list(wordList.get("items")).stream().limit(2).toList()) {
                var w = obj(raw);
                recentReports.add(
                    map(
                        "report_kind", "word",
                        "report_id", w.get("id"),
                        "week_label", w.get("week_label"),
                        "file_name", w.get("file_name"),
                        "status", w.get("status"),
                        "done_summary", w.get("extracted_done"),
                        "issues_summary", w.get("extracted_issues"),
                        "next_summary", w.get("extracted_next")));
              }

              var aiDialogue = governance.evaluateStudentAiDialogue(targetSid, targetLab);
              var resourceEvents = governance.listStudentResourceEvents(targetSid, 21);
              var notes =
                  db.query(
                          "reading_notes",
                          "WHERE owner_id=? AND lab_id=? ORDER BY created_at DESC",
                          targetSid,
                          targetLab)
                      .stream()
                      .limit(5)
                      .map(
                          n -> {
                            var p = db.get("papers", str(n, "paper_id"));
                            return map(
                                "paper_id", n.get("paper_id"),
                                "paper_title", p == null ? "实验室文献" : p.get("title"),
                                "takeaway", Objects.toString(n.get("key_points"), ""));
                          })
                      .toList();

              return map(
                  "student_id", targetSid,
                  "student_name", userName(targetSid),
                  "tasks", tasksOut,
                  "recent_reports", recentReports,
                  "ai_dialogue", aiDialogue,
                  "used_resources", resourceEvents,
                  "reading_notes", notes,
                  "progress_cards", governance.activeAndCompletedProgressCards(targetSid));
            }));
  }

  /** 工具 5（导师专属）：按时间区间查询实验室同学考勤迟到统计（按同级分组柱状图） */
  @GetMapping("/{runId}/mentor/attendance-stats")
  public ResponseEntity<?> mentorAttendanceStats(
      @PathVariable String runId,
      @RequestParam(value = "start_date", required = false) String startDate,
      @RequestParam(value = "end_date", required = false) String endDate,
      @RequestParam(value = "period_label", required = false) String periodLabel,
      @RequestHeader(value = "X-Service-Key", required = false) String serviceKey,
      @RequestHeader(value = "X-Run-Lease", required = false) String lease,
      @RequestHeader(value = "X-Run-Attempt", required = false) String attempt) {
    return ResponseEntity.ok(
        tx.execute(
            s -> {
              var run = verifyRun(runId, serviceKey, lease, attempt);
              String actor = str(run, "requested_by");
              requireMentorActor(actor);

              LocalDate today = LocalDate.now();
              String start =
                  (startDate == null || startDate.isBlank())
                      ? today.withDayOfMonth(1).toString()
                      : startDate.trim();
              String end =
                  (endDate == null || endDate.isBlank()) ? today.toString() : endDate.trim();
              String label =
                  (periodLabel == null || periodLabel.isBlank())
                      ? (start + " 至 " + end)
                      : periodLabel.trim();

              var stats = governance.listTardiness(actor, null, null, null, start, end);
              return map(
                  "period_label", label,
                  "start_date", start,
                  "end_date", end,
                  "total_count", stats.get("total_count"),
                  "total_students", stats.get("total_students"),
                  "cohorts", stats.get("cohort_charts"),
                  "by_student", stats.get("by_student"));
            }));
  }

  /** 工具 6（导师专属）：获取本周全组同学进展详情与 AI 对话记录，用于生成三态卡片与全组简报 */
  @GetMapping("/{runId}/mentor/lab-progress")
  public ResponseEntity<?> mentorLabProgress(
      @PathVariable String runId,
      @RequestHeader(value = "X-Service-Key", required = false) String serviceKey,
      @RequestHeader(value = "X-Run-Lease", required = false) String lease,
      @RequestHeader(value = "X-Run-Attempt", required = false) String attempt) {
    return ResponseEntity.ok(
        tx.execute(
            s -> {
              var run = verifyRun(runId, serviceKey, lease, attempt);
              String actor = str(run, "requested_by");
              requireMentorActor(actor);

              var radar = governance.labRadar(actor);
              var brief = governance.mentorWeeklyBrief(actor);
              var dialogues = new ArrayList<Map<String, Object>>();
              for (Object rawCard : list(radar.get("students"))) {
                var card = obj(rawCard);
                String sid = str(card, "student_id");
                String labId = str(card, "lab_id");
                dialogues.add(
                    map(
                        "student_id", sid,
                        "student_name", card.get("name"),
                        "dialogue", governance.evaluateStudentAiDialogue(sid, labId)));
              }
              return map(
                  "radar", radar,
                  "weekly_brief", brief,
                  "student_dialogues", dialogues);
            }));
  }
}
