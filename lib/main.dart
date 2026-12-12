import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dartssh2/dartssh2.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pinenacl/ed25519.dart' as ed25519;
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
  String group; // 分组名，空=未分组
  bool favorite;
  int lastConnectedAt; // 毫秒时间戳，0=从未连接
  String proxyType; // none / socks5 / http
  String proxyHost, proxyUser, proxyPass;
  int proxyPort;
  String keyId; // 密钥库中选中的密钥 id，空=手动粘贴私钥/密码
  String hostKeyType, hostKeyFingerprint; // 已信任的主机密钥指纹
  SSHHost({
    required this.id, required this.name, required this.host,
    this.port = 22, this.username = 'root',
    this.password = '', this.privateKey = '',
    this.group = '', this.favorite = false, this.lastConnectedAt = 0,
    this.proxyType = 'none', this.proxyHost = '', this.proxyPort = 1080,
    this.proxyUser = '', this.proxyPass = '',
    this.keyId = '', this.hostKeyType = '', this.hostKeyFingerprint = '',
  });
  Map<String, dynamic> toJson() => {
        'id': id, 'name': name, 'host': host, 'port': port,
        'username': username, 'password': password, 'privateKey': privateKey,
        'group': group, 'favorite': favorite,
        'lastConnectedAt': lastConnectedAt,
        'proxyType': proxyType, 'proxyHost': proxyHost,
        'proxyPort': proxyPort, 'proxyUser': proxyUser,
        'proxyPass': proxyPass, 'keyId': keyId,
        'hostKeyType': hostKeyType,
        'hostKeyFingerprint': hostKeyFingerprint,
      };
  factory SSHHost.fromJson(Map<String, dynamic> j) => SSHHost(
        id: j['id'] ?? '', name: j['name'] ?? '', host: j['host'] ?? '',
        port: (j['port'] as num?)?.toInt() ?? 22,
        username: j['username'] ?? 'root',
        password: j['password'] ?? '', privateKey: j['privateKey'] ?? '',
        // v1.3 新增字段，旧数据没有时用默认值，兼容迁移不丢主机
        group: j['group'] ?? '',
        favorite: j['favorite'] ?? false,
        lastConnectedAt: (j['lastConnectedAt'] as num?)?.toInt() ?? 0,
        proxyType: j['proxyType'] ?? 'none',
        proxyHost: j['proxyHost'] ?? '',
        proxyPort: (j['proxyPort'] as num?)?.toInt() ?? 1080,
        proxyUser: j['proxyUser'] ?? '',
        proxyPass: j['proxyPass'] ?? '',
        keyId: j['keyId'] ?? '',
        hostKeyType: j['hostKeyType'] ?? '',
        hostKeyFingerprint: j['hostKeyFingerprint'] ?? '',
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

/// 密钥库中的一把密钥
class VaultKey {
  String id, name, type, privateKeyPem, publicKey;
  int createdAt;
  VaultKey({
    required this.id, required this.name, required this.type,
    required this.privateKeyPem, required this.publicKey,
    required this.createdAt,
  });
  Map<String, dynamic> toJson() => {
        'id': id, 'name': name, 'type': type,
        'privateKeyPem': privateKeyPem, 'publicKey': publicKey,
        'createdAt': createdAt,
      };
  factory VaultKey.fromJson(Map<String, dynamic> j) => VaultKey(
        id: j['id'] ?? '', name: j['name'] ?? '', type: j['type'] ?? '',
        privateKeyPem: j['privateKeyPem'] ?? '',
        publicKey: j['publicKey'] ?? '',
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
      );
}

Future<List<VaultKey>> loadVaultKeys() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString('ssh_key_vault');
  if (raw == null) return [];
  return (jsonDecode(raw) as List)
      .map((e) => VaultKey.fromJson(e as Map<String, dynamic>)).toList();
}

Future<void> saveVaultKeys(List<VaultKey> keys) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
      'ssh_key_vault', jsonEncode(keys.map((e) => e.toJson()).toList()));
}

/// 由私钥 PEM 推导 OpenSSH 格式公钥行（可贴到服务器 authorized_keys）
String publicKeyLineFromPem(String pem, String comment) {
  final pairs = SSHKeyPair.fromPem(pem.trim());
  if (pairs.isEmpty) throw const FormatException('私钥里没有可用密钥');
  final pair = pairs.first;
  final blob = pair.toPublicKey().encode();
  return '${pair.name} ${base64Encode(blob)} $comment';
}

String keyTypeFromPem(String pem) {
  final pairs = SSHKeyPair.fromPem(pem.trim());
  if (pairs.isEmpty) throw const FormatException('私钥里没有可用密钥');
  return pairs.first.name;
}

/// 生成 Ed25519 密钥对，返回 (私钥PEM, 公钥行)
({String pem, String publicKey}) generateEd25519(String comment) {
  final signing = ed25519.SigningKey.generate();
  final pub = signing.verifyKey.asTypedList;
  final priv = signing.asTypedList; // 64 字节：seed + 公钥
  final pair = OpenSSHEd25519KeyPair(pub, priv, comment);
  final pem = pair.toPem();
  return (pem: pem, publicKey: publicKeyLineFromPem(pem, comment));
}

/// 把主机对象的字段变更（指纹/最近连接）写回本地保存列表
Future<void> persistHost(SSHHost h) async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString('saved_ssh_hosts');
  if (raw == null) return;
  final hosts = (jsonDecode(raw) as List)
      .map((e) => SSHHost.fromJson(e as Map<String, dynamic>)).toList();
  final i = hosts.indexWhere((e) => e.id == h.id);
  if (i < 0) return;
  hosts[i] = h;
  await prefs.setString(
      'saved_ssh_hosts', jsonEncode(hosts.map((e) => e.toJson()).toList()));
}

