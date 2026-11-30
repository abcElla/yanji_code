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
            s -> governance.listExemplars(identity.actor(auth), labId, keyword, category)));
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

  /** 导师专属：标记学生实验室迟到（默认当前时间，可自选时间） */
  @PostMapping("/tardiness")
  public ResponseEntity<?> markTardiness(
      @RequestHeader("Authorization") String auth, @RequestBody Map<String, Object> body) {
    return ok(tx.execute(s -> governance.markTardiness(identity.actor(auth), body)));
  }

  /** 迟到记录查询与统计（导师看全组并可按学生筛选；学生只看本人记录） */
  @GetMapping("/tardiness")
  public ResponseEntity<?> listTardiness(
      @RequestHeader("Authorization") String auth,
      @RequestParam(value = "student_id", required = false) String studentId) {
    return ok(tx.execute(s -> governance.listTardiness(identity.actor(auth), studentId)));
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
}
