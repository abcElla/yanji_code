package cn.yanji.controller;

import static cn.yanji.core.Data.*;

import cn.yanji.service.GovernanceService;
import cn.yanji.service.IdentityService;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.Map;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.multipart.MultipartFile;

/** 研迹 3.0 科研治理专属接口（独立前缀 /api/v1/governance，与既有 OpenAPI 3.3 契约零冲突）。 */
@RestController
@RequestMapping("/api/v1/governance")
public class GovernanceController {
  private final IdentityService identity;
  private final GovernanceService governance;
  private final TransactionTemplate tx;

  public GovernanceController(
      IdentityService identity,
      GovernanceService governance,
      PlatformTransactionManager tm) {
    this.identity = identity;
    this.governance = governance;
    this.tx = new TransactionTemplate(tm);
  }

  private ResponseEntity<?> ok(Object data) {
    return ResponseEntity.ok(map("code", 0, "message", "ok", "data", data));
  }

  @GetMapping("/theses/{thesisId}/charter")
  public ResponseEntity<?> getCharter(
      @RequestHeader("Authorization") String auth, @PathVariable String thesisId) {
    return ok(tx.execute(s -> governance.getCharter(identity.actor(auth), thesisId)));
  }

  @PutMapping("/theses/{thesisId}/charter")
  public ResponseEntity<?> upsertCharter(
      @RequestHeader("Authorization") String auth,
      @PathVariable String thesisId,
      @RequestBody Map<String, Object> body) {
    return ok(tx.execute(s -> governance.upsertCharter(identity.actor(auth), thesisId, body)));
  }

  @PostMapping("/theses/{thesisId}/preflight-audit")
  public ResponseEntity<?> preflightAudit(
      @RequestHeader("Authorization") String auth,
      @PathVariable String thesisId,
      @RequestBody(required = false) Map<String, Object> body) {
    return ok(
        tx.execute(
            s -> governance.preflightAudit(
                identity.actor(auth), thesisId, body == null ? map() : body)));
  }

  @PostMapping("/theses/{thesisId}/adversarial-review")
  public ResponseEntity<?> adversarialReview(
      @RequestHeader("Authorization") String auth, @PathVariable String thesisId) {
    return ok(tx.execute(s -> governance.adversarialReview(identity.actor(auth), thesisId)));
  }

  @PostMapping("/theses/{thesisId}/defense-evaluate")
  public ResponseEntity<?> evaluateDefense(
      @RequestHeader("Authorization") String auth,
      @PathVariable String thesisId,
      @RequestBody Map<String, Object> body) {
    return ok(
        tx.execute(s -> governance.evaluateDefenseAnswer(identity.actor(auth), thesisId, body)));
  }

  @GetMapping("/exemplars")
  public ResponseEntity<?> listExemplars(
      @RequestHeader("Authorization") String auth,
      @RequestParam(value = "lab_id", required = false) String labId,
      @RequestParam(value = "q", required = false) String keyword,
      @RequestParam(value = "category", required = false) String category) {
    return ok(
        tx.execute(
            s -> {
              String actor = identity.actor(auth);
              var res = governance.listExemplars(actor, labId, keyword, category);
              var items = cn.yanji.core.Data.list(res.get("items"));
              if (!items.isEmpty() && keyword != null && !keyword.isBlank()) {
                var first = cn.yanji.core.Data.obj(items.get(0));
                governance.logResourceEventQuietly(
                    actor,
                    cn.yanji.core.Data.str(first, "lab_id"),
                    "exemplar",
                    cn.yanji.core.Data.str(first, "id"),
                    cn.yanji.core.Data.str(first, "title"),
                    "view");
              }
              return res;
            }));
  }

  @PostMapping("/exemplars")
  public ResponseEntity<?> createExemplar(
      @RequestHeader("Authorization") String auth, @RequestBody Map<String, Object> body) {
    return ok(tx.execute(s -> governance.createExemplar(identity.actor(auth), body)));
  }

  @GetMapping("/mentor/lab-radar")
  public ResponseEntity<?> labRadar(@RequestHeader("Authorization") String auth) {
    return ok(tx.execute(s -> governance.labRadar(identity.actor(auth))));
  }

  @GetMapping("/mentor/weekly-brief")
  public ResponseEntity<?> weeklyBrief(@RequestHeader("Authorization") String auth) {
    return ok(tx.execute(s -> governance.mentorWeeklyBrief(identity.actor(auth))));
  }

  /** 导师专属：标记学生实验室迟到（默认当前时间，可自选时间，当天幂等） */
  @PostMapping("/tardiness")
  public ResponseEntity<?> markTardiness(
      @RequestHeader("Authorization") String auth, @RequestBody Map<String, Object> body) {
    return ok(tx.execute(s -> governance.markTardiness(identity.actor(auth), body)));
  }

