package cn.yanji;

import static cn.yanji.core.Data.*;
import static org.junit.jupiter.api.Assertions.*;

import cn.yanji.core.AppError;
import cn.yanji.mapper.Repository;
import cn.yanji.service.GovernanceService;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.ActiveProfiles;

@SpringBootTest(
    properties = {
      "spring.datasource.url=jdbc:h2:mem:govtest;MODE=MySQL;DATABASE_TO_LOWER=TRUE;DB_CLOSE_DELAY=-1",
      "spring.sql.init.mode=always",
      "spring.sql.init.schema-locations=classpath:schema-h2.sql",
      "spring.task.scheduling.enabled=false"
    })
class GovernanceServiceTest {
  @Autowired Repository db;
  @Autowired GovernanceService governance;

  @Test
  void charterExemplarPreflightAdversarialAndRadarEndToEnd() {
    String labId = uid();
    String mentorId = uid();
    String studentId = uid();
    String thesisId = uid();

    db.insert("labs", map("id", labId, "name", "智能系统课题组"));
    db.insert("users", map("id", mentorId, "username", "m_" + mentorId.substring(0, 6), "password_hash", "x", "display_name", "王老师", "account_role", "mentor"));
    db.insert("users", map("id", studentId, "username", "s_" + studentId.substring(0, 6), "password_hash", "x", "display_name", "李雨桐", "account_role", "student"));
    db.insert("memberships", map("lab_id", labId, "user_id", mentorId, "role", "mentor"));
    db.insert("memberships", map("lab_id", labId, "user_id", studentId, "role", "student"));
    db.insert("mentorships", map("lab_id", labId, "mentor_id", mentorId, "student_id", studentId));
    db.insert("theses", map("id", thesisId, "lab_id", labId, "student_id", studentId, "title", "食堂排队等待时间研究", "version", 1));

    // 1. 导师可实时编辑锁定最新方向红线；学生试图编辑应被 403 拦截
    assertThrows(AppError.class, () -> governance.upsertCharter(studentId, thesisId, map("focus_direction", "改方向")));
    var ch = governance.upsertCharter(mentorId, thesisId, map(
        "title", "王老师最新方向要求",
        "focus_direction", "先定稿匿名观察表，再开展实地采样",
        "red_lines", "严禁将预设模拟均值外推为全校真实排队拥堵结论"));
    assertEquals(1, ch.get("version"));
    assertEquals(true, ch.get("custom_locked"));

    // 2. 导师与同实验室学生均可脱敏分享至实验室共享知识库，支持关键词与分类检索
    var ex = governance.createExemplar(mentorId, map(
        "lab_id", labId,
        "category", "weekly_report",
        "title", "优秀周报范例：先写数据边界再谈下一步",
        "takeaway", "每次汇报先说明样本来源和限制，再列下周可验收动作。",
        "excerpt", "学号2024123456 本周完成12条预设样本验证，明确非实地数据。"));
    assertFalse(ex.get("excerpt").toString().contains("2024123456"));
    var exStudent = governance.createExemplar(studentId, map(
        "lab_id", labId,
        "category", "career_experience",
        "title", "大厂算法岗秋招面经与项目深挖复盘",
        "takeaway", "面试官最看重实验消融与失败案例分析，提前准备量化对比表。",
        "excerpt", "分享三面高频追问与简历写法建议。"));
    assertTrue(exStudent.get("anonymous_source").toString().contains("同组分享"));
    var exList = governance.listExemplars(studentId, labId);
    assertEquals(2, list(exList.get("items")).size());
    var searched = governance.listExemplars(studentId, labId, "秋招", "career_experience");
    assertEquals(1, list(searched.get("items")).size());
    governance.createExemplar(mentorId, map(
        "lab_id", labId, "category", "paper_share",
        "title", "动态规划算法与二叉树题解", "takeaway", "背包递推及树遍历技巧", "excerpt", "数组堆栈链表"));
    governance.createExemplar(mentorId, map(
        "lab_id", labId, "category", "thesis_revision",
        "title", "食堂排队等待时间修改范例", "takeaway", "匿名观察表字段对应排队等待时间样本", "excerpt", "记录食堂抽样的时间段"));

    // 3. 交稿前预审：越界表述触发 block 拦回；规范表述通过
    var blocked = governance.preflightAudit(studentId, thesisId, map("draft_summary", "本实验已直接推广全校，证明真实效果显著优于真实食堂拥堵水平"));
    assertEquals("revise_first", blocked.get("verdict"));
    assertTrue(((Number) blocked.get("score")).intValue() < 75);

    var clean = governance.preflightAudit(studentId, thesisId, map("draft_summary", "已按导师要求补充匿名观察表字段，并明确当前12条预设数据仅用于验证计算流程。"));
    assertTrue(((Number) clean.get("score")).intValue() >= 80);
    assertTrue(list(clean.get("recommended_exemplars")).stream().noneMatch(e -> "career_experience".equals(obj(e).get("category"))));
    var missing = governance.preflightAudit(studentId, thesisId, map());
    assertFalse(missing.containsKey("score"));
    assertEquals("修改说明与已有记录", missing.get("checked_material"));
    assertTrue(list(clean.get("recommended_exemplars")).stream().anyMatch(e -> obj(e).get("title").toString().contains("食堂排队")));
    assertTrue(list(clean.get("recommended_exemplars")).stream().noneMatch(e -> obj(e).get("title").toString().contains("二叉树")));

    // 4. 模拟盲审/答辩拷问 + 模拟作答点评
    var review = governance.adversarialReview(studentId, thesisId);
    assertEquals(3, list(review.get("challenges")).size());
    assertFalse(review.toString().contains("秋招"));
    assertFalse(review.toString().contains("二叉树"));
    var eval = governance.evaluateDefenseAnswer(studentId, thesisId, map(
        "answer", "当前12条数据属于模拟预设输入，我们已在方法局限中明确边界，下一步将请导师确认匿名观察表后开展实地采集。"));
    assertTrue(((Number) eval.get("score")).intValue() >= 85);

    // 5. 导师全组风险雷达与本周全组简报
    var radar = governance.labRadar(mentorId);
    assertEquals(1, list(radar.get("students")).size());
    assertEquals(1, list(radar.get("meeting_agenda")).size());
    var brief = governance.mentorWeeklyBrief(mentorId);
    assertEquals(1, list(brief.get("students")).size());
    assertTrue(brief.get("markdown_brief").toString().contains("李雨桐"));

    // 6. 导师专属迟到标记（学生尝试标记应被 403 拦截；导师标记后双方可见统计与记录）
    assertThrows(AppError.class, () -> governance.markTardiness(studentId, map("student_id", studentId)));
    var late = governance.markTardiness(mentorId, map("student_id", studentId, "occurred_at", "2026-11-30 09:20", "note", "上午巡查迟到"));
    assertEquals("2026-11-30 09:20", late.get("occurred_at"));
    assertEquals(1, governance.listTardiness(mentorId, null).get("total_count"));
    assertEquals(1, governance.listTardiness(studentId, null).get("total_count"));

    // 7. Word (.docx) 周报自动提取 + 导师全组筛选与直接回复
    var baos = new java.io.ByteArrayOutputStream();
    try (var zos = new java.util.zip.ZipOutputStream(baos)) {
      zos.putNextEntry(new java.util.zip.ZipEntry("word/document.xml"));
      String xml = "<w:document><w:body>"
          + "<w:p><w:r><w:t>本周完成</w:t></w:r></w:p>"
          + "<w:p><w:r><w:t>完成食堂三档口高峰模拟复核</w:t></w:r></w:p>"
          + "<w:p><w:r><w:t>遇到问题</w:t></w:r></w:p>"
          + "<w:p><w:r><w:t>实地观察表字段待导师确认</w:t></w:r></w:p>"
          + "<w:p><w:r><w:t>下周计划</w:t></w:r></w:p>"
          + "<w:p><w:r><w:t>启动三档口实地抽样采集</w:t></w:r></w:p>"
          + "</w:body></w:document>";
      zos.write(xml.getBytes(java.nio.charset.StandardCharsets.UTF_8));
      zos.closeEntry();
    } catch (Exception e) {
      throw new RuntimeException(e);
    }
    var wr = governance.uploadWordReport(studentId, "李雨桐-第11周周报.docx", baos.toByteArray(), "2026第11周");
    assertTrue(wr.get("extracted_done").toString().contains("三档口"));
    assertTrue(wr.get("extracted_issues").toString().contains("观察表"));
    var mentorList = governance.listWordReports(mentorId, studentId, "submitted", null);
    assertEquals(1, list(mentorList.get("items")).size());
    var replied = governance.replyWordReport(mentorId, wr.get("id").toString(), map("reply", "观察表字段已通过，下周按计划采集。", "status", "reviewed"));
    assertEquals("reviewed", replied.get("status"));
  }

