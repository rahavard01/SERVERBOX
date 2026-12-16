import 'dart:async';
import 'dart:convert';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'metrics.dart';

class Server {
  Server({required this.id, required this.name, required this.host,
    required this.port, required this.user, required this.password, this.group = '', this.privateKey = '', this.passphrase = ''});
  final String id, host, user, password, privateKey, passphrase;
  String name, group;

  bool sameConnection(Server other) => id == other.id && host == other.host && port == other.port && user == other.user && password == other.password && privateKey == other.privateKey && passphrase == other.passphrase;
  void updateMetadata(Server other) {
    if (!sameConnection(other)) throw ArgumentError('Connection settings differ');
    name = other.name;
    group = other.group;
  }
  final int port;
  Sample? sample, previous;
  String? error;
  bool busy = false;
  int failures = 0;
  DateTime? retryAfter;
  bool removed = false;
  SSHClient? _client;
  SSHClient? _workClient;
  Future<SSHClient>? _workConnecting;
  Future<bool> Function(String)? _verify;
  int connectTimeout = 8;
  int retryBase = 8;
  final history = <double>[];
  final ramHistory = <double>[];
  final diskHistory = <double>[];
  final rxHistory = <double>[];
  final txHistory = <double>[];
  void record(List<double> list, double? value) {
    if (value == null) return;
    list.add(value);
    if (list.length > 120) list.removeAt(0);
  }

  Future<CommandResult> execute(String command) async {
    final client = await workClient();
    final result = await client.runWithResult(command).timeout(const Duration(seconds: 30));
    return CommandResult(
      utf8.decode(result.stdout, allowMalformed: true),
      utf8.decode(result.stderr, allowMalformed: true), result.exitCode);
  }
  SSHClient get activeClient {
    final client = _client;
    if (client == null || sample == null) throw StateError('SSH connection is not available.');
    return client;
  }
  Future<SSHClient> workClient() async {
    if (removed) throw StateError('Profile removed');
    final existing = _workClient;
    if (existing != null && !existing.isClosed) return existing;
    final pending = _workConnecting;
    if (pending != null) return pending;
    final verify = _verify;
    if (verify == null || sample == null) throw StateError('Connect to the server first.');
    final future = _connect(verify);
    _workConnecting = future;
    try {
      final client = await future;
      if (removed) { await client.close(); throw StateError('Profile removed'); }
      _workClient = client;
      return client;
    } finally { _workConnecting = null; }
  }
  Future<SSHClient> connectTerminal({
    Future<bool> Function(String)? verify,
    required void Function(SSHClient) onClient,
    required bool Function() cancelled,
    void Function(String)? onBanner,
  }) async {
    final check = verify ?? _verify;
    if (check == null || removed) throw StateError('Host verification unavailable');
    return _connect(check, onClient: onClient, cancelled: cancelled, onBanner: onBanner);
  }

  Future<SSHClient> _connect(Future<bool> Function(String) verify, {
    void Function(SSHClient)? onClient, bool Function()? cancelled,
    void Function(String)? onBanner,
  }) async {
    final keys = privateKey.isEmpty ? null : SSHKeyPair.fromPem(privateKey, passphrase.isEmpty ? null : passphrase);
    final socket = await SSHSocket.connect(host, port, timeout: Duration(seconds: connectTimeout));
    if (removed || cancelled?.call() == true) {
      socket.destroy();
      throw StateError('Connection cancelled');
    }
    final client = SSHClient(socket,
      onUserauthBanner: onBanner,
      keepAliveInterval: onClient == null ? const Duration(seconds: 10) : null,
      username: user, identities: keys, onPasswordRequest: privateKey.isEmpty ? () => password : null,
      onVerifyHostKey: (type, fingerprint) async {
        if (removed || cancelled?.call() == true) return false;
        final decoded = utf8.decode(fingerprint, allowMalformed: true);
        return verify('$type ${decoded.startsWith('SHA256:') ? decoded : base64Encode(fingerprint)}');
      });
    onClient?.call(client);
    try { await client.authenticated.timeout(const Duration(seconds: 90)); return client; }
    catch (_) { socket.destroy(); unawaited(client.close().catchError((Object _) {})); rethrow; }
  }
  Future<SSHSession> openShell() async => (await workClient()).shell(pty: const SSHPtyConfig(type: 'xterm-256color')).timeout(const Duration(seconds: 15));
  Future<SftpClient> openFiles() async => (await workClient()).sftp().timeout(const Duration(seconds: 15));
  double? get cpu => sample?.cpuSince(previous);

  factory Server.fromJson(Map<String, dynamic> j) => Server(
    id: j['id'] as String, name: j['name'] as String, host: j['host'] as String,
    port: j['port'] as int, user: j['user'] as String, password: j['password'] as String, group: j['group'] as String? ?? '', privateKey: j['privateKey'] as String? ?? '', passphrase: j['passphrase'] as String? ?? '');
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'host': host,
    'port': port, 'user': user, 'password': password, 'group': group, 'privateKey': privateKey, 'passphrase': passphrase};

  Future<void> poll(Future<bool> Function(String) verify, {bool manual = false}) async {
    if (busy || removed || (!manual && (retryAfter?.isAfter(DateTime.now()) ?? false))) return;
    busy = true;
    _verify = verify;
    try {
      if (_client == null) {
        final client = await _connect(verify);
        if (removed) { await client.close(); return; }
        _client = client;
      }
      final bytes = await _client!.run(Sample.command).timeout(const Duration(seconds: 12));
      if (removed) return;
      final next = Sample.parse(utf8.decode(bytes), DateTime.now());
      previous = sample;
      sample = next;
      error = null;
      failures = 0;
      retryAfter = null;
      record(history, cpu);
      record(ramHistory, next.ram);
      record(diskHistory, next.disk);
      record(rxHistory, next.rate(previous, false));
      record(txHistory, next.rate(previous, true));
    } catch (e) {
      if (removed) return;
      error = e.runtimeType.toString();
      failures++;
      retryAfter = DateTime.now().add(Duration(seconds: (retryBase * (1 << (failures - 1).clamp(0, 3).toInt())).clamp(2, 120).toInt()));
      close();
      previous = null;
      sample = null;
      history.clear();
      ramHistory.clear();
      diskHistory.clear();
      rxHistory.clear();
      txHistory.clear();
    } finally {
      busy = false;
    }
  }
  void close() {
    final client = _client;
    _client = null;
    if (client != null) unawaited(client.close().catchError((Object _) {}));
  }
  void dispose() { removed = true; close(); final work = _workClient; _workClient = null; if (work != null) unawaited(work.close().catchError((Object _) {})); }
}

class Vault {
  static const _store = FlutterSecureStorage();
  static Future<List<Server>> load() async {
    final raw = await _store.read(key: 'serverbox.profiles.v1');
    if (raw == null) return [];
    return (jsonDecode(raw) as List).map((e) => Server.fromJson(Map<String, dynamic>.from(e as Map))).toList();
  }
  static Future<void> save(List<Server> items) =>
      _store.write(key: 'serverbox.profiles.v1', value: jsonEncode(items.map((s) => s.toJson()).toList()));
  static Future<String?> pin(Server s) => _store.read(key: 'serverbox.hostkey.${s.host}:${s.port}');
  static Future<void> setPin(Server s, String value) =>
      _store.write(key: 'serverbox.hostkey.${s.host}:${s.port}', value: value);
}

class CommandResult {
  const CommandResult(this.stdout, this.stderr, this.exitCode);
  final String stdout, stderr;
  final int? exitCode;
}
