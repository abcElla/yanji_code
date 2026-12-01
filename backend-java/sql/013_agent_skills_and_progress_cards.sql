-- 研迹 3.3：新版科研进度卡片流（阶段自定+状态自动推进+导师建议采纳锁）与学生资料访问埋点
CREATE TABLE IF NOT EXISTS research_plan_cards (
  id VARCHAR(36) PRIMARY KEY,
  lab_id VARCHAR(64) NOT NULL,
  student_id VARCHAR(64) NOT NULL,
  sort_order INT NOT NULL DEFAULT 0,
  title VARCHAR(200) NOT NULL,
  description TEXT,
  status VARCHAR(32) NOT NULL DEFAULT 'not_started',
  mentor_suggestion TEXT,
  mentor_id VARCHAR(64),
  suggestion_status VARCHAR(32) NOT NULL DEFAULT 'none',
  created_at TIMESTAMP NOT NULL,
  updated_at TIMESTAMP NOT NULL
);

CREATE TABLE IF NOT EXISTS student_resource_events (
  id VARCHAR(36) PRIMARY KEY,
  lab_id VARCHAR(64) NOT NULL,
  student_id VARCHAR(64) NOT NULL,
  resource_type VARCHAR(32) NOT NULL,
  resource_id VARCHAR(64) NOT NULL,
  resource_title VARCHAR(255) NOT NULL,
  action VARCHAR(32) NOT NULL,
  created_at TIMESTAMP NOT NULL
);