String _fpHex(Uint8List fp) =>
    fp.map((b) => b.toRadixString(16).padLeft(2, '0')).join(':');

/// 主机指纹校验：首次确认并保存，变化时警告（防中间人）
Future<bool> verifyHostKey(
    BuildContext? context, SSHHost h, String type, Uint8List fingerprint) async {
  final fp = _fpHex(fingerprint);
  if (h.hostKeyFingerprint == fp) return true;
  if (context == null || !context.mounted) return false;
  final first = h.hostKeyFingerprint.isEmpty;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text(first ? '首次连接，确认服务器指纹' : '⚠️ 服务器指纹已变化',
          style: TextStyle(color: first ? null : Colors.redAccent)),
      content: SingleChildScrollView(
        child: Text(first
            ? '服务器 ${h.host}:${h.port} 的主机密钥指纹（$type，MD5）：\n\n$fp\n\n'
                '请核对与服务器上的一致（服务器执行 ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub 可查看）。'
                '确认无误后将保存，以后变化会警告。'
            : '服务器 ${h.host}:${h.port} 的主机密钥指纹与上次保存的不一致！\n\n'
                '原来（${h.hostKeyType}）：\n${h.hostKeyFingerprint}\n\n'
                '现在（$type）：\n$fp\n\n'
                '可能是服务器重装/换了密钥，也可能是中间人攻击。不确定请先断开核实。'),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('断开')),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
              backgroundColor: first ? kGreen : Colors.redAccent),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(first ? '信任并保存' : '继续连接并更新指纹',
              style: const TextStyle(color: Colors.white)),
        ),
      ],
    ),
  );
  if (ok == true) {
    h.hostKeyType = type;
    h.hostKeyFingerprint = fp;
    await persistHost(h);
    return true;
  }
  return false;
}

/// 代理握手期间缓冲数据的 socket 包装（实现 dartssh2 的 SSHSocket）
class _ProxySocket implements SSHSocket {
  final Socket _socket;
  final _out = StreamController<Uint8List>();
  final _sinkCtrl = StreamController<List<int>>();
  final List<int> _buf = [];
  Completer<void>? _waiter;
  bool _handshaking = true;
  bool _closed = false;

  _ProxySocket(this._socket) {
    _socket.listen((data) {
      if (_handshaking) {
        _buf.addAll(data);
        _waiter?.complete();
        _waiter = null;
      } else {
        _out.add(data);
      }
    }, onError: (Object e) {
      if (!_out.isClosed) _out.addError(e);
      _waiter?.completeError(e);
      _waiter = null;
    }, onDone: () {
      _closed = true;
      if (!_out.isClosed) _out.close();
      _waiter?.complete();
      _waiter = null;
    });
    _sinkCtrl.stream.listen((d) => _socket.add(d),
        onDone: () => _socket.close());
  }

  Future<void> _waitData(Duration timeout) async {
    if (_buf.isNotEmpty || _closed) return;
    _waiter = Completer<void>();
    await _waiter!.future.timeout(timeout,
        onTimeout: () => throw TimeoutException('代理响应超时'));
  }

  Future<Uint8List> readExact(int n, Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (_buf.length < n) {
      if (_closed) throw const SocketException('代理连接被关闭');
      final remain = deadline.difference(DateTime.now());
      if (remain.isNegative) throw TimeoutException('代理响应超时');
      _waiter = Completer<void>();
      await _waiter!.future.timeout(remain,
          onTimeout: () => throw TimeoutException('代理响应超时'));
    }
    final out = Uint8List.fromList(_buf.sublist(0, n));
    _buf.removeRange(0, n);
    return out;
  }

  /// 读到分隔符为止（HTTP 响应头），返回含分隔符的字节
  Future<Uint8List> readUntil(List<int> sep, Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      for (var i = 0; i + sep.length <= _buf.length; i++) {
        var match = true;
        for (var j = 0; j < sep.length; j++) {
          if (_buf[i + j] != sep[j]) { match = false; break; }
        }
        if (match) {
          final out = Uint8List.fromList(_buf.sublist(0, i + sep.length));
          _buf.removeRange(0, i + sep.length);
          return out;
        }
      }
      if (_closed) throw const SocketException('代理连接被关闭');
      if (_buf.length > 65536) throw const SocketException('代理响应异常');
      final remain = deadline.difference(DateTime.now());
      if (remain.isNegative) throw TimeoutException('代理响应超时');
      await _waitData(remain);
    }
  }

  void finishHandshake() {
    _handshaking = false;
    if (_buf.isNotEmpty) {
      _out.add(Uint8List.fromList(_buf));
      _buf.clear();
    }
  }

  @override
  Stream<Uint8List> get stream => _out.stream;
  @override
  StreamSink<List<int>> get sink => _sinkCtrl.sink;
  @override
  Future<void> get done => _socket.done;
  @override
  Future<void> close() async {
    await _sinkCtrl.close();
    await _socket.close();
  }
  @override
  void destroy() => _socket.destroy();
}

/// 经 SOCKS5 / HTTP 代理连接目标主机
Future<SSHSocket> connectViaProxy(SSHHost h, Duration timeout) async {
  final label =
      '${h.proxyType == 'socks5' ? 'SOCKS5' : 'HTTP'} 代理 ${h.proxyHost}:${h.proxyPort}';
  Socket raw;
  try {
    raw = await Socket.connect(h.proxyHost, h.proxyPort, timeout: timeout);
  } catch (e) {
    throw Exception('代理连接失败（$label）：$e\n请检查代理地址、端口和代理软件是否运行');
  }
  final sock = _ProxySocket(raw);
  try {
    if (h.proxyType == 'socks5') {
      await _socks5Handshake(sock, h, timeout);
    } else {
      await _httpConnectHandshake(sock, h, timeout);
    }
  } catch (e) {
    sock.destroy();
    if (e is Exception && e.toString().contains('代理')) rethrow;
    throw Exception('代理连接失败（$label）：$e\n请检查代理设置');
  }
  sock.finishHandshake();
  return sock;
}

