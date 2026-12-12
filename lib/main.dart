import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xterm/xterm.dart';

const kBg = Color(0xFF0D1117);
const kSurface = Color(0xFF161B22);
const kAccent = Color(0xFF58A6FF);
const kGreen = Color(0xFF238636);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.black,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.black,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const MobileSSHApp());
}

class MobileSSHApp extends StatelessWidget {
  const MobileSSHApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mobile SSH Pro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: kBg,
        appBarTheme: const AppBarTheme(backgroundColor: kSurface, elevation: 0),
        colorScheme: const ColorScheme.dark(primary: kAccent, secondary: kGreen),
        floatingActionButtonTheme:
            const FloatingActionButtonThemeData(backgroundColor: kGreen),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          filled: true,
          fillColor: kSurface,
        ),
      ),
      home: const BiometricGateScreen(),
    );
  }
}

/// 生物识别解锁守卫（指纹 / 面容 / 锁屏密码）
class BiometricGateScreen extends StatefulWidget {
  const BiometricGateScreen({super.key});
  @override
  State<BiometricGateScreen> createState() => _BiometricGateScreenState();
}

class _BiometricGateScreenState extends State<BiometricGateScreen> {
  final LocalAuthentication _auth = LocalAuthentication();
  bool _checking = true;
  bool _unlocked = false;
  String _statusText = '正在验证身份...';

  @override
  void initState() {
    super.initState();
    _checkAndAuthenticate();
  }

  Future<void> _checkAndAuthenticate() async {
    final prefs = await SharedPreferences.getInstance();
    final lockEnabled = prefs.getBool('biometric_lock_enabled') ?? false;
    if (!lockEnabled) {
      if (mounted) setState(() { _unlocked = true; _checking = false; });
      return;
    }
    if (mounted) {
      setState(() { _checking = true; _statusText = '请验证指纹或面容以解锁'; });
    }
    try {
      final canCheck =
          await _auth.canCheckBiometrics || await _auth.isDeviceSupported();
      if (!canCheck) {
        if (mounted) setState(() { _unlocked = true; _checking = false; });
        return;
      }
      final ok = await _auth.authenticate(
        localizedReason: '验证身份以访问保存的服务器密码与私钥',
        options: const AuthenticationOptions(
          stickyAuth: true,
          biometricOnly: false, // 无指纹时回退锁屏密码，防锁死
        ),
      );
      if (mounted) {
        setState(() {
          _unlocked = ok;
          _checking = false;
          if (!ok) _statusText = '身份验证未通过，点击下方按钮重试';
        });
      }
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() { _checking = false; _statusText = '验证异常: ${e.message}\n点击下方按钮重试'; });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_unlocked) return const HostListScreen();
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.fingerprint, size: 72, color: kAccent),
            const SizedBox(height: 20),
            Text(_statusText, textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 24),
            if (_checking) const CircularProgressIndicator(),
            if (!_checking)
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: kGreen,
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                ),
                onPressed: _checkAndAuthenticate,
                icon: const Icon(Icons.lock_open, color: Colors.white),
                label: const Text('重新验证解锁', style: TextStyle(color: Colors.white)),
              ),
          ]),
        ),
      ),
    );
  }
}

/// 服务器配置
class SSHHost {
  String id, name, host, username, password, privateKey;
  int port;
  SSHHost({
    required this.id, required this.name, required this.host,
    this.port = 22, this.username = 'root',
    this.password = '', this.privateKey = '',
  });
  Map<String, dynamic> toJson() => {
        'id': id, 'name': name, 'host': host, 'port': port,
        'username': username, 'password': password, 'privateKey': privateKey,
      };
  factory SSHHost.fromJson(Map<String, dynamic> j) => SSHHost(
        id: j['id'] ?? '', name: j['name'] ?? '', host: j['host'] ?? '',
        port: j['port'] ?? 22, username: j['username'] ?? 'root',
        password: j['password'] ?? '', privateKey: j['privateKey'] ?? '',
      );
}

/// 快捷指令
class QuickSnippet {
  String title, command;
  bool autoEnter;
  QuickSnippet({required this.title, required this.command, this.autoEnter = true});
  Map<String, dynamic> toJson() =>
      {'title': title, 'command': command, 'autoEnter': autoEnter};
  factory QuickSnippet.fromJson(Map<String, dynamic> j) => QuickSnippet(
        title: j['title'] ?? '', command: j['command'] ?? '',
        autoEnter: j['autoEnter'] ?? true);
}

const _defaultSnippets = [
  ['ls -la', 'ls -la'], ['pwd', 'pwd'], ['df -h', 'df -h'],
  ['free -h', 'free -h'], ['docker ps', 'docker ps'],
  ['top', 'top'], ['uptime', 'uptime'], ['cd ~', 'cd ~'],
  ['clear', 'clear'], ['exit', 'exit'],
];

Future<List<QuickSnippet>> loadSnippets() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString('quick_snippets');
  if (raw == null) {
    return _defaultSnippets.map((e) => QuickSnippet(title: e[0], command: e[1])).toList();
  }
  final list = jsonDecode(raw) as List;
  return list.map((e) => QuickSnippet.fromJson(e as Map<String, dynamic>)).toList();
}

Future<void> saveSnippets(List<QuickSnippet> s) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('quick_snippets', jsonEncode(s.map((e) => e.toJson()).toList()));
}

/// 建立 SSH 连接（密码或私钥）
Future<SSHClient> connectSSH(SSHHost h) async {
  final prefs = await SharedPreferences.getInstance();
  final timeoutSec = prefs.getInt('connect_timeout') ?? 15;
  final socket = await SSHSocket.connect(h.host, h.port,
      timeout: Duration(seconds: timeoutSec));
  List<SSHKeyPair>? identities;
  if (h.privateKey.trim().isNotEmpty) {
    identities = SSHKeyPair.fromPem(h.privateKey.trim());
  }
  final client = SSHClient(
    socket,
    username: h.username,
    identities: identities,
    onPasswordRequest: () => h.password.isEmpty ? null : h.password,
  );
  await client.authenticated;
  return client;
}

