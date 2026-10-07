package cn.yanji;

import static cn.yanji.core.Data.*;
import static org.assertj.core.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;

import cn.yanji.core.*;
import cn.yanji.mapper.Repository;
import cn.yanji.worker.BackgroundWorkers;
import java.io.*;
import java.time.*;
import java.util.*;
import java.util.zip.*;
import org.junit.jupiter.api.*;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.mock.web.MockMultipartFile;
import org.springframework.test.web.servlet.*;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

@SpringBootTest(
    properties = {
      "spring.datasource.url=jdbc:h2:mem:integration;MODE=MySQL;DATABASE_TO_LOWER=TRUE;NON_KEYWORDS=KEY;DB_CLOSE_DELAY=-1",
      "yanji.workers-enabled=false",
      "yanji.storage-root=./target/test-files",
      "yanji.internal-service-key=test-service-key-with-at-least-32-characters"
    })
@AutoConfigureMockMvc
class BackendIntegrationTest {
  @Autowired MockMvc mvc;
  @Autowired Repository db;
  @Autowired Contract contract;
  @Autowired BackgroundWorkers workers;
  @Autowired PlatformTransactionManager tm;
  String student, mentor, other, studentToken, mentorToken, otherToken, lab;
  static final String KEY = "test-service-key-with-at-least-32-characters";

  Map<String, Object> call(String method, String path, String token, Object body, int expected)
      throws Exception {
    return call(method, path, token, body, expected, null);
  }

  Map<String, Object> call(
      String method, String path, String token, Object body, int expected, String idem)
      throws Exception {
    MockHttpServletRequestBuilder r =
        request(org.springframework.http.HttpMethod.valueOf(method), path)
            .contentType("application/json");
    if (token != null) r.header("Authorization", "Bearer " + token);
    if (body != null) r.content(json(body));
    if (idem != null) r.header("Idempotency-Key", idem);
    var result = mvc.perform(r).andReturn();
    assertThat(result.getResponse().getStatus())
        .as(result.getResponse().getContentAsString())
        .isEqualTo(expected);
    assertThat(result.getResponse().getHeader("X-Request-Id")).isNotBlank();
    var envelope = obj(parse(result.getResponse().getContentAsString()));
    assertThat(envelope.keySet()).containsExactlyInAnyOrder("code", "data", "message");
    assertThat(num(envelope, "code")).isEqualTo(expected >= 400 ? expected * 100 : 0);
    return obj(envelope.get("data"));
  }

  Map<String, Object> internal(String path, Object body, int expected, int attempt, String lease)
      throws Exception {
    var r =
        (body == null ? get("/internal/v1" + path) : post("/internal/v1" + path))
            .contentType("application/json")
            .header("X-Service-Key", KEY);
    if (body != null) r.content(json(body));
    if (attempt > 0) r.header("X-Run-Attempt", attempt);
    if (lease != null) r.header("X-Run-Lease", lease);
    var result = mvc.perform(r).andReturn();
    assertThat(result.getResponse().getStatus())
        .as(result.getResponse().getContentAsString())
        .isEqualTo(expected);
    return obj(obj(parse(result.getResponse().getContentAsString())).get("data"));
  }

  String[] account(String role) throws Exception {
    String username = "u" + uid().replace("-", "").substring(0, 15);
    var reg =
        call(
            "POST",
            "/api/v1/auth/register",
            null,
            map(
                "username",
                username,
                "password",
                "Secret123",
                "display_name",
                role + "测试",
                "role",
                role),
            201);
    var login =
        call(
            "POST",
            "/api/v1/auth/login",
            null,
            map(
                "username",
                username,
                "password",
                "Secret123",
                "installation_id",
                uid(),
                "device_label",
                "JUnit"),
            200);
    return new String[] {str(reg, "user_id"), str(login, "access_token")};
  }