  @Test
  void newAttendanceProfileAndProgressCardsFlow() {
    String labId = uid();
    String mentorId = uid();
    String s1 = uid();
    String s2 = uid();

    db.insert("labs", map("id", labId, "name", "智能软件实验室"));
    db.insert("users", map("id", mentorId, "username", "m2_" + mentorId.substring(0, 6), "password_hash", "x", "display_name", "陈老师", "account_role", "mentor"));
    db.insert("users", map("id", s1, "username", "s1_" + s1.substring(0, 6), "password_hash", "x", "display_name", "张同学", "account_role", "student"));
    db.insert("users", map("id", s2, "username", "s2_" + s2.substring(0, 6), "password_hash", "x", "display_name", "林同学", "account_role", "student"));
    db.insert("memberships", map("lab_id", labId, "user_id", mentorId, "role", "mentor"));
    db.insert("memberships", map("lab_id", labId, "user_id", s1, "role", "student"));
    db.insert("memberships", map("lab_id", labId, "user_id", s2, "role", "student"));
    db.insert("mentorships", map("lab_id", labId, "mentor_id", mentorId, "student_id", s1));
    db.insert("mentorships", map("lab_id", labId, "mentor_id", mentorId, "student_id", s2));

    // 1. 学生自助设置本科生/研究生与年级
    var prof = governance.updateMyProfile(s1, map("degree", "master", "enrollment_year", 2025));
    assertEquals("研究生", prof.get("degree_label"));
    assertEquals("25级", prof.get("grade_label"));

    // 2. 默认正常到勤，昨日 0 人迟到 -> 请继续保持；昨日 1/2 人迟到(>=一半) -> 请加强监管；支持取消误标
    var initAtt = governance.listTardiness(mentorId, null);
    assertTrue(initAtt.get("yesterday_banner").toString().contains("请继续保持"));
    String yesterday = java.time.LocalDate.now().minusDays(1) + " 09:15";
    governance.markTardiness(mentorId, map("student_id", s1, "occurred_at", yesterday));
    var afterYesterday = governance.listTardiness(mentorId, null);
    assertTrue(afterYesterday.get("yesterday_banner").toString().contains("请加强监管"));

    var todayMark = governance.markTardiness(mentorId, map("student_id", s2));
    governance.cancelTardiness(mentorId, todayMark.get("id").toString());
    var afterCancel = governance.listTardiness(mentorId, s2);
    assertEquals(0, afterCancel.get("total_count"));

    // 3. 新版科研进度卡片：首张默认正在推进、第二张默认未开始、首张完成后第二张自动变正在推进
    governance.createProgressCard(s1, map("title", "A阶段", "description", "完成数据清洗"));
    var afterTwo = governance.createProgressCard(s1, map("title", "B阶段", "description", "模型对比实验"));
    var cards = list(afterTwo.get("items"));
    assertEquals(2, cards.size());
    assertEquals("in_progress", obj(cards.get(0)).get("status"));
    assertEquals("not_started", obj(cards.get(1)).get("status"));

    String cardAId = obj(cards.get(0)).get("id").toString();
    String cardBId = obj(cards.get(1)).get("id").toString();
    var afterCompleteA = governance.updateProgressCard(s1, cardAId, map("status", "completed"));
    var updatedCards = list(afterCompleteA.get("items"));
    assertEquals("completed", obj(updatedCards.get(0)).get("status"));
    assertEquals("in_progress", obj(updatedCards.get(1)).get("status"));

    // 4. 导师填写建议 -> 学生未采纳前禁止编辑其他卡片或新增卡片 -> 点击采纳后解锁
    governance.suggestProgressCard(mentorId, cardAId, map("suggestion", "补充边界条件验证"));
    assertThrows(AppError.class, () -> governance.updateProgressCard(s1, cardBId, map("title", "尝试修改其他卡片")));
    assertThrows(AppError.class, () -> governance.createProgressCard(s1, map("title", "C阶段")));

    governance.adoptProgressCard(s1, cardAId);
    var unlocked = governance.updateProgressCard(s1, cardBId, map("title", "B阶段（已按建议深化）"));
    assertEquals("B阶段（已按建议深化）", obj(list(unlocked.get("items")).get(1)).get("title"));

    // 5. 模拟 MySQL 最小权限账号（无 CREATE TABLE 权限）自动降级本地持久化扩展库不崩溃
    var deniedJdbc =
        new org.springframework.jdbc.core.JdbcTemplate() {
          @Override
          public List<Map<String, Object>> queryForList(String sql) {
            throw new org.springframework.jdbc.BadSqlGrammarException(
                "probe", sql, new java.sql.SQLSyntaxErrorException("Table doesn't exist"));
          }

          @Override
          public void execute(String sql) {
            throw new org.springframework.jdbc.BadSqlGrammarException(
                "ddl",
                sql,
                new java.sql.SQLSyntaxErrorException(
                    "CREATE command denied to user 'yanji_app'@'localhost'"));
          }
        };
    var fallbackDetails = new cn.yanji.service.CollaborationDetails(deniedJdbc);
    fallbackDetails.put("student:test-no-create", map("degree", "master", "enrollment_year", 2026));
    assertEquals("master", fallbackDetails.get("student:test-no-create").get("degree"));
  }
}