String fmtSize(int? bytes) {
  if (bytes == null) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

void snack(BuildContext context, String msg) {
  ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 4)));
}

/// 应用设置（持久化到 shared_preferences）
class AppSettings {
  bool biometric;
  double fontSize;
  String theme; // dark_blue / black / green
  int timeout;
  bool keepScreenOn;
  bool autoReconnect;
  String defaultUsername;
  int defaultPort;
  bool autoCheckUpdate;
  AppSettings({
    this.biometric = false,
    this.fontSize = 13,
    this.theme = 'dark_blue',
    this.timeout = 15,
    this.keepScreenOn = false,
    this.autoReconnect = false,
    this.defaultUsername = 'root',
    this.defaultPort = 22,
    this.autoCheckUpdate = true,
  });
}

Future<AppSettings> loadSettings() async {
  final p = await SharedPreferences.getInstance();
  return AppSettings(
    biometric: p.getBool('biometric_lock_enabled') ?? false,
    fontSize: p.getDouble('term_font_size') ?? 13,
    theme: p.getString('term_theme') ?? 'dark_blue',
    timeout: p.getInt('connect_timeout') ?? 15,
    keepScreenOn: p.getBool('keep_screen_on') ?? false,
    autoReconnect: p.getBool('auto_reconnect') ?? false,
    defaultUsername: p.getString('default_username') ?? 'root',
    defaultPort: p.getInt('default_port') ?? 22,
    autoCheckUpdate: p.getBool('auto_check_update') ?? true,
  );
}

Future<void> saveSetting(String key, Object value) async {
  final p = await SharedPreferences.getInstance();
  if (value is bool) await p.setBool(key, value);
  if (value is int) await p.setInt(key, value);
  if (value is double) await p.setDouble(key, value);
  if (value is String) await p.setString(key, value);
}

/// 终端配色主题
TerminalTheme terminalThemeOf(String name) {
  const base = TerminalThemes.defaultTheme;
  TerminalTheme variant(Color bg, Color fg, Color cursor) => TerminalTheme(
        cursor: cursor, selection: base.selection,
        foreground: fg, background: bg,
        black: base.black, red: base.red, green: base.green,
        yellow: base.yellow, blue: base.blue, magenta: base.magenta,
        cyan: base.cyan, white: base.white,
        brightBlack: base.brightBlack, brightRed: base.brightRed,
        brightGreen: base.brightGreen, brightYellow: base.brightYellow,
        brightBlue: base.brightBlue, brightMagenta: base.brightMagenta,
        brightCyan: base.brightCyan, brightWhite: base.brightWhite,
        searchHitBackground: base.searchHitBackground,
        searchHitBackgroundCurrent: base.searchHitBackgroundCurrent,
        searchHitForeground: base.searchHitForeground,
      );
  switch (name) {
    case 'black':
      return variant(Colors.black, Colors.white, Colors.white70);
    case 'green':
      return variant(const Color(0xFF0A1A10), const Color(0xFF7EE787),
          const Color(0xFF3FB950));
    default: // dark_blue 深色蓝
      return variant(kBg, const Color(0xFFC9D1D9), kAccent);
  }
}

/// 保持屏幕常亮（原生 FLAG_KEEP_SCREEN_ON）
Future<void> setKeepScreenOn(bool on) async {
  try {
    await _installerChannel.invokeMethod('setKeepScreenOn', {'on': on});
  } catch (_) {}
}

/// 手机 Download 目录（写不了退回应用外部目录）
Future<Directory> downloadDir() async {
  final dl = Directory('/storage/emulated/0/Download');
  try {
    if (await dl.exists()) {
      final probe = File('${dl.path}/.ssh_pro_probe');
      await probe.writeAsString('');
      await probe.delete();
      return dl;
    }
  } catch (_) {}
  final ext = await getExternalStorageDirectory();
  if (ext != null) return ext;
  return getApplicationDocumentsDirectory();
}

/// 应用内更新：检查 weshoes.cn 上的 version.json，下载 APK 后调系统安装
const kUpdateCheckUrl = 'https://weshoes.cn/app/mobile-ssh/version.json';
const kFallbackVersionCode = 3;
const kFallbackVersionName = '1.2.0';
const _installerChannel = MethodChannel('mobile_ssh/installer');

Future<({int code, String name})> currentAppVersion() async {
  try {
    final r = await _installerChannel.invokeMapMethod<String, dynamic>('getVersion');
    if (r != null) {
      return (
        code: (r['versionCode'] as num?)?.toInt() ?? kFallbackVersionCode,
        name: (r['versionName'] as String?) ?? kFallbackVersionName,
      );
    }
  } catch (_) {}
  return (code: kFallbackVersionCode, name: kFallbackVersionName);
}

