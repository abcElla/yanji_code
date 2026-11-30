-- 研迹 3.2：导师专属实验室迟到标记与统计、Word 周报一键解析与全组汇总审阅
CREATE TABLE IF NOT EXISTS lab_tardiness (
  id VARCHAR(36) PRIMARY KEY,
  lab_id VARCHAR(64) NOT NULL,
  student_id VARCHAR(64) NOT NULL,
  mentor_id VARCHAR(64) NOT NULL,
  occurred_at VARCHAR(40) NOT NULL,
  note TEXT,
  created_at TIMESTAMP NOT NULL
);

CREATE TABLE IF NOT EXISTS lab_word_reports (
  id VARCHAR(36) PRIMARY KEY,
  lab_id VARCHAR(64) NOT NULL,
  student_id VARCHAR(64) NOT NULL,
  week_label VARCHAR(40) NOT NULL,
  file_name VARCHAR(255) NOT NULL,
  stored_path VARCHAR(500) NOT NULL,
  extracted_summary TEXT NOT NULL,
  extracted_done TEXT,
  extracted_issues TEXT,
  extracted_next TEXT,
  status VARCHAR(32) NOT NULL DEFAULT 'submitted',
  mentor_reply TEXT,
  replied_by VARCHAR(64),
  replied_at TIMESTAMP NULL,
  created_at TIMESTAMP NOT NULL
);