  @BeforeEach
  void setup() throws Exception {
    var s = account("student");
    student = s[0];
    studentToken = s[1];
    var m = account("mentor");
    mentor = m[0];
    mentorToken = m[1];
    var o = account("student");
    other = o[0];
    otherToken = o[1];
    lab =
        str(
            obj(list(call("GET", "/api/v1/me", mentorToken, null, 200).get("memberships")).get(0)),
            "lab_id");
    var application =
        obj(
            call(
                    "POST",
                    "/api/v1/mentor-applications",
                    studentToken,
                    map("mentor_id", mentor, "lab_id", lab),
                    201)
                .get("application"));
    call(
        "POST",
        "/api/v1/mentor-applications/" + str(application, "id") + "/decision",
        mentorToken,
        map("decision", "approve"),
        200);
  }

  @Test
  void identityAndPasswordRevocation() throws Exception {
    var me = call("GET", "/api/v1/me", studentToken, null, 200);
    assertThat(me.get("collaboration_enabled")).isEqualTo(true);
    assertThat(me.get("onboarding_status")).isEqualTo("joined");
    call("GET", "/api/v1/me", null, null, 401);
    call(
        "POST",
        "/api/v1/auth/password",
        studentToken,
        map("current_password", "wrong", "new_password", "Secret456"),
        401);
    call(
        "POST",
        "/api/v1/auth/password",
        studentToken,
        map("current_password", "Secret123", "new_password", "Secret456"),
        200);
    call("GET", "/api/v1/me", studentToken, null, 401);
  }

  @Test
  void strictValidationAndUnknownRoutes() throws Exception {
    call(
        "POST",
        "/api/v1/auth/register",
        null,
        map("username", "abc", "password", "123", "display_name", "x", "role", "admin"),
        422);
    call(
        "POST",
        "/api/v1/tasks",
        studentToken,
        map("student_id", student, "title", "task", "actor_id", mentor),
        422);
    call("GET", "/api/v1/tasks?limit=101", studentToken, null, 422);
    call("GET", "/api/v1/tasks?cursor=invalid", studentToken, null, 422);
    call("GET", "/api/v1/unknown", studentToken, null, 404);
  }

  @Test
  void stageAndTaskLifecycleAndVersion() throws Exception {
    var stage =
        call(
            "POST",
            "/api/v1/stages",
            mentorToken,
            map("student_id", student, "title", "阶段", "goal", "目标", "due_at", "2026-11-01"),
            201);
    String sid = str(stage, "id");
    assertThat(stage.get("due_at")).isEqualTo("2026-11-01T15:59:59Z");
    call(
        "POST",
        "/api/v1/stages",
        studentToken,
        map("student_id", student, "title", "阶段", "goal", "目标"),
        403);
    var task =
        call(
            "POST",
            "/api/v1/tasks",
            mentorToken,
            map("student_id", student, "stage_id", sid, "title", "培养任务"),
            201);
    String tid = str(task, "id");
    call(
        "PATCH",
        "/api/v1/tasks/" + tid,
        studentToken,
        map("expected_version", 1, "due_at", "2026-11-02"),
        403);
    call(
        "POST",
        "/api/v1/tasks/" + tid + "/transition",
        studentToken,
        map("expected_version", 1, "to_status", "in_progress"),
        200,
        "start");
    call(
        "PATCH",
        "/api/v1/tasks/" + tid,
        studentToken,
        map("expected_version", 1, "title", "过期"),
        409);
    call(
        "POST",
        "/api/v1/tasks/" + tid + "/transition",
        studentToken,
        map("expected_version", 2, "to_status", "submitted"),
        200,
        "submit");
    call(
        "POST",
        "/api/v1/tasks/" + tid + "/transition",
        studentToken,
        map("expected_version", 3, "to_status", "completed"),
        403,
        "student-complete");
    call(
        "POST",
        "/api/v1/tasks/" + tid + "/transition",
        mentorToken,
        map("expected_version", 3, "to_status", "completed"),
        200,
        "accept");
    call(
        "POST",
        "/api/v1/stages/" + sid + "/submit",
        studentToken,
        map("expected_version", 1),
        200,
        "stage-submit");
    call(
        "POST",
        "/api/v1/stages/" + sid + "/review",
        mentorToken,
        map("expected_version", 2, "decision", "accept"),
        200);
    call("GET", "/api/v1/tasks/" + tid, otherToken, null, 404);
  }

