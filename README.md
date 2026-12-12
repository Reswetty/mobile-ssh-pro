# Mobile SSH Pro

手机 SSH 客户端（Android，Flutter 开发），中文界面，7 种应用主题可切换。

## 功能

- **主机管理**：增删改服务器，密码或私钥登录，本地保存；分组、收藏、搜索、最近连接排序
- **SSH 终端**：交互式终端（xterm），Esc/Tab/Ctrl+C/方向键按键条
- **快捷指令**：常用 Linux 指令面板，可增删改，点按发送
- **SFTP 文件管理**：浏览远程目录、上传、下载到手机 Download 目录、删除
- **服务器状态监控**：CPU/内存/磁盘/负载/运行时间/网络流量速率，每 3 秒刷新
- **代理连接**：每台主机可配 SOCKS5 / HTTP CONNECT 代理（含账号密码），终端、SFTP、监控都走代理
- **密钥管理**：生成 Ed25519 密钥对、导入私钥、复制公钥；主机可选用密钥库密钥免密登录
- **主机指纹校验**：首次连接确认服务器指纹并保存，变化时警告防中间人
- **指纹/面容解锁**：可选开启，保护保存的服务器凭据
- **外观**：7 种应用主题（深邃蓝/纯黑/浅色白/护眼绿/梦幻紫/暖阳橙/青碧），设置里点选立即全 App 生效
- **设置**：终端字体大小、12 种终端配色主题（深色蓝/纯黑/护眼绿/Dracula/One Dark/Solarized Dark/Solarized Light/Monokai/Nord/Tokyo Night/Gruvbox Dark/Catppuccin Mocha，设置里网格预览选）、连接超时、屏幕常亮、断线自动重连、新主机默认值、导出/导入主机配置
- **Docker 管理**：容器列表、启动/停止/重启、查看日志、资源占用
- **面板快捷打开**：每台主机可存宝塔/n8n 等网页后台，菜单一键打开
- **SFTP 增强**：在线编辑文本、压缩/解压、改权限、多选批量删除、新建文件夹、重命名
- **终端增强**：多会话标签页、选中复制、粘贴、搜索输出、后台保活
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
