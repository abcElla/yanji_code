package cn.yanji.controller;

import static cn.yanji.core.Data.*;

import cn.yanji.service.GovernanceService;
import cn.yanji.service.IdentityService;
import java.util.Map;
import org.springframework.http.ResponseEntity;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.web.bind.annotation.*;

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
}