Future<void> _socks5Handshake(_ProxySocket s, SSHHost h, Duration timeout) async {
  final hasAuth = h.proxyUser.isNotEmpty;
  s._socket.add([5, hasAuth ? 2 : 1, 0, if (hasAuth) 2]);
  final greet = await s.readExact(2, timeout);
  if (greet[0] != 5) throw Exception('代理不是 SOCKS5 协议');
  if (greet[1] == 0xFF) throw Exception('代理拒绝了所有认证方式');
  if (greet[1] == 2) {
    if (!hasAuth) throw Exception('代理需要用户名密码，请在主机设置里填代理账号');
    final u = utf8.encode(h.proxyUser);
    final pw = utf8.encode(h.proxyPass);
    s._socket.add([1, u.length, ...u, pw.length, ...pw]);
    final auth = await s.readExact(2, timeout);
    if (auth[1] != 0) throw Exception('代理用户名或密码错误');
  } else if (greet[1] != 0) {
    throw Exception('代理认证方式不支持（${greet[1]}）');
  }
  // CONNECT 请求：域名交给代理解析（海外服务器更稳）
  final addr = InternetAddress.tryParse(h.host);
  final req = <int>[5, 1, 0];
  if (addr != null && addr.type == InternetAddressType.IPv4) {
    req.addAll([1, ...addr.rawAddress]);
  } else if (addr != null && addr.type == InternetAddressType.IPv6) {
    req.addAll([4, ...addr.rawAddress]);
  } else {
    final d = utf8.encode(h.host);
    req.addAll([3, d.length, ...d]);
  }
  req.addAll([(h.port >> 8) & 0xFF, h.port & 0xFF]);
  s._socket.add(req);
  final head = await s.readExact(4, timeout);
  if (head[1] != 0) {
    const reasons = {
      1: '代理内部错误', 2: '代理规则不允许连接', 3: '网络不可达',
      4: '目标主机不可达', 5: '目标拒绝连接', 6: '连接超时',
      7: '代理不支持该命令', 8: '地址类型不支持',
    };
    throw Exception('代理连接目标失败：${reasons[head[1]] ?? '错误码 ${head[1]}'}');
  }
  // 跳过绑定地址+端口
  final atyp = head[3];
  if (atyp == 1) {
    await s.readExact(4 + 2, timeout);
  } else if (atyp == 4) {
    await s.readExact(16 + 2, timeout);
  } else if (atyp == 3) {
    final len = (await s.readExact(1, timeout))[0];
    await s.readExact(len + 2, timeout);
  }
}

Future<void> _httpConnectHandshake(
    _ProxySocket s, SSHHost h, Duration timeout) async {
  final target = '${h.host}:${h.port}';
  final buf = StringBuffer()
    ..write('CONNECT $target HTTP/1.1\r\n')
    ..write('Host: $target\r\n')
    ..write('Proxy-Connection: Keep-Alive\r\n');
  if (h.proxyUser.isNotEmpty) {
    final cred = base64Encode(utf8.encode('${h.proxyUser}:${h.proxyPass}'));
    buf.write('Proxy-Authorization: Basic $cred\r\n');
  }
  buf.write('\r\n');
  s._socket.add(utf8.encode(buf.toString()));
  final resp = await s.readUntil(utf8.encode('\r\n\r\n'), timeout);
  final firstLine = utf8.decode(resp).split('\r\n').first;
  final m = RegExp(r'HTTP/\d\.\d (\d+)').firstMatch(firstLine);
  final code = int.tryParse(m?.group(1) ?? '') ?? 0;
  if (code != 200) {
    throw Exception('代理连接目标失败：HTTP $code'
        '${code == 407 ? '（代理需要认证或账号密码错误）' : ''}');
  }
}