  @Test
  void dependencyCyclesAndIdempotentTransition() throws Exception {
    var a =
        call("POST", "/api/v1/tasks", studentToken, map("student_id", student, "title", "A"), 201);
    String aid = str(a, "id");
    var b =
        call(
            "POST",
            "/api/v1/tasks",
            studentToken,
            map("student_id", student, "title", "B", "dependency_ids", List.of(aid)),
            201);
    String bid = str(b, "id");
    call(
        "PATCH",
        "/api/v1/tasks/" + aid,
        studentToken,
        map("expected_version", 1, "dependency_ids", List.of(bid)),
        409);
    call(
        "POST",
        "/api/v1/tasks/" + bid + "/transition",
        studentToken,
        map("expected_version", 1, "to_status", "completed"),
        400,
        "blocked");
    var first =
        call(
            "POST",
            "/api/v1/tasks/" + aid + "/transition",
            studentToken,
            map("expected_version", 1, "to_status", "completed"),
            200,
            "complete");
    var replay =
        call(
            "POST",
            "/api/v1/tasks/" + aid + "/transition",
            studentToken,
            map("expected_version", 1, "to_status", "completed"),
            200,
            "complete");
    assertThat(replay).isEqualTo(first);
    call(
        "POST",
        "/api/v1/tasks/" + aid + "/transition",
        studentToken,
        map("expected_version", 1, "to_status", "blocked"),
        409,
        "complete");
  }

  @Test
  void experimentsRespectVisibilityAndHistory() throws Exception {
    var e =
        call(
            "POST",
            "/api/v1/experiments",
            studentToken,
            map("purpose", "验证", "visibility", "mentors", "results", "结果一"),
            201);
    String id = str(e, "id");
    call("GET", "/api/v1/experiments/" + id, mentorToken, null, 404);
    var confirm =
        call(
            "POST",
            "/api/v1/experiments/" + id + "/confirm",
            studentToken,
            map("expected_version", 1),
            200);
    assertThat(confirm.get("source_id")).isNotNull();
    call("GET", "/api/v1/experiments/" + id, mentorToken, null, 200);
    call("GET", "/api/v1/experiments/" + id, otherToken, null, 404);
    call(
        "PATCH",
        "/api/v1/experiments/" + id,
        studentToken,
        map("expected_version", 2, "purpose", "验证二", "results", "结果二"),
        200);
    call("GET", "/api/v1/experiments/" + id, mentorToken, null, 404);
    var old = call("GET", "/api/v1/experiments/" + id + "?revision=1", studentToken, null, 200);
    assertThat(old.get("results")).isEqualTo("结果一");
    assertThat(old.get("confirmed_at")).isNotNull();
    var privateRecord =
        call("POST", "/api/v1/experiments", studentToken, map("purpose", "私密"), 201);
    call(
        "POST",
        "/api/v1/experiments/" + str(privateRecord, "id") + "/confirm",
        studentToken,
        map("expected_version", 1),
        200);
    call("GET", "/api/v1/experiments/" + str(privateRecord, "id"), mentorToken, null, 404);
  }

