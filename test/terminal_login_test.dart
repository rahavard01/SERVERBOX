import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/terminal_login.dart';

void main() {
  test('authentication banner is bounded to text, never shell syntax', () {
    const input = "it's a notice: \$(exit 77)\r\nline two\x00\x1b\n";
    final text = loginNotice(input);
    expect(text, "it's a notice: \$(exit 77)\nline two");
    final cmd = newPaneCommand('tmux', 80, 24, input);
    expect(cmd, isNot(contains('exit 77')));
    expect(cmd, contains(base64Encode(utf8.encode(text))));
  });

  test(
    'login script uses real notice sources, respects hushlogin and starts the shell',
    () async {
      final home = await Directory.systemTemp.createTemp('sb-login-');
      addTearDown(() => home.delete(recursive: true));
      Future<void> stub(String name, String body) async {
        final file = File('${home.path}/$name');
        await file.writeAsString('#!/bin/sh\n$body\n');
        expect((await Process.run('chmod', ['700', file.path])).exitCode, 0);
      }

      await stub('tmux', 'exit 0');
      await stub(
        'lastlog',
        "echo Username; echo 'user pts/1 192.0.2.1 Tue Dec 1 11:10:00 2026'",
      );
      await stub('shell', r'echo "ready $1"');
      final motd = File('${home.path}/motd');
      await motd.writeAsString('server message');
      final script = newPaneCommand('pane', 80, 24, 'Hello')
          .replaceAll('/run/motd.dynamic', '${home.path}/missing')
          .replaceAll('/etc/motd', motd.path);
      Future<String> run() async {
        final result = await Process.run(
          '/bin/sh',
          [
            '-c',
            r'''
pane() {
  while [ "$1" != /bin/sh ]; do shift || exit 1; done
  "$@"
}
''' +
                script,
          ],
          environment: {
            'HOME': home.path,
            'PATH': '${home.path}:/usr/bin:/bin',
            'SHELL': '${home.path}/shell',
          },
        );
        expect(result.exitCode, 0, reason: result.stderr.toString());
        return result.stdout as String;
      }

      expect(
        await run(),
        'Hello\nserver message\nLast login: pts/1 192.0.2.1 Tue Dec 1 11:10:00 2026\nready -l\n',
      );
      await File('${home.path}/.hushlogin').create();
      expect(await run(), 'Hello\nready -l\n');
    },
    skip: !Platform.isLinux,
  );
}
