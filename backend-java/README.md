# 研迹业务后端

完整电脑部署、数据库初始化、演示数据导入与 Android 安装流程见 [部署指南](../README.md)。

本目录包含 Maven 业务后端工程，默认端口 8000。部署时启用 `mysql` profile，通过上级 `deploy/deployment.local.json` 和部署脚本设置数据库、MinIO、Agent 及内部通信密钥。首次部署使用 `sql/000_current_schema_mysql.sql`；后续迁移由 `../deploy/migrate-database.ps1` 执行。