  @Test
  void weeklyReportSubmissionReviewAndHistory() throws Exception {
    call("POST", "/api/v1/weekly-reports", studentToken, map("week_start", "2026-10-07"), 400);
    var report =
        call("POST", "/api/v1/weekly-reports", studentToken, map("week_start", "2026-10-05"), 201);
    String id = str(report, "id");
    call("GET", "/api/v1/weekly-reports/" + id, mentorToken, null, 404);
    call(
        "POST",
        "/api/v1/weekly-reports/" + id + "/submit",
        studentToken,
        map("expected_version", 1),
        200,
        "report-submit");
    call(
        "POST",
        "/api/v1/weekly-reports/" + id + "/reviews",
        mentorToken,
        map(
            "expected_version",
            2,
            "report_revision",
            1,
            "decision",
            "changes_requested",
            "body",
            "请补充"),
        200);
    call(
        "PATCH",
        "/api/v1/weekly-reports/" + id,
        studentToken,
        map(
            "expected_version",
            3,
            "done_items",
            List.of(),
            "issues",
            List.of(),
            "next_plan",
            List.of(),
            "help_needed",
            List.of()),
        200);
    var old = call("GET", "/api/v1/weekly-reports/" + id + "?revision=1", studentToken, null, 200);
    assertThat(old.get("submitted_at")).isNotNull();
  }

  @Test
  void stablePagination() throws Exception {
    for (int i = 0; i < 3; i++)
      call(
          "POST",
          "/api/v1/tasks",
          studentToken,
          map("student_id", student, "title", "task" + i),
          201);
    var page = call("GET", "/api/v1/tasks?limit=2", studentToken, null, 200);
    assertThat(list(page.get("tasks"))).hasSize(2);
    assertThat(page.get("next_cursor")).isNotNull();
    var next =
        call(
            "GET",
            "/api/v1/tasks?limit=2&cursor=" + str(page, "next_cursor"),
            studentToken,
            null,
            200);
    assertThat(list(next.get("tasks"))).hasSize(1);
    assertThat(next.get("next_cursor")).isNull();
  }

  @Test
  void leaseAndTerminalReplay() throws Exception {
    var created =
        call(
            "POST",
            "/api/v1/agent-runs",
            studentToken,
            map(
                "kind",
                "research_qa",
                "subject",
                map("student_id", student),
                "input",
                map("question", "科研问题", "private_key", "should-not-leak")),
            202,
            "run");
    String id = str(created, "run_id");
    var publicRun = call("GET", "/api/v1/agent-runs/" + id, studentToken, null, 200);
    assertThat(obj(publicRun.get("input"))).doesNotContainKey("private_key");
    assertThat(publicRun).doesNotContainKeys("lease_token_hash", "snapshot_id");
    var claim = internal("/runs/" + id + "/claim", map("worker_id", "test"), 200, 0, null);
    int attempt = num(claim, "attempt");
    String lease = str(claim, "lease_token");
    internal("/runs/" + id + "/claim", map("worker_id", "other"), 409, 0, null);
    internal("/runs/" + id + "/context", null, 409, attempt, "wrong");
    var context = internal("/runs/" + id + "/context", null, 200, attempt, lease);
    assertThat(context.get("schema_version")).isEqualTo(2);
    assertThat(context.get("student_id")).isEqualTo(student);
    var finalBody =
        map(
            "attempt",
            attempt,
            "result",
            map("outcome", "insufficient_evidence", "summary", "需要资料"));
    var first = internal("/runs/" + id + "/finalize", finalBody, 200, 0, lease);
    var replay = internal("/runs/" + id + "/finalize", finalBody, 200, 0, lease);
    assertThat(replay).isEqualTo(first);
    internal(
        "/runs/" + id + "/finalize",
        map("attempt", attempt, "result", map("outcome", "needs_input", "summary", "changed")),
        409,
        0,
        lease);
    assertThat(call("GET", "/api/v1/agent-runs/" + id, studentToken, null, 200).get("status"))
        .isEqualTo("succeeded");
  }