  /** 导师专属：按记录 ID 取消误标的迟到记录 */
  @DeleteMapping("/tardiness/{id}")
  public ResponseEntity<?> cancelTardiness(
      @RequestHeader("Authorization") String auth, @PathVariable String id) {
    return ok(tx.execute(s -> governance.cancelTardiness(identity.actor(auth), id)));
  }

  /** 导师专属：按学生 ID 取消当天（或指定日期）的迟到标记 */
  @DeleteMapping("/tardiness/student/{studentId}")
  public ResponseEntity<?> cancelTodayTardiness(
      @RequestHeader("Authorization") String auth,
      @PathVariable String studentId,
      @RequestParam(value = "date", required = false) String date) {
    return ok(tx.execute(s -> governance.cancelTodayTardiness(identity.actor(auth), studentId, date)));
  }

  /** 迟到记录查询与统计（支持按学生、学历、年级、起止日期筛选） */
  @GetMapping("/tardiness")
  public ResponseEntity<?> listTardiness(
      @RequestHeader("Authorization") String auth,
      @RequestParam(value = "student_id", required = false) String studentId,
      @RequestParam(value = "degree", required = false) String degree,
      @RequestParam(value = "enrollment_year", required = false) String enrollmentYear,
      @RequestParam(value = "start_date", required = false) String startDate,
      @RequestParam(value = "end_date", required = false) String endDate) {
    return ok(
        tx.execute(
            s ->
                governance.listTardiness(
                    identity.actor(auth),
                    studentId,
                    degree,
                    enrollmentYear,
                    startDate,
                    endDate)));
  }

  /** 学生上传 Word (.docx) 周报（JSON base64 方式，Web 与移动端统一通用） */
  @PostMapping("/word-reports")
  public ResponseEntity<?> uploadWordReportJson(
      @RequestHeader("Authorization") String auth, @RequestBody Map<String, Object> body) {
    String fileName = String.valueOf(body.getOrDefault("file_name", "weekly-report.docx"));
    String weekLabel = body.get("week_label") == null ? null : String.valueOf(body.get("week_label"));
    String b64 = String.valueOf(body.getOrDefault("content_base64", ""));
    byte[] bytes = b64.isBlank() ? new byte[0] : Base64.getDecoder().decode(b64);
    return ok(
        tx.execute(
            s -> governance.uploadWordReport(identity.actor(auth), fileName, bytes, weekLabel)));
  }

  /** 学生上传 Word (.docx) 周报（multipart 表单方式） */
  @PostMapping(value = "/word-reports/upload", consumes = MediaType.MULTIPART_FORM_DATA_VALUE)
  public ResponseEntity<?> uploadWordReportMultipart(
      @RequestHeader("Authorization") String auth,
      @RequestPart("file") MultipartFile file,
      @RequestParam(value = "week_label", required = false) String weekLabel)
      throws Exception {
    return ok(
        tx.execute(
            s -> {
              try {
                return governance.uploadWordReport(
                    identity.actor(auth),
                    file.getOriginalFilename(),
                    file.getBytes(),
                    weekLabel);
              } catch (Exception e) {
                throw new RuntimeException(e);
              }
            }));
  }

  /** 导师全组 Word 周报汇总筛选 / 学生本人周报列表 */
  @GetMapping("/word-reports")
  public ResponseEntity<?> listWordReports(
      @RequestHeader("Authorization") String auth,
      @RequestParam(value = "student_id", required = false) String studentId,
      @RequestParam(value = "status", required = false) String status,
      @RequestParam(value = "week_label", required = false) String weekLabel) {
    return ok(
        tx.execute(
            s -> governance.listWordReports(identity.actor(auth), studentId, status, weekLabel)));
  }

  /** 导师/本人下载或打开原始 Word (.docx) 文件 */
  @GetMapping("/word-reports/{reportId}/download")
  public ResponseEntity<byte[]> downloadWordReport(
      @RequestHeader(value = "Authorization", required = false) String auth,
      @RequestParam(value = "token", required = false) String tokenParam,
      @PathVariable String reportId) {
    String header = (auth != null && !auth.isBlank()) ? auth : ("Bearer " + (tokenParam == null ? "" : tokenParam));
    var fileData = tx.execute(s -> governance.loadWordReportFile(identity.actor(header), reportId));
    String fname = String.valueOf(fileData.get("file_name"));
    byte[] bytes = (byte[]) fileData.get("bytes");
    String encoded = URLEncoder.encode(fname, StandardCharsets.UTF_8).replace("+", "%20");
    return ResponseEntity.ok()
        .header(
            HttpHeaders.CONTENT_DISPOSITION,
            "attachment; filename=\"" + encoded + "\"; filename*=UTF-8''" + encoded)
        .contentType(
            MediaType.parseMediaType(
                "application/vnd.openxmlformats-officedocument.wordprocessingml.document"))
        .body(bytes);
  }

