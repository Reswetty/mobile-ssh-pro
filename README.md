# Mobile SSH Pro

手机 SSH 客户端（Android，Flutter 开发），中文界面，深色主题。

## 功能

- **主机管理**：增删改服务器，密码或私钥登录，本地保存
- **SSH 终端**：交互式终端（xterm），Esc/Tab/Ctrl+C/方向键按键条
- **快捷指令**：常用 Linux 指令面板，可增删改，点按发送
- **SFTP 文件管理**：浏览远程目录、上传、下载到手机 Download 目录、删除
- **指纹/面容解锁**：可选开启，保护保存的服务器凭据
- **设置**：终端字体大小、配色主题（深色蓝/纯黑/护眼绿）、连接超时、屏幕常亮、断线自动重连、新主机默认值、导出/导入主机配置
- **应用内更新**：启动自动检查新版本，App 内下载安装

## 构建

需要 Flutter（stable）+ JDK 17 + Android SDK。

```bash
flutter pub get
flutter build apk --release
```

说明：

- 仓库未包含签名密钥；无 `signing/key.properties` 时 release 包自动使用 debug 签名，可直接安装测试。正式发布请自行生成 keystore 并按 `android/app/build.gradle` 的约定放到 `signing/` 目录（该目录已被 .gitignore 排除，不要提交密钥）。
- 仓库未包含二进制文件（gradle-wrapper.jar、启动图标 PNG）；首次构建前如缺失，运行 `flutter create .` 可重新生成。
- 应用内更新检查地址在 `lib/main.dart` 的 `kUpdateCheckUrl`，自建更新源时改成自己的 version.json 地址（格式：versionCode / versionName / apkUrl / changelog / forceUpdate）。

## 依赖

- dartssh2（SSH/SFTP）
- xterm（终端渲染）
- local_auth（生物识别）
- file_picker、path_provider、shared_preferences