  @Test
  void proposalApprovalChecksBaseVersionsAndCreatesDraft() throws Exception {
    String week = "2026-10-05";
    String id =
        str(
            call(
                "POST",
                "/api/v1/agent-runs",
                studentToken,
                map(
                    "kind",
                    "weekly_report",
                    "subject",
                    map("student_id", student),
                    "input",
                    map("week_start", week)),
                202,
                "weekly"),
            "run_id");
    var claim = internal("/runs/" + id + "/claim", map("worker_id", "test"), 200, 0, null);
    int attempt = num(claim, "attempt");
    String lease = str(claim, "lease_token");
    internal("/runs/" + id + "/context", null, 200, attempt, lease);
    var draft =
        map(
            "action_type",
            "weekly_report.draft",
            "target_student_id",
            student,
            "payload",
            map(
                "week_start",
                week,
                "done_items",
                List.of(),
                "issues",
                List.of(),
                "next_plan",
                List.of(),
                "help_needed",
                List.of()),
            "reason",
            "草稿",
            "base_versions",
            List.of(map("type", "weekly_report", "id", null, "version", 0)),
            "expires_at",
            Instant.now().plusSeconds(3600).toString());
    var result =
        internal(
            "/runs/" + id + "/finalize",
            map(
                "attempt",
                attempt,
                "result",
                map("outcome", "ok", "summary", "草稿"),
                "proposal_drafts",
                List.of(draft)),
            200,
            0,
            lease);
    String pid = list(result.get("proposal_ids")).get(0).toString();
    call(
        "POST",
        "/api/v1/proposals/" + pid + "/approve",
        mentorToken,
        map("expected_version", 1),
        403,
        "mentor-approval");
    var receipt =
        call(
            "POST",
            "/api/v1/proposals/" + pid + "/approve",
            studentToken,
            map("expected_version", 1),
            200,
            "approve");
    assertThat(obj(receipt.get("execution_receipt")).get("status")).isEqualTo("draft");
    assertThat(
            call(
                "POST",
                "/api/v1/proposals/" + pid + "/approve",
                studentToken,
                map("expected_version", 1),
                200,
                "approve"))
        .isEqualTo(receipt);
  }

  @Test
  void revokeScopeBlocksCachedRunReplayAndCallbacks() throws Exception {
    var request =
        map(
            "kind",
            "research_qa",
            "subject",
            map("student_id", student),
            "input",
            map("question", "test"));
    String id =
        str(call("POST", "/api/v1/agent-runs", mentorToken, request, 202, "revoke"), "run_id");
    var claim = internal("/runs/" + id + "/claim", map("worker_id", "test"), 200, 0, null);
    new TransactionTemplate(tm)
        .execute(
            s -> {
              db.execute("UPDATE mentorships SET active=FALSE WHERE student_id=?", student);
              return null;
            });
    call("POST", "/api/v1/agent-runs", mentorToken, request, 403, "revoke");
    internal(
        "/runs/" + id + "/context", null, 403, num(claim, "attempt"), str(claim, "lease_token"));
  }

  @Test
  void fileUploadDocxParsingAndDownload() throws Exception {
    byte[] docx = docx("科研实验结果 evidence");
    String clientUploadId = uid();
    var upload =
        new MockMultipartFile(
            "file",
            "paper.docx",
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            docx);
    var result =
        mvc.perform(
                multipart("/api/v1/files")
                    .file(upload)
                    .param("purpose", "paper")
                    .param("lab_id", lab)
                    .param("client_upload_id", clientUploadId)
                    .header("Authorization", "Bearer " + studentToken)
                    .header("Idempotency-Key", "upload"))
            .andReturn();
    assertThat(result.getResponse().getStatus())
        .as(result.getResponse().getContentAsString())
        .isEqualTo(201);
    String fid =
        str(obj(obj(parse(result.getResponse().getContentAsString())).get("data")), "file_id");
    var duplicate =
        mvc.perform(
                multipart("/api/v1/files")
                    .file(upload)
                    .param("purpose", "paper")
                    .param("lab_id", lab)
                    .param("client_upload_id", clientUploadId)
                    .header("Authorization", "Bearer " + studentToken)
                    .header("Idempotency-Key", "upload-second-key"))
            .andReturn();
    assertThat(duplicate.getResponse().getStatus()).isEqualTo(201);
    assertThat(
            str(
                obj(obj(parse(duplicate.getResponse().getContentAsString())).get("data")),
                "file_id"))
        .isEqualTo(fid);
    var paper =
        call(
            "POST",
            "/api/v1/papers",
            studentToken,
            map("file_id", fid, "title", "测试论文", "visibility", "lab"),
            202);
    String pid = str(paper, "paper_id");
    // Exercise the real consumer explicitly with scheduler disabled.
    workers.processFileOnce();
    var ready = call("GET", "/api/v1/papers/" + pid, studentToken, null, 200);
    assertThat(ready.get("ingest_status")).isEqualTo("ready");
    var source = call("GET", "/api/v1/sources/" + str(ready, "source_id"), studentToken, null, 200);
    assertThat(str(source, "excerpt")).contains("evidence");
    var download =
        mvc.perform(
                get("/api/v1/files/" + fid + "/download")
                    .header("Authorization", "Bearer " + studentToken))
            .andReturn();
    assertThat(download.getResponse().getStatus()).isEqualTo(200);
    assertThat(download.getResponse().getContentAsByteArray()).isEqualTo(docx);
    var note =
        call(
            "POST",
            "/api/v1/notes",
            studentToken,
            map("paper_id", pid, "claims", List.of("结论")),
            201);
    call(
        "POST",
        "/api/v1/notes/" + str(note, "id") + "/confirm",
        studentToken,
        map("expected_version", 1),
        200);
    call("GET", "/api/v1/notes/" + str(note, "id"), mentorToken, null, 200);
  }