/// 建立 SSH 连接（密码/私钥，可走代理，含主机指纹校验）
Future<SSHClient> connectSSH(SSHHost h, {BuildContext? context}) async {
  final prefs = await SharedPreferences.getInstance();
  final timeoutSec = prefs.getInt('connect_timeout') ?? 15;
  final timeout = Duration(seconds: timeoutSec);
  final SSHSocket socket;
  if (h.proxyType != 'none' && h.proxyHost.trim().isNotEmpty) {
    socket = await connectViaProxy(h, timeout);
  } else {
    socket = await SSHSocket.connect(h.host, h.port, timeout: timeout);
  }
  List<SSHKeyPair>? identities;
  var pem = h.privateKey.trim();
  if (h.keyId.isNotEmpty) {
    final keys = await loadVaultKeys();
    final found = keys.where((k) => k.id == h.keyId).toList();
    if (found.isEmpty) {
      socket.destroy();
      throw Exception('主机选用的密钥已被删除，请编辑主机重新选择密钥或填密码');
    }
    pem = found.first.privateKeyPem.trim();
  }
  if (pem.isNotEmpty) {
    try {
      identities = SSHKeyPair.fromPem(pem);
    } catch (e) {
      socket.destroy();
      throw Exception('私钥解析失败：$e');
    }
  }
  final client = SSHClient(
    socket,
    username: h.username,
    identities: identities,
    onPasswordRequest: () => h.password.isEmpty ? null : h.password,
    onVerifyHostKey: (type, fingerprint) =>
        verifyHostKey(context, h, type, fingerprint),
  );
  try {
    await client.authenticated;
  } catch (e) {
    client.close();
    rethrow;
  }
  h.lastConnectedAt = DateTime.now().millisecondsSinceEpoch;
  unawaited(persistHost(h));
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
const kFallbackVersionCode = 4;
const kFallbackVersionName = '1.3.0';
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
  String _query = '';
  String _filter = '全部'; // 全部 / 收藏 / 分组名 / 未分组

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

  List<String> get _groups {
    final g = _hosts.map((h) => h.group).where((e) => e.isNotEmpty).toSet().toList()
      ..sort();
    return g;
  }

  List<SSHHost> get _visible {
    final q = _query.trim().toLowerCase();
    final list = _hosts.where((h) {
      if (_filter == '收藏' && !h.favorite) return false;
      if (_filter == '未分组' && h.group.isNotEmpty) return false;
      if (_filter != '全部' && _filter != '收藏' && _filter != '未分组' &&
          h.group != _filter) {
        return false;
      }
      if (q.isEmpty) return true;
      return h.name.toLowerCase().contains(q) ||
          h.host.toLowerCase().contains(q) ||
          h.username.toLowerCase().contains(q) ||
          h.group.toLowerCase().contains(q);
    }).toList();
    // 收藏优先，其次最近连接，其次名称
    list.sort((a, b) {
      if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
      if (a.lastConnectedAt != b.lastConnectedAt) {
        return b.lastConnectedAt.compareTo(a.lastConnectedAt);
      }
      return a.name.compareTo(b.name);
    });
    return list;
  }

  Future<void> _editHost([SSHHost? host]) async {
    final result = await Navigator.push<SSHHost>(
      context,
      MaterialPageRoute(
          builder: (_) => HostEditScreen(host: host, groups: _groups)),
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

  String _lastText(SSHHost h) {
    if (h.lastConnectedAt == 0) return '';
    final d = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(h.lastConnectedAt));
    if (d.inMinutes < 1) return '刚刚连接';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前连接';
    if (d.inHours < 24) return '${d.inHours} 小时前连接';
    return '${d.inDays} 天前连接';
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final chips = ['全部', '收藏', ..._groups, if (_hosts.any((h) => h.group.isEmpty)) '未分组'];
    if (!chips.contains(_filter)) _filter = '全部';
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
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: TextField(
            decoration: const InputDecoration(
              hintText: '搜索名称 / 地址 / 用户名 / 分组',
              prefixIcon: Icon(Icons.search),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(children: [
            for (final c in chips)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(c),
                  selected: _filter == c,
                  onSelected: (_) => setState(() => _filter = c),
                ),
              ),
          ]),
        ),
        Expanded(
          child: _hosts.isEmpty
              ? const Center(
                  child: Text('还没有主机\n点右下角 + 添加服务器',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54, fontSize: 16)))
              : visible.isEmpty
                  ? const Center(child: Text('没有符合条件的主机',
                      style: TextStyle(color: Colors.white54)))
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (_, i) {
                        final h = visible[i];
                        final sub = [
                          '${h.username}@${h.host}:${h.port}',
                          if (h.group.isNotEmpty) h.group,
                          if (h.proxyType != 'none')
                            '代理 ${h.proxyType == 'socks5' ? 'SOCKS5' : 'HTTP'}',
                          _lastText(h),
                        ].where((e) => e.isNotEmpty).join(' · ');
                        return Card(
                          color: kSurface,
                          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          child: ListTile(
                            leading: const Icon(Icons.dns, color: kAccent, size: 32),
                            title: Row(children: [
                              Flexible(child: Text(h.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold))),
                              if (h.favorite)
                                const Padding(
                                  padding: EdgeInsets.only(left: 4),
                                  child: Icon(Icons.star,
                                      color: Colors.amber, size: 16),
                                ),
                            ]),
                            subtitle: Text(sub),
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(
                                icon: const Icon(Icons.monitor_heart,
                                    color: Colors.orangeAccent),
                                tooltip: '状态监控',
                                onPressed: () => Navigator.push(context,
                                    MaterialPageRoute(
                                        builder: (_) => MonitorScreen(host: h))),
                              ),
                              IconButton(
                                icon: const Icon(Icons.terminal, color: kGreen),
                                tooltip: 'SSH 终端',
                                onPressed: () async {
                                  await Navigator.push(context,
                                      MaterialPageRoute(
                                          builder: (_) => TerminalScreen(host: h)));
                                  _loadData();
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.folder, color: kAccent),
                                tooltip: 'SFTP 文件',
                                onPressed: () => Navigator.push(context,
                                    MaterialPageRoute(
                                        builder: (_) => SftpScreen(host: h))),
                              ),
                              PopupMenuButton<String>(
                                onSelected: (v) async {
                                  if (v == 'edit') _editHost(h);
                                  if (v == 'delete') _deleteHost(h);
                                  if (v == 'favorite') {
                                    setState(() => h.favorite = !h.favorite);
                                    await _saveHosts();
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                      value: 'favorite',
                                      child: Text(h.favorite ? '取消收藏' : '收藏')),
                                  const PopupMenuItem(
                                      value: 'edit', child: Text('编辑')),
                                  const PopupMenuItem(
                                      value: 'delete', child: Text('删除')),
                                ],
                              ),
                            ]),
                            onTap: () async {
                              await Navigator.push(context,
                                  MaterialPageRoute(
                                      builder: (_) => TerminalScreen(host: h)));
                              _loadData();
                            },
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
  final List<String> groups;
  const HostEditScreen({super.key, this.host, this.groups = const []});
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
  late final _group = TextEditingController(text: widget.host?.group ?? '');
  late final _proxyHost =
      TextEditingController(text: widget.host?.proxyHost ?? '');
  late final _proxyPort =
      TextEditingController(text: '${widget.host?.proxyPort ?? 1080}');
  late final _proxyUser =
      TextEditingController(text: widget.host?.proxyUser ?? '');
  late final _proxyPass =
      TextEditingController(text: widget.host?.proxyPass ?? '');
  bool _showPassword = false;
  late bool _favorite = widget.host?.favorite ?? false;
  late String _proxyType = widget.host?.proxyType ?? 'none';
  late String _keyId = widget.host?.keyId ?? '';
  List<VaultKey> _vaultKeys = [];

  @override
  void initState() {
    super.initState();
    loadVaultKeys().then((k) { if (mounted) setState(() => _vaultKeys = k); });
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
    for (final c in [
      _name, _host, _port, _user, _password, _key, _group,
      _proxyHost, _proxyPort, _proxyUser, _proxyPass,
    ]) { c.dispose(); }
    super.dispose();
  }

  void _save() {
    if (_host.text.trim().isEmpty) { snack(context, '主机地址不能为空'); return; }
    if (_password.text.isEmpty && _key.text.trim().isEmpty && _keyId.isEmpty) {
      snack(context, '密码、私钥、密钥库密钥至少选一个');
      return;
    }
    if (_proxyType != 'none') {
      if (_proxyHost.text.trim().isEmpty) {
        snack(context, '代理地址不能为空（不用代理请选「无代理」）');
        return;
      }
      final pp = int.tryParse(_proxyPort.text.trim());
      if (pp == null || pp <= 0 || pp > 65535) {
        snack(context, '代理端口需为 1-65535');
        return;
      }
    }
    final old = widget.host;
    Navigator.pop(
      context,
      SSHHost(
        id: old?.id ?? DateTime.now().millisecondsSinceEpoch.toString(),
        name: _name.text.trim().isEmpty ? _host.text.trim() : _name.text.trim(),
        host: _host.text.trim(),
        port: int.tryParse(_port.text.trim()) ?? 22,
        username: _user.text.trim().isEmpty ? 'root' : _user.text.trim(),
        password: _password.text,
        privateKey: _keyId.isEmpty ? _key.text : '',
        group: _group.text.trim(),
        favorite: _favorite,
        lastConnectedAt: old?.lastConnectedAt ?? 0,
        proxyType: _proxyType,
        proxyHost: _proxyHost.text.trim(),
        proxyPort: int.tryParse(_proxyPort.text.trim()) ?? 1080,
        proxyUser: _proxyUser.text.trim(),
        proxyPass: _proxyPass.text,
        keyId: _keyId,
        // 地址/端口变了则旧指纹作废，下次连接重新确认
        hostKeyType: (old != null &&
                old.host == _host.text.trim() &&
                old.port == (int.tryParse(_port.text.trim()) ?? 22))
            ? old.hostKeyType : '',
        hostKeyFingerprint: (old != null &&
                old.host == _host.text.trim() &&
                old.port == (int.tryParse(_port.text.trim()) ?? 22))
            ? old.hostKeyFingerprint : '',
      ),
    );
  }

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 20, 0, 8),
        child: Text(t,
            style: const TextStyle(
                color: kAccent, fontSize: 13, fontWeight: FontWeight.bold)),
      );

  @override
  Widget build(BuildContext context) {
    final keyItems = <DropdownMenuItem<String>>[
      const DropdownMenuItem(value: '', child: Text('不使用（密码或手动粘贴私钥）')),
      for (final k in _vaultKeys)
        DropdownMenuItem(value: k.id, child: Text('🔑 ${k.name}（${k.type}）')),
    ];
    if (!keyItems.any((e) => e.value == _keyId)) _keyId = '';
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
        _section('分组与收藏'),
        TextField(controller: _group,
            decoration: const InputDecoration(
                labelText: '分组（可空，如：国内 / 海外 / 公司）')),
        if (widget.groups.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(spacing: 8, children: [
              for (final g in widget.groups)
                ActionChip(
                  label: Text(g),
                  onPressed: () => setState(() => _group.text = g),
                ),
            ]),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.star, color: Colors.amber),
          title: const Text('收藏（列表优先显示）'),
          value: _favorite,
          onChanged: (v) => setState(() => _favorite = v),
        ),
        _section('登录方式'),
        TextField(
          controller: _password,
          obscureText: !_showPassword,
          decoration: InputDecoration(
            labelText: '密码',
            suffixIcon: IconButton(
              icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _showPassword = !_showPassword),
            ),
          ),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: _keyId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: '密钥库密钥'),
          items: keyItems,
          onChanged: (v) => setState(() => _keyId = v ?? ''),
        ),
        if (_vaultKeys.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('密钥库是空的，可在「设置 → 密钥管理」生成或导入密钥',
                style: TextStyle(color: Colors.white54, fontSize: 12)),
          ),
        if (_keyId.isEmpty) ...[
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
        ],
        _section('代理（连海外服务器常用）'),
        DropdownButtonFormField<String>(
          value: _proxyType,
          decoration: const InputDecoration(labelText: '代理类型'),
          items: const [
            DropdownMenuItem(value: 'none', child: Text('无代理（直连）')),
            DropdownMenuItem(value: 'socks5', child: Text('SOCKS5')),
            DropdownMenuItem(value: 'http', child: Text('HTTP CONNECT')),
          ],
          onChanged: (v) => setState(() => _proxyType = v ?? 'none'),
        ),
        if (_proxyType != 'none') ...[
          const SizedBox(height: 12),
          Row(children: [
            Expanded(flex: 2, child: TextField(controller: _proxyHost,
                decoration: const InputDecoration(
                    labelText: '代理地址', hintText: '如 127.0.0.1'))),
            const SizedBox(width: 12),
            Expanded(child: TextField(controller: _proxyPort,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '代理端口'))),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: TextField(controller: _proxyUser,
                decoration: const InputDecoration(labelText: '代理用户名（可选）'))),
            const SizedBox(width: 12),
            Expanded(child: TextField(controller: _proxyPass,
                obscureText: true,
                decoration: const InputDecoration(labelText: '代理密码（可选）'))),
          ]),
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('终端、SFTP、监控都会走这个代理',
                style: TextStyle(color: Colors.white54, fontSize: 12)),
          ),
        ],
        const SizedBox(height: 24),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
              backgroundColor: kGreen, padding: const EdgeInsets.symmetric(vertical: 14)),
          onPressed: _save,
          child: const Text('保存', style: TextStyle(color: Colors.white, fontSize: 16)),
        ),
        const SizedBox(height: 24),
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
      final client = await connectSSH(widget.host, context: context);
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
      _client = await connectSSH(widget.host, context: context);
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

