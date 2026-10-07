package cn.yanji.service;

import static cn.yanji.core.Data.*;

import cn.yanji.core.*;
import cn.yanji.mapper.Repository;
import java.util.*;

@org.springframework.stereotype.Service
public class Access {
  final Repository db;

  public Access(Repository db) {
    this.db = db;
  }

  public Map<String, Object> found(Map<String, Object> row) {
    if (row == null) throw new AppError(404, "NOT_FOUND", "对象不存在");
    return row;
  }

  public boolean member(String actor, String lab, String role) {
    Map<String, Object> l = db.get("labs", lab);
    return l != null
        && eq(l.get("status"), "active")
        && db
            .query("memberships", "WHERE user_id=? AND lab_id=? AND active=TRUE", actor, lab)
            .stream()
            .anyMatch(m -> role == null || eq(m.get("role"), role));
  }

  public boolean canStudent(String actor, String student, String lab, boolean mentorOnly) {
    return member(student, lab, "student")
        && ((!mentorOnly && eq(actor, student))
            || (member(actor, lab, "mentor")
                && db.one(
                        "mentorships",
                        "WHERE lab_id=? AND student_id=? AND mentor_id=? AND active=TRUE",
                        lab,
                        student,
                        actor)
                    != null));
  }

  public void student(String actor, String student, String lab, boolean mentorOnly) {
    require(canStudent(actor, student, lab, mentorOnly), 403, "FORBIDDEN", "无权访问该学生");
  }

  public String lab(String actor, String student, boolean mentorOnly) {
    for (Map<String, Object> m :
        db.query("memberships", "WHERE user_id=? AND role='student' AND active=TRUE", student))
      if (canStudent(actor, student, str(m, "lab_id"), mentorOnly)) return str(m, "lab_id");
    throw new AppError(403, "FORBIDDEN", "无权访问该学生");
  }

  public Map<String, Object> visible(String actor, String table, String id) {
    Map<String, Object> r = found(db.lock(table, id));
    require(
        canStudent(actor, str(r, "student_id"), str(r, "lab_id"), false),
        404,
        "NOT_FOUND",
        "对象不存在");
    return r;
  }

  public boolean source(String actor, Map<String, Object> row) {
    if (row == null || row.get("revoked_at") != null || !member(actor, str(row, "lab_id"), null))
      return false;
    return eq(actor, row.get("owner_id"))
        || eq(row.get("visibility"), "lab")
        || (eq(row.get("visibility"), "mentors")
            && canStudent(actor, str(row, "owner_id"), str(row, "lab_id"), true));
  }

  public List<Map<String, Object>> scopes(String actor, String student) {
    List<Map<String, Object>> out =
        db.all("memberships").stream()
            .filter(
                m ->
                    eq(m.get("role"), "student")
                        && eq(m.get("active"), true)
                        && (student == null || eq(m.get("user_id"), student))
                        && canStudent(actor, str(m, "user_id"), str(m, "lab_id"), false))
            .toList();
    require(!out.isEmpty(), 403, "FORBIDDEN", "无可访问的学生范围");
    return out;
  }

  public boolean inScopes(Map<String, Object> row, List<Map<String, Object>> scopes, String owner) {
    return scopes.stream()
        .anyMatch(
            s -> eq(s.get("lab_id"), row.get("lab_id")) && eq(s.get("user_id"), row.get(owner)));
  }

  public void evidence(String actor, String lab, Object references) {
    for (Object raw : list(references)) {
      Map<String, Object> ref = obj(raw), s = db.get("sources", str(ref, "source_id"));
      require(source(actor, s) && eq(s.get("lab_id"), lab), 404, "NOT_FOUND", "来源不存在");
      Map<String, Object> rev =
          db.one(
              "source_revisions",
              "WHERE source_id=? AND revision=?",
              s.get("id"),
              ref.get("source_revision"));
      Map<String, Object> locator = obj(ref.get("locator"));
      require(
          rev != null
              && eq(rev.get("locator_scheme"), locator.get("kind"))
              && rev.get("text_snapshot") != null,
          422,
          "SOURCE_NOT_READY",
          "引用来源尚未就绪");
      String text = sourceExcerpt(rev, locator, null);
      require(
          text.contains(String.valueOf(ref.get("quote"))), 422, "VALIDATION_ERROR", "引用片段与来源内容不匹配");
    }
  }

  public String sourceExcerpt(
      Map<String, Object> revision, Map<String, Object> locator, String chunkId) {
    require(
        eq(locator.get("kind"), revision.get("locator_scheme")),
        422,
        "VALIDATION_ERROR",
        "locator 与来源类型不符");
    var chunks =
        db
            .query(
                "chunks",
                "WHERE source_id=? AND source_revision=?",
                revision.get("source_id"),
                revision.get("revision"))
            .stream()
            .filter(c -> sameLocator(obj(c.get("locator")), locator))
            .filter(c -> chunkId == null || eq(c.get("chunk_id"), chunkId))
            .sorted(
                Comparator.<Map<String, Object>>comparingInt(c -> chunkOrder(str(c, "chunk_id")))
                    .thenComparing(c -> str(c, "chunk_id")))
            .toList();
    if (!chunks.isEmpty())
      return chunks.stream()
          .map(c -> str(c, "text"))
          .collect(java.util.stream.Collectors.joining());
    require(
        chunkId == null && eq(locator.get("kind"), "record_field"), 404, "NOT_FOUND", "位置或分块不存在");
    return recordExcerpt(str(revision, "text_snapshot"), locator);
  }

  static boolean sameLocator(Map<String, Object> left, Map<String, Object> right) {
    var a = new LinkedHashMap<>(left);
    var b = new LinkedHashMap<>(right);
    a.values().removeIf(Objects::isNull);
    b.values().removeIf(Objects::isNull);
    return a.equals(b);
  }

  static int chunkOrder(String id) {
    try {
      return Integer.parseInt(id.substring(id.lastIndexOf(':') + 1));
    } catch (RuntimeException ignored) {
      return 0;
    }
  }

  public String recordExcerpt(String text, Map<String, Object> locator) {
    Map<String, Object> fields;
    try {
      fields = obj(parse(text));
    } catch (Exception e) {
      return text;
    }
    require(
        eq(locator.get("kind"), "record_field") && fields.containsKey(str(locator, "field")),
        404,
        "NOT_FOUND",
        "来源字段不存在");
    Object v = fields.get(str(locator, "field"));
    return v instanceof String s ? s : json(v);
  }
}
