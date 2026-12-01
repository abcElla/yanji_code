package cn.yanji.service;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataAccessException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

/**
 * 自适应扩展表路由器：
 * 1. 先通过 SELECT 1 FROM <table> WHERE 1=0 检测表是否已在主库存在（避免最小权限 MySQL 账号无 CREATE 权限报错）；
 * 2. 表不存在时优先尝试在主库执行 CREATE TABLE；
 * 3. 若主库账号无 CREATE 权限，自动无缝路由至本地持久化 H2 扩展库（./data/yanji-ext-store），零配置直接可用。
 */
@org.springframework.stereotype.Component
public final class ExtensionTableRouter {
  private static final Logger LOG = LoggerFactory.getLogger(ExtensionTableRouter.class);
  private static final List<String> EXTENSION_TABLES =
      List.of(
          "collaboration_details",
          "research_charters",
          "lab_exemplars",
          "lab_tardiness",
          "lab_word_reports",
          "research_plan_cards",
          "student_resource_events");

  private static volatile JdbcTemplate sharedFallbackH2;

  private final JdbcTemplate primary;
  private final Map<String, JdbcTemplate> tableRoutes = new ConcurrentHashMap<>();

  public ExtensionTableRouter(JdbcTemplate primary) {
    this.primary = primary;
  }

  public JdbcTemplate registerAndResolve(String tableName, String createTableSql) {
    return tableRoutes.computeIfAbsent(
        tableName,
        name -> {
          if (tableExists(primary, name)) {
            return primary;
          }
          try {
            primary.execute(createTableSql);
            return primary;
          } catch (DataAccessException ex) {
            LOG.info(
                "Primary DB user lacks CREATE privilege for table '{}'; routing '{}' to local persistent store (./data/yanji-ext-store).",
                name,
                name);
            JdbcTemplate ext = ensureSharedLocalStore();
            ext.execute(createTableSql);
            return ext;
          }
        });
  }

  public JdbcTemplate resolveForSql(String sql) {
    if (sql != null) {
      for (String tbl : EXTENSION_TABLES) {
        if (sql.contains(tbl)) {
          return tableRoutes.getOrDefault(tbl, primary);
        }
      }
    }
    return primary;
  }

  public List<Map<String, Object>> queryForList(String sql, Object... args) {
    return resolveForSql(sql).queryForList(sql, args);
  }

  public int update(String sql, Object... args) {
    return resolveForSql(sql).update(sql, args);
  }

  private static boolean tableExists(JdbcTemplate jdbc, String tableName) {
    try {
      jdbc.queryForList("SELECT 1 FROM " + tableName + " WHERE 1=0");
      return true;
    } catch (DataAccessException ex) {
      return false;
    }
  }

  private static synchronized JdbcTemplate ensureSharedLocalStore() {
    if (sharedFallbackH2 != null) return sharedFallbackH2;
    try {
      Path dir = Path.of("data").toAbsolutePath();
      Files.createDirectories(dir);
      String dbFile = dir.resolve("yanji-ext-store").toString().replace('\\', '/');
      DriverManagerDataSource ds = new DriverManagerDataSource();
      ds.setDriverClassName("org.h2.Driver");
      ds.setUrl(
          "jdbc:h2:file:" + dbFile + ";MODE=MySQL;DATABASE_TO_LOWER=TRUE;DB_CLOSE_DELAY=-1");
      ds.setUsername("sa");
      ds.setPassword("");
      sharedFallbackH2 = new JdbcTemplate(ds);
      return sharedFallbackH2;
    } catch (Exception e) {
      throw new IllegalStateException("Failed to initialize local persistent extension store", e);
    }
  }
}