Future<void> checkForUpdate(BuildContext context, {bool manual = false}) async {
  Map<String, dynamic> info;
  try {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    final req = await client.getUrl(Uri.parse(kUpdateCheckUrl));
    req.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    final resp = await req.close().timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) throw Exception('HTTP ${resp.statusCode}');
    final body = await resp.transform(utf8.decoder).join();
    client.close();
    info = jsonDecode(body) as Map<String, dynamic>;
  } catch (e) {
    if (manual && context.mounted) snack(context, '检查更新失败：$e');
    return;
  }
  final cur = await currentAppVersion();
  final newCode = (info['versionCode'] as num?)?.toInt() ?? 0;
  if (newCode <= cur.code) {
    if (manual && context.mounted) snack(context, '已是最新版本（${cur.name}）');
    return;
  }
  if (!context.mounted) return;
  final newName = info['versionName']?.toString() ?? '$newCode';
  final changelog = info['changelog']?.toString() ?? '';
  final apkUrl = info['apkUrl']?.toString() ?? '';
  final force = info['forceUpdate'] == true;
  if (apkUrl.isEmpty) {
    if (manual) snack(context, '更新信息缺少下载地址');
    return;
  }
  await showDialog<void>(
    context: context,
    barrierDismissible: !force,
    builder: (dialogContext) => PopScope(
      canPop: !force,
      child: AlertDialog(
        title: Text('发现新版本 $newName'),
        content: SingleChildScrollView(
          child: Text(changelog.isEmpty ? '有新版本可用，是否立即更新？' : changelog),
        ),
        actions: [
          if (!force)
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('稍后'),
            ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kGreen),
            onPressed: () {
              Navigator.pop(dialogContext);
              _downloadAndInstall(context, apkUrl, force: force);
            },
            child: const Text('立即更新', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    ),
  );
}

Future<void> _downloadAndInstall(BuildContext context, String apkUrl,
    {required bool force}) async {
  double progress = 0;
  String status = '正在下载更新…';
  StateSetter? setDialogState;
  var dialogOpen = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => StatefulBuilder(
      builder: (_, setState) {
        setDialogState = setState;
        return PopScope(
          canPop: false,
          child: AlertDialog(
            title: const Text('下载更新'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              LinearProgressIndicator(value: progress > 0 ? progress : null),
              const SizedBox(height: 12),
              Text(progress > 0
                  ? '$status ${(progress * 100).toStringAsFixed(0)}%'
                  : status),
            ]),
          ),
        );
      },
    ),
  ).then((_) => dialogOpen = false);

  void update(double p, String s) {
    progress = p;
    status = s;
    setDialogState?.call(() {});
  }

  try {
    final dir = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/mobile-ssh-update.apk');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    final req = await client.getUrl(Uri.parse(apkUrl));
    final resp = await req.close().timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) throw Exception('下载失败 HTTP ${resp.statusCode}');
    final total = resp.contentLength;
    var received = 0;
    final sink = file.openWrite();
    await for (final chunk in resp) {
      sink.add(chunk);
      received += chunk.length;
      if (total > 0) update(received / total, '正在下载更新…');
    }
    await sink.close();
    client.close();
    update(1, '下载完成，正在打开安装…');
    final r = await _installerChannel
        .invokeMethod<String>('installApk', {'path': file.path});
    if (dialogOpen && context.mounted) Navigator.pop(context);
    if (r == 'need_permission' && context.mounted) {
      snack(context, '请先允许本应用「安装未知应用」，然后回首页点「检查更新」重试');
      if (force) {
        // 强制更新：授权后回来仍可通过手动检查继续
      }
    }
  } catch (e) {
    if (dialogOpen && context.mounted) Navigator.pop(context);
    if (context.mounted) snack(context, '更新失败：$e');
  }
}

/// 首页：主机列表
class HostListScreen extends StatefulWidget {
  const HostListScreen({super.key});
  @override
  State<HostListScreen> createState() => _HostListScreenState();
}

class _HostListScreenState extends State<HostListScreen> {
  List<SSHHost> _hosts = [];

  @override
  void initState() {
    super.initState();
    _loadData();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final settings = await loadSettings();
      if (mounted && settings.autoCheckUpdate) checkForUpdate(context);
    });
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('saved_ssh_hosts');
    List<SSHHost> hosts = [];
    if (raw != null) {
      hosts = (jsonDecode(raw) as List)
          .map((e) => SSHHost.fromJson(e as Map<String, dynamic>)).toList();
    }
    if (mounted) setState(() => _hosts = hosts);
  }

  Future<void> _saveHosts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'saved_ssh_hosts', jsonEncode(_hosts.map((e) => e.toJson()).toList()));
  }

  Future<void> _editHost([SSHHost? host]) async {
    final result = await Navigator.push<SSHHost>(
      context,
      MaterialPageRoute(builder: (_) => HostEditScreen(host: host)),
    );
    if (result == null) return;
    setState(() {
      final i = _hosts.indexWhere((e) => e.id == result.id);
      if (i >= 0) { _hosts[i] = result; } else { _hosts.add(result); }
    });
    await _saveHosts();
  }

  Future<void> _deleteHost(SSHHost host) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('删除主机'),
        content: Text('确定删除「${host.name}」？保存的密码/私钥会一起删除。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(context, true),
              child: const Text('删除', style: TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    if (ok == true) {
      setState(() => _hosts.removeWhere((e) => e.id == host.id));
      await _saveHosts();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mobile SSH Pro'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: '设置',
            onPressed: () async {
              await Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const SettingsScreen()));
              _loadData(); // 设置页导入/清除主机后刷新列表
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _editHost(),
        child: const Icon(Icons.add, color: Colors.white),
      ),
      body: Column(children: [
        ListTile(
          leading: const Icon(Icons.system_update, color: kAccent),
          title: const Text('检查更新'),
          subtitle: const Text('当前版本 $kFallbackVersionName'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => checkForUpdate(context, manual: true),
        ),
        const Divider(height: 1),
        Expanded(
          child: _hosts.isEmpty
              ? const Center(
                  child: Text('还没有主机\n点右下角 + 添加服务器',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54, fontSize: 16)))
              : ListView.builder(
                  itemCount: _hosts.length,
                  itemBuilder: (_, i) {
                    final h = _hosts[i];
                    return Card(
                      color: kSurface,
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      child: ListTile(
                        leading: const Icon(Icons.dns, color: kAccent, size: 32),
                        title: Text(h.name,
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text('${h.username}@${h.host}:${h.port}'),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                            icon: const Icon(Icons.terminal, color: kGreen),
                            tooltip: 'SSH 终端',
                            onPressed: () => Navigator.push(context,
                                MaterialPageRoute(
                                    builder: (_) => TerminalScreen(host: h))),
                          ),
                          IconButton(
                            icon: const Icon(Icons.folder, color: kAccent),
                            tooltip: 'SFTP 文件',
                            onPressed: () => Navigator.push(context,
                                MaterialPageRoute(
                                    builder: (_) => SftpScreen(host: h))),
                          ),
                          PopupMenuButton<String>(
                            onSelected: (v) {
                              if (v == 'edit') _editHost(h);
                              if (v == 'delete') _deleteHost(h);
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'edit', child: Text('编辑')),
                              PopupMenuItem(value: 'delete', child: Text('删除')),
                            ],
                          ),
                        ]),
                        onTap: () => Navigator.push(context,
                            MaterialPageRoute(
                                builder: (_) => TerminalScreen(host: h))),
                      ),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

/// 添加/编辑主机
class HostEditScreen extends StatefulWidget {
  final SSHHost? host;
  const HostEditScreen({super.key, this.host});
  @override
  State<HostEditScreen> createState() => _HostEditScreenState();
}

class _HostEditScreenState extends State<HostEditScreen> {
  late final _name = TextEditingController(text: widget.host?.name ?? '');
  late final _host = TextEditingController(text: widget.host?.host ?? '');
  late final _port = TextEditingController(text: '${widget.host?.port ?? 22}');
  late final _user = TextEditingController(text: widget.host?.username ?? 'root');
  late final _password = TextEditingController(text: widget.host?.password ?? '');
  late final _key = TextEditingController(text: widget.host?.privateKey ?? '');
  bool _showPassword = false;

  @override
  void initState() {
    super.initState();
    if (widget.host == null) {
      loadSettings().then((st) {
        if (!mounted) return;
        setState(() {
          _user.text = st.defaultUsername;
          _port.text = '${st.defaultPort}';
        });
      });
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _host, _port, _user, _password, _key]) { c.dispose(); }
    super.dispose();
  }

  void _save() {
    if (_host.text.trim().isEmpty) { snack(context, '主机地址不能为空'); return; }
    if (_password.text.isEmpty && _key.text.trim().isEmpty) {
      snack(context, '密码和私钥至少填一个');
      return;
    }
    Navigator.pop(
      context,
      SSHHost(
        id: widget.host?.id ?? DateTime.now().millisecondsSinceEpoch.toString(),
        name: _name.text.trim().isEmpty ? _host.text.trim() : _name.text.trim(),
        host: _host.text.trim(),
        port: int.tryParse(_port.text.trim()) ?? 22,
        username: _user.text.trim().isEmpty ? 'root' : _user.text.trim(),
        password: _password.text,
        privateKey: _key.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.host == null ? '添加主机' : '编辑主机')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: _name,
            decoration: const InputDecoration(labelText: '名称（备注）')),
        const SizedBox(height: 12),
        TextField(controller: _host,
            decoration: const InputDecoration(labelText: '主机地址 / IP *')),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: TextField(controller: _port,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '端口'))),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: TextField(controller: _user,
              decoration: const InputDecoration(labelText: '用户名'))),
        ]),
        const SizedBox(height: 12),
        TextField(
          controller: _password,
          obscureText: !_showPassword,
          decoration: InputDecoration(
            labelText: '密码（与私钥二选一）',
            suffixIcon: IconButton(
              icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _showPassword = !_showPassword),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _key,
          maxLines: 6,
          decoration: const InputDecoration(
            labelText: '私钥（PEM，可选）',
            hintText: '-----BEGIN OPENSSH PRIVATE KEY-----',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 24),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
              backgroundColor: kGreen, padding: const EdgeInsets.symmetric(vertical: 14)),
          onPressed: _save,
          child: const Text('保存', style: TextStyle(color: Colors.white, fontSize: 16)),
        ),
      ]),
    );
  }
}

