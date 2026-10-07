# MinIO 文件存储与 EasyTier 联调

上传接口和下载接口保持不变。前端通过带登录 token 的后端接口上传和下载；后端与文献 Worker 使用同一个 MinIO bucket。周报正文、文献元信息、阅读笔记、解析正文和检索分块继续存入 MySQL，原始 PDF、DOCX、图片存入私有 bucket。

## 地址如何填写

- `0.0.0.0` 仅用于服务监听所有网卡，不能作为前端请求地址或 `MINIO_ENDPOINT`。
- 后端和 MinIO 都在你电脑运行：`MINIO_ENDPOINT=127.0.0.1:9000`。MinIO 可以只监听 `127.0.0.1`，前端无须连 MinIO。
- 前端调用 `http://你的EasyTier虚拟IPv4:8000/api/v1`。截图中的本机地址看起来是 `192.168.8.230`，请在 EasyTier 确认；若确认是该地址，则使用 `http://192.168.8.230:8000/api/v1`。
- 后端监听示例：`python -m uvicorn app.main:app --host 0.0.0.0 --port 8000`。也可只绑定你的 EasyTier IP。
- 如果 MinIO 单独放在另一台虚拟局域网电脑，后端填写那台电脑的虚拟 IP 和 API 端口，例如 `192.168.8.231:9000`；MinIO 需绑定该网卡或 `0.0.0.0:9000`。
- `9000` 是对象 API，`9001` 是管理控制台。前端不配置 MinIO 密钥，也不需要开放这两个端口；Windows 防火墙只需按联调需求允许虚拟局域网访问后端 8000。
- 前端使用 Authorization header 上传和下载，不需要 MinIO CORS。若浏览器直接调用后端，后端需允许前端实际开发 origin，或使用前端开发代理。

## 后端配置

在 `backend/.env` 填写以下配置（SDK endpoint 不含 http:// 前缀）：

```dotenv
STORAGE_BACKEND=minio
MINIO_ENDPOINT=127.0.0.1:9000
MINIO_BUCKET=yanji-files
MINIO_SECURE=false
MINIO_ACCESS_KEY=在本机填写
MINIO_SECRET_KEY=在本机填写
STORAGE_ROOT=./private_files
```

HTTPS MinIO 对应 `MINIO_SECURE=true`。API 与 Worker 必须使用相同 endpoint、bucket 和凭据。bucket 保持私有。生产部署建议建立只允许该 bucket 的专用应用账号。

## 旧文件迁移和切换

1. 暂停文件上传并停止 API / 文件 Worker，避免切换期间新增文件。
2. 先保留 `STORAGE_BACKEND=local`，填写 MinIO 配置。
3. 在 backend 目录执行 `python -m scripts.migrate_files_to_minio`。工具按数据库 files 记录读取原目录，必要时创建私有 bucket，复制原 object_key，并逐个验证远端大小和 SHA-256；不删除原文件，不改数据库记录。
4. 全部验证通过后设置 `STORAGE_BACKEND=minio`，重启 API 和 Worker。
5. 通过现有文件下载接口和文献解析验证。原目录可保留作迁移备份，但切换后新增文件只写 MinIO；直接切回 local 会缺少这些新文件，回滚前需同步回本地。

## 数据和运行

MinIO 数据目录应使用持久化磁盘，如 `D:\work\minio\data`，并与 MySQL 一起备份。安装后的 `start-minio.ps1` 在后台启动，`stop-minio.ps1` 停止本次实例。电脑重启后重新启动 MinIO，再启动 API 和 Worker。管理凭据保存在本机文件，不应提交或发到聊天中。

本机安装使用官方源码 `RELEASE.2025-10-15T17-29-55Z` 编译，无需 Docker。Go 编译器、源码缓存与构建缓存也保存在 `D:\work\minio` 下。控制台可在本机打开 `http://127.0.0.1:9001`，登录凭据见安装目录的 `credentials.json`（仅本机用户与 SYSTEM 可读）；联调环境后端使用同一随机账号。

2026-10-06 已完成本机安装和切换，bucket 为 `yanji-files`，已迁移并校验 16 个历史文件。源码安装的 `--version` 显示 `DEVELOPMENT.GOGET`，实际源码版本可通过 `D:\work\minio\go\bin\go.exe version -m D:\work\minio\minio.exe` 查询，模块提交为 `9e49d5e7a648`。API 和 Worker 在修改配置后需要重新启动。

```powershell
& 'D:\work\minio\start-minio.ps1'
# 在 backend 目录检查实际对象读写
python -m scripts.check_minio
# 停止
& 'D:\work\minio\stop-minio.ps1'
```

后端上传验证通过后才写 MinIO。下载和 Worker 临时下载到系统临时目录，正常完成或解析失败后清除；系统崩溃可能留下临时文件。MinIO 不可用时接口返回可重试的 503，Worker 按现有队列规则重试，不自动转存到本地。

SDK 参考：[MinIO 官方 Python API](https://github.com/minio/minio-py/blob/master/docs/API.md)。
