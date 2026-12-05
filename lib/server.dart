import 'dart:async';
import 'dart:convert';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'metrics.dart';

class Server {
  Server({required this.id, required this.name, required this.host,
    required this.port, required this.user, required this.password});
  final String id, name, host, user, password;
  final int port;
  Sample? sample, previous;
  String? error;
  bool busy = false;
  SSHClient? _client;
  final history = <double>[];
  double? get cpu => sample?.cpuSince(previous);

  factory Server.fromJson(Map<String, dynamic> j) => Server(
    id: j['id'] as String, name: j['name'] as String, host: j['host'] as String,
    port: j['port'] as int, user: j['user'] as String, password: j['password'] as String);
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'host': host,
    'port': port, 'user': user, 'password': password};

  Future<void> poll(Future<bool> Function(String) verify) async {
    if (busy) return;
    busy = true;
    try {
      if (_client == null) {
        final socket = await SSHSocket.connect(host, port, timeout: const Duration(seconds: 8));
        _client = SSHClient(socket, username: user, onPasswordRequest: () => password,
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
      final point = cpu;
      if (point != null) {
        history.add(point);
        if (history.length > 40) history.removeAt(0);
      }
    } catch (e) {
      error = e.runtimeType.toString();
      close();
      previous = null;
      sample = null;
      history.clear();
    } finally {
      busy = false;
    }
  }
  void close() {
    _client?.close();
    _client = null;
  }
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