/// 服务器状态监控页
class MonitorScreen extends StatefulWidget {
  final SSHHost host;
  const MonitorScreen({super.key, required this.host});
  @override
  State<MonitorScreen> createState() => _MonitorScreenState();
}

class _MonitorData {
  double? cpuPct;
  int? memUsedKb, memTotalKb, swapUsedKb, swapTotalKb;
  int? diskUsedKb, diskTotalKb;
  String load = '--';
  int? uptimeSec;
  double? netRxRate, netTxRate; // 字节/秒
  String hostname = '--', kernel = '--', osName = '--', cores = '--';
}

class _MonitorScreenState extends State<MonitorScreen> {
  SSHClient? _client;
  Timer? _timer;
  bool _connecting = true;
  bool _fetching = false;
  String? _error;
  _MonitorData _d = _MonitorData();
  // 上次采样（算差值）
  int? _prevCpuTotal, _prevCpuIdle;
  int? _prevRx, _prevTx;
  DateTime? _prevAt;

  static const _cmd =
      "echo __STAT__; head -1 /proc/stat\n"
      "echo __MEM__; grep -E '^(MemTotal|MemAvailable|SwapTotal|SwapFree):' /proc/meminfo\n"
      "echo __LOAD__; cat /proc/loadavg\n"
      "echo __UP__; cat /proc/uptime\n"
      "echo __DF__; df -kP / 2>/dev/null | tail -1\n"
      "echo __NET__; cat /proc/net/dev\n"
      "echo __SYS__; hostname; uname -r; grep '^PRETTY_NAME=' /etc/os-release 2>/dev/null; nproc\n";