  @Test
  void recoveryRestoresLostOutboxWithoutDuplicatingIt() throws Exception {
    String id =
        str(
            call(
                "POST",
                "/api/v1/agent-runs",
                studentToken,
                map(
                    "kind",
                    "research_qa",
                    "subject",
                    map("student_id", student),
                    "input",
                    map("question", "test")),
                202,
                "recovery"),
            "run_id");
    new TransactionTemplate(tm)
        .execute(
            s -> {
              for (var e :
                  db.query(
                      "outbox_events",
                      "WHERE event_type='agent_run.requested' AND published_at IS NULL")) {
                if (eq(obj(e.get("payload")).get("run_id"), id)) {
                  e.put("published_at", now());
                  db.update("outbox_events", e);
                }
              }
              return null;
            });
    workers.recoverOnce();
    workers.recoverOnce();
    assertThat(
            db
                .query(
                    "outbox_events",
                    "WHERE event_type='agent_run.requested' AND published_at IS NULL")
                .stream()
                .filter(e -> eq(obj(e.get("payload")).get("run_id"), id))
                .count())
        .isEqualTo(1);
  }

  @Test
  void maliciousDocxExternalEntitiesAreRejected() throws Exception {
    var out = new ByteArrayOutputStream();
    try (var zip = new ZipOutputStream(out)) {
      zip.putNextEntry(new ZipEntry("word/document.xml"));
      zip.write(
          "<!DOCTYPE foo [<!ENTITY xxe SYSTEM 'file:///nonexistent'>]><foo>&xxe;</foo>".getBytes());
      zip.closeEntry();
    }
    assertThatThrownBy(
            () ->
                workers.extract(
                    out.toByteArray(),
                    "application/vnd.openxmlformats-officedocument.wordprocessingml.document"))
        .isInstanceOf(org.xml.sax.SAXParseException.class);
  }

  static byte[] docx(String text) throws Exception {
    var out = new ByteArrayOutputStream();
    try (ZipOutputStream zip = new ZipOutputStream(out)) {
      zip.putNextEntry(new ZipEntry("[Content_Types].xml"));
      zip.write("<Types/>".getBytes());
      zip.closeEntry();
      zip.putNextEntry(new ZipEntry("word/document.xml"));
      zip.write(
          ("<w:document xmlns:w='http://schemas.openxmlformats.org/wordprocessingml/2006/main'><w:body><w:p><w:r><w:t>"
                  + text
                  + "</w:t></w:r></w:p></w:body></w:document>")
              .getBytes(java.nio.charset.StandardCharsets.UTF_8));
      zip.closeEntry();
    }
    return out.toByteArray();
  }
}