  /** 导师在周报汇总页直接回复意见 */
  @PostMapping("/word-reports/{reportId}/reply")
  public ResponseEntity<?> replyWordReport(
      @RequestHeader("Authorization") String auth,
      @PathVariable String reportId,
      @RequestBody Map<String, Object> body) {
    return ok(tx.execute(s -> governance.replyWordReport(identity.actor(auth), reportId, body)));
  }

  /** 查询单条 Word 周报详情 */
  @GetMapping("/word-reports/{reportId}")
  public ResponseEntity<?> getWordReport(
      @RequestHeader("Authorization") String auth, @PathVariable String reportId) {
    return ok(tx.execute(s -> governance.getWordReport(identity.actor(auth), reportId)));
  }

  /** 学生标记已查看导师对 Word 周报的回复 */
  @PostMapping("/word-reports/{reportId}/read")
  public ResponseEntity<?> markWordReportReplyRead(
      @RequestHeader("Authorization") String auth, @PathVariable String reportId) {
    return ok(tx.execute(s -> governance.markWordReportReplyRead(identity.actor(auth), reportId)));
  }

  /** 删除单条 Word 周报（学生本人或导师） */
  @DeleteMapping("/word-reports/{reportId}")
  public ResponseEntity<?> deleteWordReport(
      @RequestHeader("Authorization") String auth, @PathVariable String reportId) {
    return ok(tx.execute(s -> governance.deleteWordReport(identity.actor(auth), reportId)));
  }

  /** 获取当前登录用户的学籍（本科生/研究生、年级）与实验室/导师信息 */
  @GetMapping("/me/profile")
  public ResponseEntity<?> getMyProfile(@RequestHeader("Authorization") String auth) {
    return ok(tx.execute(s -> governance.getMyProfile(identity.actor(auth))));
  }

  /** 学生自助更新学籍（本科生/研究生、年级） */
  @PutMapping("/me/profile")
  public ResponseEntity<?> updateMyProfile(
      @RequestHeader("Authorization") String auth, @RequestBody Map<String, Object> body) {
    return ok(tx.execute(s -> governance.updateMyProfile(identity.actor(auth), body)));
  }

  /** 查询科研进度阶段卡片流 */
  @GetMapping("/progress-cards")
  public ResponseEntity<?> listProgressCards(
      @RequestHeader("Authorization") String auth,
      @RequestParam(value = "student_id", required = false) String studentId) {
    return ok(tx.execute(s -> governance.listProgressCards(identity.actor(auth), studentId)));
  }

  /** 学生新建科研进度阶段卡片 */
  @PostMapping("/progress-cards")
  public ResponseEntity<?> createProgressCard(
      @RequestHeader("Authorization") String auth, @RequestBody Map<String, Object> body) {
    return ok(tx.execute(s -> governance.createProgressCard(identity.actor(auth), body)));
  }

  /** 学生更新科研进度阶段卡片（标题、计划内容、状态自动推进） */
  @PatchMapping("/progress-cards/{cardId}")
  public ResponseEntity<?> updateProgressCard(
      @RequestHeader("Authorization") String auth,
      @PathVariable String cardId,
      @RequestBody Map<String, Object> body) {
    return ok(tx.execute(s -> governance.updateProgressCard(identity.actor(auth), cardId, body)));
  }

  /** 学生删除科研进度阶段卡片 */
  @DeleteMapping("/progress-cards/{cardId}")
  public ResponseEntity<?> deleteProgressCard(
      @RequestHeader("Authorization") String auth, @PathVariable String cardId) {
    return ok(tx.execute(s -> governance.deleteProgressCard(identity.actor(auth), cardId)));
  }

  /** 导师为学生科研进度阶段卡片填写建议 */
  @PostMapping("/progress-cards/{cardId}/suggest")
  public ResponseEntity<?> suggestProgressCard(
      @RequestHeader("Authorization") String auth,
      @PathVariable String cardId,
      @RequestBody Map<String, Object> body) {
    return ok(tx.execute(s -> governance.suggestProgressCard(identity.actor(auth), cardId, body)));
  }

  /** 学生采纳导师建议并解锁其他卡片编辑 */
  @PostMapping("/progress-cards/{cardId}/adopt")
  public ResponseEntity<?> adoptProgressCard(
      @RequestHeader("Authorization") String auth, @PathVariable String cardId) {
    return ok(tx.execute(s -> governance.adoptProgressCard(identity.actor(auth), cardId)));
  }

  /** 记录学生查看/下载实验室资料与经验事件 */
  @PostMapping("/resource-events")
  public ResponseEntity<?> logResourceEvent(
      @RequestHeader("Authorization") String auth, @RequestBody Map<String, Object> body) {
    return ok(
        tx.execute(
            s ->
                governance.logResourceEvent(
                    identity.actor(auth),
                    cn.yanji.core.Data.str(body, "lab_id"),
                    cn.yanji.core.Data.str(body, "resource_type"),
                    cn.yanji.core.Data.str(body, "resource_id"),
                    cn.yanji.core.Data.str(body, "resource_title"),
                    cn.yanji.core.Data.str(body, "action"))));
  }
}