  @override
  void initState() { super.initState(); _connect(); }

  @override
  void dispose() {
    _timer?.cancel();
    _client?.close();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() { _connecting = true; _error = null; });
    _prevCpuTotal = _prevCpuIdle = _prevRx = _prevTx = null;
    _prevAt = null;
    try {
      _client?.close();
      _client = await connectSSH(widget.host, context: context);
      if (!mounted) return;
      setState(() => _connecting = false);
      await _fetch();
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 3), (_) => _fetch());
    } catch (e) {
      if (mounted) {
        setState(() { _connecting = false; _error = '连接失败: $e'; });
      }
    }
  }

  Future<void> _fetch() async {
    if (_fetching || _client == null) return;
    _fetching = true;
    try {
      final session = await _client!.execute(_cmd);
      final out = await session.stdout
          .cast<List<int>>().transform(utf8.decoder).join()
          .timeout(const Duration(seconds: 10));
      await session.done;
      final d = _parse(out);
      if (mounted) setState(() { _d = d; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = '采集失败: $e');
    } finally {
      _fetching = false;
    }
  }

  _MonitorData _parse(String out) {
    final d = _MonitorData();
    final sections = <String, List<String>>{};
    var cur = '';
    for (final line in out.split('\n')) {
      final t = line.trim();
      if (t.startsWith('__') && t.endsWith('__')) {
        cur = t;
        sections[cur] = [];
      } else if (cur.isNotEmpty && t.isNotEmpty) {
        sections[cur]!.add(t);
      }
    }
    final now = DateTime.now();
    // CPU：/proc/stat 两次采样差值
    try {
      final parts = sections['__STAT__']!.first.split(RegExp(r'\s+'));
      final vals = parts.skip(1).map(int.parse).toList();
      final total = vals.fold<int>(0, (a, b) => a + b);
      final idle = vals[3] + (vals.length > 4 ? vals[4] : 0);
      if (_prevCpuTotal != null && total > _prevCpuTotal!) {
        final dt = total - _prevCpuTotal!;
        final di = idle - _prevCpuIdle!;
        d.cpuPct = (1 - di / dt) * 100;
      }
      _prevCpuTotal = total;
      _prevCpuIdle = idle;
    } catch (_) {}
    // 内存
    try {
      final mem = <String, int>{};
      for (final line in sections['__MEM__'] ?? []) {
        final m = RegExp(r'^(\w+):\s+(\d+)').firstMatch(line);
        if (m != null) mem[m.group(1)!] = int.parse(m.group(2)!);
      }
      d.memTotalKb = mem['MemTotal'];
      if (mem['MemTotal'] != null && mem['MemAvailable'] != null) {
        d.memUsedKb = mem['MemTotal']! - mem['MemAvailable']!;
      }
      d.swapTotalKb = mem['SwapTotal'];
      if (mem['SwapTotal'] != null && mem['SwapFree'] != null) {
        d.swapUsedKb = mem['SwapTotal']! - mem['SwapFree']!;
      }
    } catch (_) {}
    // 负载
    try {
      final p = sections['__LOAD__']!.first.split(RegExp(r'\s+'));
      d.load = '${p[0]} / ${p[1]} / ${p[2]}';
    } catch (_) {}
    // 运行时间
    try {
      d.uptimeSec =
          double.parse(sections['__UP__']!.first.split(' ').first).toInt();
    } catch (_) {}
    // 磁盘（根分区）
    try {
      final p = sections['__DF__']!.first.split(RegExp(r'\s+'));
      d.diskTotalKb = int.parse(p[1]);
      d.diskUsedKb = int.parse(p[2]);
    } catch (_) {}
    // 网络流量速率（非 lo 接口合计差值）
    try {
      var rx = 0, tx = 0;
      for (final line in sections['__NET__'] ?? []) {
        if (!line.contains(':')) continue;
        final name = line.split(':').first.trim();
        if (name == 'lo') continue;
        final nums = line.split(':').last.trim().split(RegExp(r'\s+'));
        rx += int.parse(nums[0]);
        tx += int.parse(nums[8]);
      }
      if (_prevRx != null && _prevAt != null) {
        final sec = now.difference(_prevAt!).inMilliseconds / 1000;
        if (sec > 0) {
          d.netRxRate = max(0, rx - _prevRx!) / sec;
          d.netTxRate = max(0, tx - _prevTx!) / sec;
        }
      }
      _prevRx = rx;
      _prevTx = tx;
    } catch (_) {}
    _prevAt = now;
    // 系统信息
    try {
      final sys = sections['__SYS__'] ?? [];
      if (sys.isNotEmpty) d.hostname = sys[0];
      if (sys.length > 1) d.kernel = sys[1];
      for (final line in sys) {
        if (line.startsWith('PRETTY_NAME=')) {
          d.osName = line.substring(12).replaceAll('"', '');
        }
      }
      if (sys.isNotEmpty && int.tryParse(sys.last) != null) {
        d.cores = sys.last;
      }
    } catch (_) {}
    return d;
  }

  String _fmtKb(int? kb) => kb == null ? '--' : fmtSize(kb * 1024);
  String _fmtRate(double? bps) =>
      bps == null ? '--' : '${fmtSize(bps.round())}/s';
  String _fmtUptime(int? sec) {
    if (sec == null) return '--';
    final d = sec ~/ 86400, h = (sec % 86400) ~/ 3600, m = (sec % 3600) ~/ 60;
    return d > 0 ? '$d 天 $h 小时 $m 分' : '$h 小时 $m 分';
  }

  Color _pctColor(double pct) => pct >= 90
      ? Colors.redAccent
      : (pct >= 80 ? Colors.orangeAccent : kGreen);

  Widget _barCard(String title, IconData icon, double? pct, String detail) {
    return Card(
      color: kSurface,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: kAccent, size: 20),
            const SizedBox(width: 8),
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
            const Spacer(),
            Text(pct == null ? '--' : '${pct.toStringAsFixed(1)}%',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: pct == null ? Colors.white54 : _pctColor(pct))),
          ]),
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: pct == null ? 0 : (pct / 100).clamp(0, 1).toDouble(),
            minHeight: 8,
            backgroundColor: Colors.white12,
            color: pct == null ? Colors.white24 : _pctColor(pct),
          ),
          const SizedBox(height: 8),
          Text(detail, style: const TextStyle(color: Colors.white60)),
        ]),
      ),
    );
  }

  Widget _infoRow(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          SizedBox(
              width: 92,
              child: Text(k, style: const TextStyle(color: Colors.white54))),
          Expanded(child: Text(v)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final memPct = (d.memUsedKb != null && (d.memTotalKb ?? 0) > 0)
        ? d.memUsedKb! / d.memTotalKb! * 100 : null;
    final diskPct = (d.diskUsedKb != null && (d.diskTotalKb ?? 0) > 0)
        ? d.diskUsedKb! / d.diskTotalKb! * 100 : null;
    return Scaffold(
      appBar: AppBar(
        title: Text('监控 · ${widget.host.name}'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新/重连',
            onPressed: _connecting ? null : _connect,
          ),
        ],
      ),
      body: _connecting
          ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('正在连接服务器…'),
            ]))
          : _error != null && _client == null
              ? Center(child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    ElevatedButton(onPressed: _connect, child: const Text('重试')),
                  ])))
              : RefreshIndicator(
                  onRefresh: _fetch,
                  child: ListView(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    children: [
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(_error!,
                              style: const TextStyle(color: Colors.orangeAccent)),
                        ),
                      Card(
                        color: kSurface,
                        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(children: [
                                  Icon(Icons.dns, color: kAccent, size: 20),
                                  SizedBox(width: 8),
                                  Text('系统信息',
                                      style: TextStyle(fontWeight: FontWeight.bold)),
                                ]),
                                const SizedBox(height: 8),
                                _infoRow('主机名', d.hostname),
                                _infoRow('系统', d.osName),
                                _infoRow('内核', d.kernel),
                                _infoRow('CPU 核心', '${d.cores} 核'),
                                _infoRow('负载', '${d.load}（1/5/15 分钟）'),
                                _infoRow('运行时间', _fmtUptime(d.uptimeSec)),
                              ]),
                        ),
                      ),
                      _barCard('CPU', Icons.memory, d.cpuPct,
                          d.cpuPct == null ? '采样中，稍等几秒…' : '共 ${d.cores} 核'),
                      _barCard('内存', Icons.storage, memPct,
                          '${_fmtKb(d.memUsedKb)} / ${_fmtKb(d.memTotalKb)}'
                          '${(d.swapTotalKb ?? 0) > 0 ? ' · Swap ${_fmtKb(d.swapUsedKb)} / ${_fmtKb(d.swapTotalKb)}' : ''}'),
                      _barCard('磁盘（/）', Icons.pie_chart, diskPct,
                          '${_fmtKb(d.diskUsedKb)} / ${_fmtKb(d.diskTotalKb)}'),
                      Card(
                        color: kSurface,
                        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(children: [
                                  Icon(Icons.swap_vert, color: kAccent, size: 20),
                                  SizedBox(width: 8),
                                  Text('网络流量',
                                      style: TextStyle(fontWeight: FontWeight.bold)),
                                ]),
                                const SizedBox(height: 10),
                                Row(children: [
                                  Expanded(child: Text('↓ 下载 ${_fmtRate(d.netRxRate)}',
                                      style: const TextStyle(fontSize: 16))),
                                  Expanded(child: Text('↑ 上传 ${_fmtRate(d.netTxRate)}',
                                      style: const TextStyle(fontSize: 16))),
                                ]),
                              ]),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text('每 3 秒自动刷新，下拉可手动刷新',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white38, fontSize: 12)),
                      ),
                    ],
                  ),
                ),
    );
  }
}

