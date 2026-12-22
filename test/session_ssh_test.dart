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

        final checkWelcome = env['SERVERBOX_TEST_WELCOME'] == '1';
        Future<void> welcome(ShellTab target) async {
          String text() => target.terminal.buffer.getText();
          await waitFor(() => text().contains('SB-MOTD-MESSAGE'));
          expect('SB-SSH-NOTICE'.allMatches(text()), hasLength(1));
          expect('SB-MOTD-MESSAGE'.allMatches(text()), hasLength(1));
          expect(target.log.join(), isNot(contains('SB-SSH-NOTICE')));
        }

        if (checkWelcome) await welcome(tab);
        terminal.textInput(
          r'export SB_TEST_PID=$$; echo FIRST-$$'
          '\r',
        );
        final first = RegExp(r'FIRST-(\d+)');
        await waitFor(() => first.hasMatch(terminal.buffer.getText()));
        final pid = first.firstMatch(terminal.buffer.getText())![1];
        Future<void> burst(int count) async {
          terminal.textInput(
            r'''printf '\033[36mROW-%03d-█\033[0m\n' $(seq 1 ''' +
                '$count); echo DONE-\$\$-$count\r',
          );
          await waitFor(() => terminal.buffer.getText().contains('DONE-$pid-$count'));
          final rows = RegExp(r'ROW-(\d+)-█')
              .allMatches(terminal.buffer.getText())
              .map((m) => int.parse(m[1]!)).toList();
          print('SB-ROWS $count $rows');
          print('SB-PROMPT-SURVIVED ${terminal.buffer.getText().contains('FIRST-$pid')}');
        }
        await burst(12);
        await burst(18);
        await burst(96);
        // Exercise the real PTY (including tmux's translation of clear).
        terminal.textInput(
          r'for i in $(seq 1 50); do echo OLD-$i; sleep 0.02; done'
          '\r',
        );
        await waitFor(() => terminal.buffer.getText().contains('OLD-50'));
        expect(terminal.buffer.scrollBack, greaterThan(0));
        terminal.textInput(
          r'clear; echo FRESH-$$'
          '\r',
        );
        await waitFor(() => terminal.buffer.getText().contains('FRESH-$pid'));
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
        if (checkWelcome && tab.persistent) {
          expect(terminal.buffer.getText(), isNot(contains('SB-SSH-NOTICE')));
          expect(terminal.buffer.getText(), isNot(contains('SB-MOTD-MESSAGE')));
          final second = (await hub.add(s))!;
          await welcome(second);
          hub.remove(second);
          terminal.textInput('exit\r');
          await waitFor(() => tab.state == SessionState.failed);
          await tab.retry();
          await waitFor(() => tab.state == SessionState.live);
          expect(attempts.last.resumed, isFalse);
          await welcome(tab);
        }
        final count = attempts.length;
        hub.remove(tab);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(attempts.length, count);
      } finally {
        hub.dispose();
        s.dispose();
      }
    },
    skip: env['SERVERBOX_TEST_FINGERPRINT'] == null,
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
