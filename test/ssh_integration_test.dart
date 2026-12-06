import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/server.dart';
import 'package:serverbox/forwarding.dart';
import 'package:serverbox/processes.dart';
import 'package:serverbox/metric_details.dart';
import 'package:serverbox/terminal.dart';

void main() {
  final env = Platform.environment;
  final enabled = env['SERVERBOX_TEST_PASSWORD'] != null;
  test('OpenSSH metrics, command, PTY, SFTP and loopback forwarding', () async {
    final s = Server(id: 'integration', name: 'CI OpenSSH', host: '127.0.0.1',
      port: 2222, user: 'sbci', password: env['SERVERBOX_TEST_PASSWORD']!);
    try {
      await s.poll((key) async => key.endsWith(env['SERVERBOX_TEST_FINGERPRINT']!));
      expect(s.error, isNull, reason: s.error);
      expect(s.sample, isNotNull);
      final count = await s.execute("awk '/^cpu[0-9]+[[:space:]]/ {n++} END {print n+0}' /proc/stat");
      expect(count.exitCode,0);
      expect(s.sample!.cpuCores,greaterThan(0));
      expect(s.sample!.cpuCores,int.parse(count.stdout.trim()));
      // Automatic polls respect retry backoff; explicit Refresh can retry now.
      final oldSample=s.sample;
      s.retryAfter=DateTime.now().add(const Duration(minutes:2));
      await s.poll((key) async => key.endsWith(env['SERVERBOX_TEST_FINGERPRINT']!));
      expect(identical(s.sample,oldSample),isTrue);
      await s.poll((key) async => key.endsWith(env['SERVERBOX_TEST_FINGERPRINT']!),manual:true);
      expect(s.error,isNull);
      expect(identical(s.sample,oldSample),isFalse);
      expect(s.retryAfter,isNull);
      final command = await s.execute('printf serverbox-ok');
      expect(command.stdout, 'serverbox-ok');
      expect(command.exitCode, 0);
      final processResult = await s.execute(processCommand);
      expect(processResult.exitCode,0,reason:processResult.stderr);
      final processes=parseProcesses(processResult.stdout);
      expect(processes,isNotEmpty);
      expect(processes.any((p)=>p.cpu!=null),isTrue);
      for(final kind in MetricKind.values){
        final info=await s.execute(metricCommand(kind));
        expect(info.exitCode,0,reason:info.stderr);
        expect(info.stdout,isNotEmpty);
      }
      final hub=TerminalHub();
      try{
        final tab=await hub.add(s);
        expect(tab,isNotNull);
        final renamed=Server(id:s.id,name:'Renamed CI server',host:s.host,port:s.port,user:s.user,password:s.password,group:'Europe');
        expect(s.sameConnection(renamed),isTrue);
        final sampleBeforeRename=s.sample;
        s.updateMetadata(renamed);
        expect(tab!.server.name,'Renamed CI server');
        expect(tab.server.group,'Europe');
        expect(identical(s.sample,sampleBeforeRename),isTrue);
        expect(tab.ended,isFalse);
        // Monitoring transport loss must not terminate the working shell.
        s.close();
        expect(tab.ended,isFalse);
        final work=await s.execute('printf work-still-connected');
        expect(work.stdout,'work-still-connected');
        expect(hub.forServer(s).single,tab);
        expect(hub.forServer(null).single,tab);
        hub.remove(tab);
        expect(hub.sessions,isEmpty);
        await s.poll((key) async => key.endsWith(env['SERVERBOX_TEST_FINGERPRINT']!));
        expect(s.sample,isNotNull);
      }finally{hub.dispose();}
      final shell = await s.openShell();
      final output = shell.stdout.expand((chunk) => chunk).toList();
      shell.write(Uint8List.fromList(utf8.encode("printf 'serverbox-pty-ok\\n'; exit\n")));
      expect(utf8.decode(await output.timeout(const Duration(seconds: 15)), allowMalformed: true), contains('serverbox-pty-ok'));
      shell.close();

      final sftp = await s.openFiles();
      final dir = 'serverbox-ci-${DateTime.now().microsecondsSinceEpoch}';
      final filePath = '$dir/test.txt';
      try {
        await sftp.mkdir(dir);
        final file = await sftp.open(filePath, mode: SftpFileOpenMode.create | SftpFileOpenMode.write | SftpFileOpenMode.exclusive);
        try { await file.writeBytes(Uint8List.fromList(utf8.encode('SFTP roundtrip'))); }
        finally { await file.close(); }
        final reader = await sftp.open(filePath);
        try { expect(utf8.decode(await reader.readBytes()), 'SFTP roundtrip'); }
        finally { await reader.close(); }
        expect((await sftp.listdir(dir)).any((e) => e.filename == 'test.txt'), isTrue);
        await sftp.remove(filePath);
        await sftp.rmdir(dir);
      } finally { await sftp.close(); }

      final echo = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final echoSub = echo.listen((socket) {
        socket.listen((chunk) { socket.add(chunk); }, onDone: socket.destroy);
      });
      final rule = await LocalForward.start(s.activeClient, '127.0.0.1', echo.port, 0);
      try {
        final socket = await Socket.connect('127.0.0.1', rule.port);
        try {
          socket.add(utf8.encode('ping'));
          await socket.flush();
          expect(utf8.decode(await socket.first.timeout(const Duration(seconds: 10))), 'ping');
        } finally { socket.destroy(); }
      } finally { await rule.stop(); await echoSub.cancel(); await echo.close(); }
    } finally { s.dispose(); }
  }, skip: !enabled, timeout: const Timeout(Duration(minutes: 2)));
}
