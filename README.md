# 研迹前端

Flutter Android客户端位于 [frontend/apps/mobile](frontend/apps/mobile/README.md)。

安装Flutter与Android SDK后，复制`.env.example`为`.env`，配置后端地址，在移动端目录执行`flutter pub get`及`flutter run --dart-define-from-file=.env`。

验证：2026-10-07 前端回归75项通过、1项跳过，静态分析通过；真实三端问答和周报流程已复测。