/// 密钥管理页
class KeyManageScreen extends StatefulWidget {
  const KeyManageScreen({super.key});
  @override
  State<KeyManageScreen> createState() => _KeyManageScreenState();
}

class _KeyManageScreenState extends State<KeyManageScreen> {
  List<VaultKey> _keys = [];

  @override
  void initState() {
    super.initState();
    loadVaultKeys().then((k) { if (mounted) setState(() => _keys = k); });
  }

  String _dateText(int ms) {
    if (ms == 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _generate() async {
    final nameCtl = TextEditingController(
        text: 'key-${DateTime.now().millisecondsSinceEpoch % 100000}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('生成 Ed25519 密钥'),
        content: TextField(
          controller: nameCtl,
          autofocus: true,
          decoration: const InputDecoration(labelText: '密钥名称'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kGreen),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('生成', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final name = nameCtl.text.trim().isEmpty ? '未命名密钥' : nameCtl.text.trim();
    try {
      final gen = generateEd25519(name);
      final key = VaultKey(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        name: name,
        type: 'ssh-ed25519',
        privateKeyPem: gen.pem,
        publicKey: gen.publicKey,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      );
      setState(() => _keys.add(key));
      await saveVaultKeys(_keys);
      if (mounted) {
        snack(context, '密钥已生成，把公钥加到服务器即可免密登录');
        _showPublicKey(key);
      }
    } catch (e) {
      if (mounted) snack(context, '生成失败: $e');
    }
  }

  Future<void> _import() async {
    final nameCtl = TextEditingController();
    final pemCtl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入私钥'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: nameCtl,
                decoration: const InputDecoration(labelText: '密钥名称')),
            const SizedBox(height: 8),
            TextField(
              controller: pemCtl,
              maxLines: 6,
              decoration: const InputDecoration(
                labelText: '私钥（PEM）',
                hintText: '-----BEGIN OPENSSH PRIVATE KEY-----',
                alignLabelWithHint: true,
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kGreen),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('导入', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final name = nameCtl.text.trim().isEmpty ? '导入的密钥' : nameCtl.text.trim();
    try {
      final type = keyTypeFromPem(pemCtl.text);
      final pub = publicKeyLineFromPem(pemCtl.text, name);
      setState(() => _keys.add(VaultKey(
            id: DateTime.now().millisecondsSinceEpoch.toString(),
            name: name,
            type: type,
            privateKeyPem: pemCtl.text.trim(),
            publicKey: pub,
            createdAt: DateTime.now().millisecondsSinceEpoch,
          )));
      await saveVaultKeys(_keys);
      if (mounted) snack(context, '导入成功（$type）');
    } catch (e) {
      if (mounted) snack(context, '导入失败，私钥格式不对: $e');
    }
  }

  void _showPublicKey(VaultKey key) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('公钥 · ${key.name}'),
        content: SingleChildScrollView(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('把下面整行追加到服务器的 ~/.ssh/authorized_keys，'
                    '之后选这把密钥就能免密登录：',
                    style: TextStyle(color: Colors.white60)),
                const SizedBox(height: 12),
                SelectableText(key.publicKey,
                    style: const TextStyle(fontSize: 12)),
              ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx),
              child: const Text('关闭')),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: kGreen),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: key.publicKey));
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) snack(context, '公钥已复制');
            },
            icon: const Icon(Icons.copy, color: Colors.white, size: 16),
            label: const Text('复制公钥', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Future<void> _delete(VaultKey key) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除密钥'),
        content: Text('确定删除「${key.name}」？用了这把密钥的主机将无法登录，'
            '私钥删了找不回来。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除', style: TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    if (ok == true) {
      setState(() => _keys.removeWhere((k) => k.id == key.id));
      await saveVaultKeys(_keys);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('密钥管理'),
        actions: [
          IconButton(
            icon: const Icon(Icons.file_download),
            tooltip: '导入私钥',
            onPressed: _import,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _generate,
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text('生成密钥', style: TextStyle(color: Colors.white)),
      ),
      body: _keys.isEmpty
          ? const Center(
              child: Text('还没有密钥\n点右下角生成 Ed25519 密钥\n或右上角导入已有私钥',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white54, fontSize: 15)))
          : ListView.builder(
              itemCount: _keys.length,
              itemBuilder: (_, i) {
                final k = _keys[i];
                return Card(
                  color: kSurface,
                  margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: ListTile(
                    leading: const Icon(Icons.key, color: kAccent, size: 28),
                    title: Text(k.name,
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text('${k.type} · ${_dateText(k.createdAt)} 创建'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        icon: const Icon(Icons.copy),
                        tooltip: '查看/复制公钥',
                        onPressed: () => _showPublicKey(k),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete, color: Colors.redAccent),
                        tooltip: '删除',
                        onPressed: () => _delete(k),
                      ),
                    ]),
                    onTap: () => _showPublicKey(k),
                  ),
                );
              },
            ),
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
        ListTile(
          leading: const Icon(Icons.key, color: kAccent),
          title: const Text('密钥管理'),
          subtitle: const Text('生成/导入 SSH 密钥，主机可选用免密登录'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const KeyManageScreen())),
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
