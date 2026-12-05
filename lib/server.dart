import 'dart:async';
import 'dart:convert';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'metrics.dart';

class Server {
  Server({required this.id, required this.name, required this.host,
    required this.port, required this.user, required this.password, this.group = '', this.privateKey = '', this.passphrase = ''});
  final String id, name, host, user, password, group, privateKey, passphrase;
  final int port;
  Sample? sample, previous;
  String? error;
  bool busy = false;
  int failures = 0;
  DateTime? retryAfter;
  bool removed = false;
  SSHClient? _client;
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
    final client = _client;
    if (client == null || sample == null) {
      throw StateError('Connect to the server before running commands.');
    }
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
  Future<SSHSession> openShell() => activeClient.shell(pty: const SSHPtyConfig(type: 'xterm-256color')).timeout(const Duration(seconds: 15));
  Future<SftpClient> openFiles() => activeClient.sftp().timeout(const Duration(seconds: 15));
  double? get cpu => sample?.cpuSince(previous);

  factory Server.fromJson(Map<String, dynamic> j) => Server(
    id: j['id'] as String, name: j['name'] as String, host: j['host'] as String,
    port: j['port'] as int, user: j['user'] as String, password: j['password'] as String, group: j['group'] as String? ?? '', privateKey: j['privateKey'] as String? ?? '', passphrase: j['passphrase'] as String? ?? '');
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'host': host,
    'port': port, 'user': user, 'password': password, 'group': group, 'privateKey': privateKey, 'passphrase': passphrase};

  Future<void> poll(Future<bool> Function(String) verify) async {
    if (busy || removed || (retryAfter?.isAfter(DateTime.now()) ?? false)) return;
    busy = true;
    try {
      if (_client == null) {
        final keys = privateKey.isEmpty ? null : SSHKeyPair.fromPem(privateKey, passphrase.isEmpty ? null : passphrase);
        final socket = await SSHSocket.connect(host, port, timeout: const Duration(seconds: 8));
        if (removed) { socket.destroy(); return; }
        _client = SSHClient(socket, username: user, identities: keys, onPasswordRequest: privateKey.isEmpty ? () => password : null,
          onVerifyHostKey: (type, fingerprint) async {
            final value = utf8.decode(fingerprint, allowMalformed: true).startsWith('SHA256:') ? utf8.decode(fingerprint) : base64Encode(fingerprint);
            return verify('$type $value');
          });
        await _client!.authenticated.timeout(const Duration(seconds: 90));
      }
      final bytes = await _client!.run(Sample.command).timeout(const Duration(seconds: 12));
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
      error = e.runtimeType.toString();
      failures++;
      retryAfter = DateTime.now().add(Duration(seconds: [8, 16, 30, 60][(failures - 1).clamp(0, 3).toInt()]));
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
  void dispose() { removed = true; close(); }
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