/// SSH 终端页
class TerminalScreen extends StatefulWidget {
  final SSHHost host;
  const TerminalScreen({super.key, required this.host});
  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends State<TerminalScreen> {
  final Terminal _terminal = Terminal(maxLines: 10000);
  SSHClient? _client;
  SSHSession? _session;
  bool _connected = false;
  bool _connecting = false;
  List<QuickSnippet> _snippets = [];
  int _termW = 80, _termH = 24;
  AppSettings _settings = AppSettings();
  bool _manualDisconnect = false;
  int _reconnectAttempts = 0;
  Timer? _reconnectTimer;

  @override
  void initState() {
    super.initState();
    _terminal.onOutput = (data) {
      _session?.write(Uint8List.fromList(utf8.encode(data)));
    };
    _terminal.onResize = (w, h, pw, ph) {
      _termW = w; _termH = h;
      _session?.resizeTerminal(w, h);
    };
    loadSnippets().then((s) { if (mounted) setState(() => _snippets = s); });
    loadSettings().then((st) {
      if (!mounted) return;
      setState(() => _settings = st);
      if (st.keepScreenOn) setKeepScreenOn(true);
    });
    _connect();
  }

  @override
  void dispose() {
    _reconnectTimer?.cancel();
    if (_settings.keepScreenOn) setKeepScreenOn(false);
    _session?.close();
    _client?.close();
    super.dispose();
  }

  void _scheduleReconnect() {
    if (!_settings.autoReconnect || _manualDisconnect || !mounted) return;
    if (_reconnectAttempts >= 5) {
      _terminal.write('\r\n[自动重连已达 5 次，停止重试]\r\n');
      return;
    }
    _reconnectAttempts++;
    _terminal.write('\r\n[3 秒后自动重连（第 $_reconnectAttempts/5 次）...]\r\n');
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_connected && !_manualDisconnect) _connect();
    });
  }

  Future<void> _connect() async {
    if (_connecting) return;
    setState(() => _connecting = true);
    _terminal.write('\r\n正在连接 ${widget.host.username}@${widget.host.host}:${widget.host.port} ...\r\n');
    try {
      final client = await connectSSH(widget.host);
      final session = await client.shell(
        pty: SSHPtyConfig(width: _termW, height: _termH),
      );
      _client = client;
      _session = session;
      session.stdout.cast<List<int>>().transform(utf8.decoder).listen(
          _terminal.write, onError: (_) {});
      session.stderr.cast<List<int>>().transform(utf8.decoder).listen(
          _terminal.write, onError: (_) {});
      session.done.then((_) {
        if (mounted) {
          setState(() => _connected = false);
          _terminal.write('\r\n[连接已断开]\r\n');
          _scheduleReconnect();
        }
      });
      _reconnectAttempts = 0;
      if (mounted) setState(() { _connected = true; _connecting = false; });
    } catch (e) {
      _terminal.write('\r\n连接失败: $e\r\n');
      if (mounted) setState(() { _connected = false; _connecting = false; });
      _scheduleReconnect();
    }
  }

  void _disconnect() {
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _session?.close();
    _client?.close();
    _session = null; _client = null;
    setState(() => _connected = false);
    _terminal.write('\r\n[已主动断开]\r\n');
  }

  void _send(String data) {
    _session?.write(Uint8List.fromList(utf8.encode(data)));
  }

  Future<void> _addSnippet() async {
    final titleCtl = TextEditingController();
    final cmdCtl = TextEditingController();
    var autoEnter = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('添加快捷指令'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: titleCtl,
                decoration: const InputDecoration(labelText: '名称')),
            const SizedBox(height: 8),
            TextField(controller: cmdCtl,
                decoration: const InputDecoration(labelText: '指令')),
            SwitchListTile(
              title: const Text('发送后自动回车'),
              value: autoEnter,
              onChanged: (v) => setDlg(() => autoEnter = v),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(ctx, true),
                child: const Text('添加')),
          ],
        ),
      ),
    );
    if (ok == true && cmdCtl.text.trim().isNotEmpty) {
      setState(() => _snippets.add(QuickSnippet(
            title: titleCtl.text.trim().isEmpty
                ? cmdCtl.text.trim() : titleCtl.text.trim(),
            command: cmdCtl.text.trim(),
            autoEnter: autoEnter,
          )));
      await saveSnippets(_snippets);
    }
  }

  Future<void> _deleteSnippet(QuickSnippet s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('删除快捷指令'),
        content: Text('删除「${s.title}」？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(context, true),
              child: const Text('删除', style: TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    if (ok == true) {
      setState(() => _snippets.remove(s));
      await saveSnippets(_snippets);
    }
  }

  Widget _keyBtn(String label, String data) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 34),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          side: const BorderSide(color: Colors.white24),
        ),
        onPressed: () => _send(data),
        child: Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.host.name),
        actions: [
          Icon(_connected ? Icons.circle : Icons.circle_outlined,
              color: _connected ? Colors.greenAccent : Colors.redAccent, size: 14),
          const SizedBox(width: 4),
          Text(_connecting ? '连接中' : (_connected ? '已连接' : '已断开'),
              style: const TextStyle(fontSize: 13)),
          IconButton(
            icon: const Icon(Icons.folder),
            tooltip: 'SFTP 文件',
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => SftpScreen(host: widget.host))),
          ),
          if (_connected)
            IconButton(icon: const Icon(Icons.link_off),
                tooltip: '断开', onPressed: _disconnect)
          else
            IconButton(icon: const Icon(Icons.refresh),
                tooltip: '重连',
                onPressed: _connecting
                    ? null
                    : () { _manualDisconnect = false; _reconnectAttempts = 0; _connect(); }),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: TerminalView(
            _terminal,
            autofocus: true,
            backgroundOpacity: 1,
            theme: terminalThemeOf(_settings.theme),
            textStyle: TerminalStyle(fontSize: _settings.fontSize),
          ),
        ),
        Container(
          color: kSurface,
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              _keyBtn('Esc', '\x1b'),
              _keyBtn('Tab', '\t'),
              _keyBtn('Ctrl+C', '\x03'),
              _keyBtn('Ctrl+D', '\x04'),
              _keyBtn('↑', '\x1b[A'),
              _keyBtn('↓', '\x1b[B'),
              _keyBtn('←', '\x1b[D'),
              _keyBtn('→', '\x1b[C'),
              _keyBtn('Home', '\x1b[H'),
              _keyBtn('End', '\x1b[F'),
              _keyBtn('回车', '\r'),
            ]),
          ),
        ),
        Container(
          color: kSurface,
          padding: const EdgeInsets.fromLTRB(6, 2, 6, 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              ActionChip(
                avatar: const Icon(Icons.add, size: 16),
                label: const Text('快捷指令'),
                onPressed: _addSnippet,
              ),
              const SizedBox(width: 6),
              ..._snippets.map((s) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: GestureDetector(
                      // 长按删除
                      onLongPress: () => _deleteSnippet(s),
                      child: ActionChip(
                        label: Text(s.title),
                        onPressed: () =>
                            _send(s.autoEnter ? '${s.command}\r' : s.command),
                      ),
                    ),
                  )),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// SFTP 文件管理页
class SftpScreen extends StatefulWidget {
  final SSHHost host;
  const SftpScreen({super.key, required this.host});
  @override
  State<SftpScreen> createState() => _SftpScreenState();
}

class _SftpScreenState extends State<SftpScreen> {
  SSHClient? _client;
  SftpClient? _sftp;
  String _path = '.';
  List<SftpName> _items = [];
  bool _loading = true;
  String? _error;
  bool _busy = false;

  @override
  void initState() { super.initState(); _init(); }

  @override
  void dispose() { _client?.close(); super.dispose(); }

  Future<void> _init() async {
    setState(() { _loading = true; _error = null; });
    try {
      _client = await connectSSH(widget.host);
      _sftp = await _client!.sftp();
      _path = await _sftp!.absolute('.');
      await _refresh();
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = '连接失败: $e'; });
    }
  }

  String _join(String dir, String name) =>
      dir.endsWith('/') ? '$dir$name' : '$dir/$name';

  Future<void> _refresh() async {
    if (_sftp == null) return;
    setState(() => _loading = true);
    try {
      final items = await _sftp!.listdir(_path);
      items.removeWhere((e) => e.filename == '.' || e.filename == '..');
      items.sort((a, b) {
        final ad = a.attr.isDirectory, bd = b.attr.isDirectory;
        if (ad != bd) return ad ? -1 : 1;
        return a.filename.toLowerCase().compareTo(b.filename.toLowerCase());
      });
      if (mounted) setState(() { _items = items; _loading = false; _error = null; });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = '读取目录失败: $e'; });
    }
  }

  void _enter(SftpName item) {
    setState(() => _path = _join(_path, item.filename));
    _refresh();
  }

  void _up() {
    if (_path == '/' || _path.isEmpty) return;
    final i = _path.lastIndexOf('/');
    setState(() => _path = i <= 0 ? '/' : _path.substring(0, i));
    _refresh();
  }

  Future<Directory> _downloadDir() async {
    // 优先手机 Download 目录，写不了就退回应用外部目录
    final dl = Directory('/storage/emulated/0/Download');
    try {
      if (await dl.exists()) {
        final probe = File('${dl.path}/.ssh_pro_probe');
        await probe.writeAsString('');
        await probe.delete();
        return dl;
      }
    } catch (_) {}
    final ext = await getExternalStorageDirectory();
    if (ext != null) return ext;
    return getApplicationDocumentsDirectory();
  }

  Future<void> _download(SftpName item) async {
    if (_busy || _sftp == null) return;
    setState(() => _busy = true);
    snack(context, '正在下载 ${item.filename} ...');
    try {
      final dir = await _downloadDir();
      final local = File('${dir.path}/${item.filename}');
      final remote = await _sftp!.open(_join(_path, item.filename),
          mode: SftpFileOpenMode.read);
      final sink = local.openWrite();
      await for (final chunk in remote.read()) { sink.add(chunk); }
      await sink.close();
      await remote.close();
      if (mounted) snack(context, '已下载到: ${local.path}');
    } catch (e) {
      if (mounted) snack(context, '下载失败: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _upload() async {
    if (_busy || _sftp == null) return;
    final picked = await FilePicker.platform.pickFiles();
    if (picked == null || picked.files.single.path == null) return;
    final localPath = picked.files.single.path!;
    final name = picked.files.single.name;
    setState(() => _busy = true);
    if (mounted) snack(context, '正在上传 $name ...');
    try {
      final bytes = await File(localPath).readAsBytes();
      final remote = await _sftp!.open(_join(_path, name),
          mode: SftpFileOpenMode.write |
              SftpFileOpenMode.create |
              SftpFileOpenMode.truncate);
      await remote.writeBytes(bytes);
      await remote.close();
      if (mounted) snack(context, '上传完成: $name');
      await _refresh();
    } catch (e) {
      if (mounted) snack(context, '上传失败: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(SftpName item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('删除远程文件'),
        content: Text('确定删除服务器上的「${item.filename}」？此操作不可恢复。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(context, true),
              child: const Text('删除', style: TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    if (ok != true || _sftp == null) return;
    try {
      if (item.attr.isDirectory) {
        await _sftp!.rmdir(_join(_path, item.filename));
      } else {
        await _sftp!.remove(_join(_path, item.filename));
      }
      if (mounted) snack(context, '已删除 ${item.filename}');
      await _refresh();
    } catch (e) {
      if (mounted) snack(context, '删除失败: $e（目录需为空才能删）');
    }
  }

  void _fileActions(SftpName item) {
    showModalBottomSheet(
      context: context,
      backgroundColor: kSurface,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(item.filename),
              subtitle: Text(item.attr.isDirectory
                  ? '目录' : fmtSize(item.attr.size))),
          if (!item.attr.isDirectory)
            ListTile(
              leading: const Icon(Icons.download, color: kAccent),
              title: const Text('下载到手机'),
              onTap: () { Navigator.pop(context); _download(item); },
            ),
          ListTile(
            leading: const Icon(Icons.delete, color: Colors.redAccent),
            title: const Text('删除'),
            onTap: () { Navigator.pop(context); _delete(item); },
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('SFTP · ${widget.host.name}'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh),
              tooltip: '刷新', onPressed: _sftp == null ? _init : _refresh),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _busy ? null : _upload,
        tooltip: '上传文件',
        child: _busy
            ? const SizedBox(width: 22, height: 22,
                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
            : const Icon(Icons.upload_file, color: Colors.white),
      ),
      body: Column(children: [
        Container(
          color: kSurface,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(children: [
            IconButton(icon: const Icon(Icons.arrow_upward),
                tooltip: '上级目录', onPressed: _up),
            Expanded(child: Text(_path,
                style: const TextStyle(fontSize: 13, color: kAccent),
                overflow: TextOverflow.ellipsis)),
          ]),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton(onPressed: _init, child: const Text('重试')),
                      ])))
                  : _items.isEmpty
                      ? const Center(child: Text('空目录',
                          style: TextStyle(color: Colors.white54)))
                      : ListView.builder(
                          itemCount: _items.length,
                          itemBuilder: (_, i) {
                            final item = _items[i];
                            final isDir = item.attr.isDirectory;
                            return ListTile(
                              leading: Icon(
                                isDir ? Icons.folder : Icons.insert_drive_file,
                                color: isDir ? kAccent : Colors.white54,
                              ),
                              title: Text(item.filename),
                              subtitle: isDir ? null : Text(fmtSize(item.attr.size)),
                              trailing: isDir
                                  ? const Icon(Icons.chevron_right)
                                  : IconButton(
                                      icon: const Icon(Icons.download),
                                      onPressed: () => _download(item)),
                              onTap: () =>
                                  isDir ? _enter(item) : _fileActions(item),
                              onLongPress: () => _fileActions(item),
                            );
                          },
                        ),
        ),
      ]),
    );
  }
}

