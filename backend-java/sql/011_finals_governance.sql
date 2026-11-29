-- 研迹 3.0 科研治理增强表：导师实时研究宪章 & 课题组师兄师姐脱敏典范库
CREATE TABLE IF NOT EXISTS `research_charters` (
  `id` varchar(36) NOT NULL,
  `lab_id` varchar(64) NOT NULL,
  `student_id` varchar(64) NOT NULL,
  `thesis_id` varchar(64) NOT NULL,
  `title` varchar(200) NOT NULL,
  `focus_direction` text NOT NULL,
  `red_lines` text NOT NULL,
  `version` int NOT NULL DEFAULT 1,
  `updated_by` varchar(64) NOT NULL,
  `updated_at` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_charter_thesis` (`thesis_id`)
);

CREATE TABLE IF NOT EXISTS `lab_exemplars` (
  `id` varchar(36) NOT NULL,
  `lab_id` varchar(64) NOT NULL,
  `category` varchar(40) NOT NULL,
  `title` varchar(200) NOT NULL,
  `anonymous_source` varchar(120) NOT NULL,
  `takeaway` text NOT NULL,
  `excerpt` text NOT NULL,
  `curated_by` varchar(64) NOT NULL,
  `created_at` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_exemplars_lab` (`lab_id`, `created_at`)
);
