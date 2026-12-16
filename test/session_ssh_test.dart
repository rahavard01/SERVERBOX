import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/server.dart';
import 'package:serverbox/terminal_connection.dart';
import 'package:serverbox/terminal_session.dart';

void main() {
  final env = Platform.environment;
  test(
    'OpenSSH recovers a live tab without Overview, preserving a tmux shell',
    () async {
      final s = Server(
        id: 'local',
        name: 'test',
        host: '127.0.0.1',
        port: int.parse(env['SERVERBOX_TEST_PORT'] ?? '2222'),
        user: env['SERVERBOX_TEST_USER'] ?? 'sbci',
        password: env['SERVERBOX_TEST_PASSWORD'] ?? '',
        privateKey: env['SERVERBOX_TEST_KEY'] == null
            ? ''
            : File(env['SERVERBOX_TEST_KEY']!).readAsStringSync(),
      );
      final attempts = <TerminalConnection>[];
      final hub =
          TerminalHub(
              connect: (server, verify, key) {
                final link = TerminalConnection(server, verify, key);
                attempts.add(link);
                return link;
              },
            )
            ..verify = (_, key) async =>
                key.endsWith(env['SERVERBOX_TEST_FINGERPRINT']!);
      try {
        final tab = (await hub.add(s))!;
        expect(tab.state, SessionState.live, reason: tab.log.join(', '));
        expect(tab.persistent, env['SERVERBOX_TEST_PLAIN'] != '1');
        final terminal = tab.terminal;
        Future<void> waitFor(bool Function() check) async {
          for (var i = 0; i < 200; i++) {
            if (check()) return;
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          fail('Timed out: ${tab.log}, ${terminal.buffer.getText()}');
        }

        terminal.textInput(
          r'export SB_TEST_PID=$$; echo FIRST-$$'
          '\r',
        );
        final first = RegExp(r'FIRST-(\d+)');
        await waitFor(() => first.hasMatch(terminal.buffer.getText()));
        final pid = first.firstMatch(terminal.buffer.getText())![1];
        // Exercise the real PTY (including tmux's translation of clear).
        terminal.textInput(
          r'for i in $(seq 1 50); do echo OLD-$i; sleep 0.02; done'
          '\r',
        );
        await waitFor(() => terminal.buffer.getText().contains('OLD-50'));
        expect(terminal.buffer.scrollBack, greaterThan(0));
        terminal.textInput(r'clear; echo FRESH-$$' '\r');
        await waitFor(() => terminal.buffer.getText().contains('FRESH-$pid'));
        print('BUF ${terminal.isUsingAltBuffer} ${terminal.buffer.marginTop} ${terminal.buffer.marginBottom} ${terminal.viewHeight}');
        expect(terminal.buffer.scrollBack, 0);
        expect(terminal.buffer.getText(), isNot(contains('OLD-')));
        await attempts.first.close();
        await waitFor(() => attempts.length > 1 && !tab.ended);
        expect(attempts.length, 2);
        expect(hub.sessions.single, tab);
        expect(tab.terminal, same(terminal));
        expect(s.sample, isNull);
        expect(attempts.last.resumed, tab.persistent);
        terminal.textInput(
          r'echo SECOND-$$-$SB_TEST_PID'
          '\r',
        );
        await waitFor(
          () => tab.persistent
              ? terminal.buffer.getText().contains('SECOND-$pid-$pid')
              : RegExp(r'SECOND-\d+-').hasMatch(terminal.buffer.getText()),
        );
        expect(attempts.length, 2);
        hub.remove(tab);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(attempts.length, 2);
      } finally {
        hub.dispose();
        s.dispose();
      }
    },
    skip: env['SERVERBOX_TEST_FINGERPRINT'] == null,
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
