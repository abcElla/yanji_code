package cn.yanji.service;

import static cn.yanji.core.Data.*;

import java.util.*;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.jdbc.core.JdbcTemplate;

@org.springframework.stereotype.Service
public class CollaborationDetails {
  final JdbcTemplate jdbc;

  public CollaborationDetails(JdbcTemplate primaryJdbc) {
    this(new ExtensionTableRouter(primaryJdbc));
  }

  @Autowired
  public CollaborationDetails(ExtensionTableRouter router) {
    this.jdbc =
        router.registerAndResolve(
            "collaboration_details",
            "CREATE TABLE IF NOT EXISTS collaboration_details (id VARCHAR(100) PRIMARY KEY, payload LONGTEXT NOT NULL)");
  }

  public Map<String, Object> get(String id) {
    var rows = jdbc.queryForList("SELECT payload FROM collaboration_details WHERE id=?", id);
    return rows.isEmpty() ? map() : obj(parse(rows.get(0).get("payload").toString()));
  }

  public void put(String id, Map<String, Object> value) {
    if (jdbc.update("UPDATE collaboration_details SET payload=? WHERE id=?", json(value), id) == 0)
      jdbc.update("INSERT INTO collaboration_details (id,payload) VALUES (?,?)", id, json(value));
  }
}
