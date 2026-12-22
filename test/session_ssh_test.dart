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
        if (env['SERVERBOX_TEST_STREAM'] == '1') {
          expect(attempts.last.paneStream, isTrue);
        }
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
        Future<void> burst(String tag, int count) async {
          terminal.textInput(
            "printf '\\033[36mBANNER-%d-█\\033[0m\\n' 1 2 3 4 5 6; "
            'seq -f "$tag-%04g" 1 $count; echo DONE-\$\$-$tag\r',
          );
          await waitFor(
            () => terminal.buffer.getText().contains('DONE-$pid-$tag'),
          );
          final text = terminal.buffer.getText();
          final rows = RegExp(
            '$tag-([0-9]{4})',
          ).allMatches(text).map((m) => int.parse(m[1]!));
          expect(rows, List.generate(count, (i) => i + 1));
          expect(
            text,
            contains(List.generate(6, (i) => 'BANNER-${i + 1}-█').join('\n')),
          );
          expect(text, isNot(contains('%output %')));
        }

        if (attempts.last.paneStream) {
          await burst('BEFORE', 96);
          terminal.resize(132, 32);
          terminal.textInput('echo SIZE-\$(stty size)\r');
          await waitFor(
            () => terminal.buffer.getText().contains('SIZE-32 132'),
          );
          await burst('FAST', 240);
          expect(terminal.buffer.getText(), contains('FIRST-$pid'));
        }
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
        if (attempts.last.paneStream) await burst('AFTER', 240);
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