/// 设置页
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppSettings _st = AppSettings();
  String _versionName = kFallbackVersionName;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    loadSettings().then((st) {
      if (mounted) setState(() { _st = st; _loaded = true; });
    });
    currentAppVersion().then((v) {
      if (mounted) setState(() => _versionName = v.name);
    });
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(title,
            style: const TextStyle(
                color: kAccent, fontSize: 13, fontWeight: FontWeight.bold)),
      );

  Future<void> _toggleBiometric(bool v) async {
    if (v) {
      final auth = LocalAuthentication();
      try {
        if (!await auth.isDeviceSupported()) {
          if (mounted) snack(context, '此设备不支持生物识别/锁屏密码');
          return;
        }
        final ok = await auth.authenticate(
          localizedReason: '验证身份以开启指纹解锁',
          options: const AuthenticationOptions(stickyAuth: true, biometricOnly: false),
        );
        if (!ok) return;
      } on PlatformException catch (e) {
        if (mounted) snack(context, '开启失败: ${e.message}');
        return;
      }
    }
    await saveSetting('biometric_lock_enabled', v);
    if (mounted) setState(() => _st.biometric = v);
  }

  Future<String?> _inputDialog(String title, String initial,
      {bool number = false}) async {
    final ctl = TextEditingController(text: initial);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: number ? TextInputType.number : TextInputType.text,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确定')),
        ],
      ),
    );
    return ok == true ? ctl.text.trim() : null;
  }

  Future<void> _exportHosts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('saved_ssh_hosts');
    final hosts = raw == null ? [] : jsonDecode(raw) as List;
    if (hosts.isEmpty) {
      if (mounted) snack(context, '还没有保存的主机，无可导出');
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导出主机配置'),
        content: const Text(
            '导出的 JSON 文件包含服务器密码和私钥明文，请妥善保管，不要发给任何人。确定导出？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kGreen),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('导出', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final dir = await downloadDir();
      final file = File('${dir.path}/mobile-ssh-hosts.json');
      await file.writeAsString(
          const JsonEncoder.withIndent('  ').convert({'hosts': hosts}));
      if (mounted) snack(context, '已导出 ${hosts.length} 台主机到: ${file.path}');
    } catch (e) {
      if (mounted) snack(context, '导出失败: $e');
    }
  }

  Future<void> _importHosts() async {
    final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['json']);
    if (picked == null || picked.files.single.path == null) return;
    try {
      final text = await File(picked.files.single.path!).readAsString();
      final decoded = jsonDecode(text);
      final List list = decoded is Map ? (decoded['hosts'] as List? ?? []) : decoded as List;
      final incoming = list
          .map((e) => SSHHost.fromJson(e as Map<String, dynamic>))
          .where((h) => h.host.isNotEmpty)
          .toList();
      if (incoming.isEmpty) {
        if (mounted) snack(context, '文件里没有可导入的主机');
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('saved_ssh_hosts');
      final existing = raw == null
          ? <SSHHost>[]
          : (jsonDecode(raw) as List)
              .map((e) => SSHHost.fromJson(e as Map<String, dynamic>))
              .toList();
      var added = 0, skipped = 0;
      for (final h in incoming) {
        final dup = existing.any((e) =>
            e.host == h.host && e.port == h.port && e.username == h.username);
        if (dup) { skipped++; continue; }
        h.id = '${DateTime.now().millisecondsSinceEpoch}_$added';
        existing.add(h);
        added++;
      }
      await prefs.setString('saved_ssh_hosts',
          jsonEncode(existing.map((e) => e.toJson()).toList()));
      if (mounted) {
        snack(context, '导入完成：新增 $added 台，跳过重复 $skipped 台');
      }
    } catch (e) {
      if (mounted) snack(context, '导入失败，文件格式不对: $e');
    }
  }

  Future<void> _clearHosts() async {
    final ok1 = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清除全部主机'),
        content: const Text('将删除所有保存的主机、密码和私钥，此操作不可恢复。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('继续', style: TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    if (ok1 != true || !mounted) return;
    final ok2 = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('再次确认'),
        content: const Text('真的要清除全部主机数据吗？建议先导出备份。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认清除', style: TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    if (ok2 != true) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('saved_ssh_hosts');
    if (mounted) snack(context, '已清除全部主机数据');
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return Scaffold(
        appBar: AppBar(title: const Text('设置')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(children: [
        _section('安全'),
        SwitchListTile(
          secondary: const Icon(Icons.fingerprint, color: kAccent),
          title: const Text('指纹/面容解锁'),
          subtitle: const Text('开启后启动 App 需验证身份'),
          value: _st.biometric,
          onChanged: _toggleBiometric,
        ),
        _section('终端'),
        ListTile(
          leading: const Icon(Icons.text_fields, color: kAccent),
          title: const Text('终端字体大小'),
          subtitle: Text('当前 ${_st.fontSize.toStringAsFixed(0)}，进终端页生效'),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            const Text('10', style: TextStyle(color: Colors.white54)),
            Expanded(
              child: Slider(
                value: _st.fontSize,
                min: 10, max: 20, divisions: 10,
                label: _st.fontSize.toStringAsFixed(0),
                onChanged: (v) => setState(() => _st.fontSize = v),
                onChangeEnd: (v) => saveSetting('term_font_size', v),
              ),
            ),
            const Text('20', style: TextStyle(color: Colors.white54)),
          ]),
        ),
        const ListTile(
          leading: Icon(Icons.palette, color: kAccent),
          title: Text('终端配色主题'),
        ),
        for (final t in const [
          ('dark_blue', '深色蓝', Color(0xFF0D1117), Color(0xFFC9D1D9)),
          ('black', '纯黑', Colors.black, Colors.white),
          ('green', '护眼绿', Color(0xFF0A1A10), Color(0xFF7EE787)),
        ])
          RadioListTile<String>(
            value: t.$1,
            groupValue: _st.theme,
            onChanged: (v) {
              if (v == null) return;
              setState(() => _st.theme = v);
              saveSetting('term_theme', v);
            },
            title: Row(children: [
              Container(
                width: 44, height: 26,
                decoration: BoxDecoration(
                  color: t.$3,
                  border: Border.all(color: Colors.white24),
                  borderRadius: BorderRadius.circular(4),
                ),
                alignment: Alignment.center,
                child: Text('Aa', style: TextStyle(color: t.$4, fontSize: 13)),
              ),
              const SizedBox(width: 12),
              Text(t.$2),
            ]),
          ),
        _section('连接'),
        ListTile(
          leading: const Icon(Icons.timer, color: kAccent),
          title: const Text('连接超时'),
          subtitle: Text('当前 ${_st.timeout} 秒，连接服务器时生效'),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Wrap(spacing: 8, children: [
            for (final sec in [5, 10, 15, 30])
              ChoiceChip(
                label: Text('$sec 秒'),
                selected: _st.timeout == sec,
                onSelected: (_) {
                  setState(() => _st.timeout = sec);
                  saveSetting('connect_timeout', sec);
                },
              ),
          ]),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.light_mode, color: kAccent),
          title: const Text('终端保持屏幕常亮'),
          subtitle: const Text('在终端页时屏幕不熄灭'),
          value: _st.keepScreenOn,
          onChanged: (v) {
            setState(() => _st.keepScreenOn = v);
            saveSetting('keep_screen_on', v);
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.autorenew, color: kAccent),
          title: const Text('断线自动重连'),
          subtitle: const Text('终端断开后每 3 秒重试，最多 5 次'),
          value: _st.autoReconnect,
          onChanged: (v) {
            setState(() => _st.autoReconnect = v);
            saveSetting('auto_reconnect', v);
          },
        ),
        _section('新主机默认值'),
        ListTile(
          leading: const Icon(Icons.person, color: kAccent),
          title: const Text('默认用户名'),
          subtitle: Text(_st.defaultUsername),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final v = await _inputDialog('默认用户名', _st.defaultUsername);
            if (v != null && v.isNotEmpty) {
              setState(() => _st.defaultUsername = v);
              saveSetting('default_username', v);
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.numbers, color: kAccent),
          title: const Text('默认端口'),
          subtitle: Text('${_st.defaultPort}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final ctx = context;
            final v = await _inputDialog('默认端口', '${_st.defaultPort}',
                number: true);
            if (!mounted) return;
            final port = int.tryParse(v ?? '');
            if (port != null && port > 0 && port <= 65535) {
              setState(() => _st.defaultPort = port);
              saveSetting('default_port', port);
            } else if (v != null) {
              snack(ctx, '端口需为 1-65535');
            }
          },
        ),
        _section('快捷指令'),
        ListTile(
          leading: const Icon(Icons.bolt, color: kAccent),
          title: const Text('快捷指令管理'),
          subtitle: const Text('增删终端页的快捷指令'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const SnippetManageScreen())),
        ),
        _section('更新'),
        SwitchListTile(
          secondary: const Icon(Icons.update, color: kAccent),
          title: const Text('启动自动检查更新'),
          subtitle: const Text('关闭后启动不检查，手动检查仍可用'),
          value: _st.autoCheckUpdate,
          onChanged: (v) {
            setState(() => _st.autoCheckUpdate = v);
            saveSetting('auto_check_update', v);
          },
        ),
        ListTile(
          leading: const Icon(Icons.system_update, color: kAccent),
          title: const Text('检查更新'),
          subtitle: Text('当前版本 $_versionName'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => checkForUpdate(context, manual: true),
        ),
        _section('数据'),
        ListTile(
          leading: const Icon(Icons.upload_file, color: kAccent),
          title: const Text('导出主机配置'),
          subtitle: const Text('保存为 JSON 到下载目录（含密码私钥）'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _exportHosts,
        ),
        ListTile(
          leading: const Icon(Icons.file_download, color: kAccent),
          title: const Text('导入主机配置'),
          subtitle: const Text('选 JSON 文件合并导入，重复自动跳过'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _importHosts,
        ),
        ListTile(
          leading: const Icon(Icons.delete_forever, color: Colors.redAccent),
          title: const Text('清除全部主机数据',
              style: TextStyle(color: Colors.redAccent)),
          subtitle: const Text('删除所有主机、密码和私钥'),
          onTap: _clearHosts,
        ),
        _section('关于'),
        ListTile(
          leading: const Icon(Icons.terminal, color: kAccent),
          title: const Text('Mobile SSH Pro'),
          subtitle: Text('版本 $_versionName\n更新源 weshoes.cn/app/mobile-ssh'),
          isThreeLine: true,
        ),
        const SizedBox(height: 24),
      ]),
    );
  }
}

/// 快捷指令管理页
class SnippetManageScreen extends StatefulWidget {
  const SnippetManageScreen({super.key});
  @override
  State<SnippetManageScreen> createState() => _SnippetManageScreenState();
}

class _SnippetManageScreenState extends State<SnippetManageScreen> {
  List<QuickSnippet> _snippets = [];

  @override
  void initState() {
    super.initState();
    loadSnippets().then((s) { if (mounted) setState(() => _snippets = s); });
  }

  Future<void> _edit([QuickSnippet? existing]) async {
    final titleCtl = TextEditingController(text: existing?.title ?? '');
    final cmdCtl = TextEditingController(text: existing?.command ?? '');
    var autoEnter = existing?.autoEnter ?? true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(existing == null ? '添加快捷指令' : '编辑快捷指令'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: titleCtl,
                decoration: const InputDecoration(labelText: '名称')),
            const SizedBox(height: 8),
            TextField(controller: cmdCtl,
                decoration: const InputDecoration(labelText: '指令')),
            SwitchListTile(
              title: const Text('发送后自动回车'),
              value: autoEnter,
              onChanged: (v) => setDlg(() => autoEnter = v),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(ctx, true),
                child: const Text('保存')),
          ],
        ),
      ),
    );
    if (ok != true || cmdCtl.text.trim().isEmpty) return;
    setState(() {
      final item = QuickSnippet(
        title: titleCtl.text.trim().isEmpty
            ? cmdCtl.text.trim() : titleCtl.text.trim(),
        command: cmdCtl.text.trim(),
        autoEnter: autoEnter,
      );
      if (existing == null) {
        _snippets.add(item);
      } else {
        _snippets[_snippets.indexOf(existing)] = item;
      }
    });
    await saveSnippets(_snippets);
  }

  Future<void> _delete(QuickSnippet s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除快捷指令'),
        content: Text('删除「${s.title}」？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除', style: TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    if (ok == true) {
      setState(() => _snippets.remove(s));
      await saveSnippets(_snippets);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('快捷指令管理')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(),
        child: const Icon(Icons.add, color: Colors.white),
      ),
      body: _snippets.isEmpty
          ? const Center(child: Text('还没有快捷指令\n点右下角 + 添加',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white54)))
          : ListView.builder(
              itemCount: _snippets.length,
              itemBuilder: (_, i) {
                final s = _snippets[i];
                return ListTile(
                  leading: const Icon(Icons.bolt, color: kAccent),
                  title: Text(s.title),
                  subtitle: Text(s.autoEnter ? '${s.command} ⏎' : s.command),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(icon: const Icon(Icons.edit),
                        onPressed: () => _edit(s)),
                    IconButton(
                        icon: const Icon(Icons.delete, color: Colors.redAccent),
                        onPressed: () => _delete(s)),
                  ]),
                  onTap: () => _edit(s),
                );
              },
            ),
    );
  }
}
