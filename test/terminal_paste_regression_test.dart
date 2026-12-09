import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/mobile_terminal.dart';
import 'package:serverbox/terminal.dart';
import 'package:xterm/xterm.dart';

const bracketOn = '\x1b[?2004h';
const bracketStart = '\x1b[200~';
const bracketEnd = '\x1b[201~';

List<String> physicalLines(Terminal t) => [
  for (var i = 0; i < t.buffer.lines.length; i++)
    t.buffer.lines[i].getText().trimRight(),
];

void expectOneLine(Terminal t, String line) {
  expect(physicalLines(t).where((s) => s == line), hasLength(1),
      reason: 'Missing, duplicated or overwritten terminal row: $line');
}

void writeFragmented(Terminal t, String text) {
  for (var i = 0; i < text.length; i += 7) {
    t.write(text.substring(i, (i + 7).clamp(0, text.length)));
  }
}

void main() {
  test('clipboard CRLF and bracketed paste produce one input event', () {
    final t = MobileInputTerminal();
    final sent = <String>[];
    final events = <TerminalUserInputKind>[];
    t.onOutput = sent.add;
    t.addUserInputListener(events.add);
    t.write(bracketOn);
    t.paste("alpha\r\nbeta\n\tgamma");
    expect(sent, [bracketStart + "alpha\nbeta\n\tgamma" + bracketEnd]);
    expect(events, [TerminalUserInputKind.paste]);
    expect(t.keyInput(TerminalKey.enter), isTrue);
    expect(sent, [bracketStart + "alpha\nbeta\n\tgamma" + bracketEnd, '\r']);
    expect(events, [TerminalUserInputKind.paste, TerminalUserInputKind.key]);
    t.paste('');
    expect(sent, hasLength(2));
    t.write('\x1b[?2004l');
    t.paste('one\r\ntwo');
    expect(sent.last, 'one\ntwo');
    expect(events.last, TerminalUserInputKind.paste);
    expect(events, hasLength(3));
  });

  for (final isMobile in [false, true]) {
    testWidgets('multiline paste then Enter redraws existing rows in place, mobile=$isMobile',
        (tester) async {
      final t = MobileInputTerminal(maxLines: 1000);
      final focus = FocusNode();
      final sent = <String>[];
      final resize = <(int, int)>[];
      t.onOutput = sent.add;
      t.onResize = (w, h, pw, ph) => resize.add((w, h));
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const lines = ["cat >/dev/null <<'END'", 'alpha', 'beta', 'gamma', 'END'];
      const pasted = "cat >/dev/null <<'END'\r\nalpha\r\nbeta\r\ngamma\r\nEND";
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return {'text': pasted};
        return null;
      });
      try {
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
          child: SizedBox(width: 650, height: 550,
            child: isMobile
                ? MobileTerminalView(t, focusNode: focus, fontSize: 14, colored: true)
                : DesktopTerminalView(t, focusNode: focus))))));
        await tester.pumpAndSettle();
        if (isMobile) {
          await tester.tap(find.byTooltip('Show keyboard'));
          await tester.pumpAndSettle();
        } else {
          focus.requestFocus();
          await tester.pump();
        }
        final view = tester.widget<TerminalView>(find.byType(TerminalView));
        final scroll = view.scrollController!;
        final controller = view.controller!;
        for (var i = 0; i < 80; i++) {
          t.write('history-$i\r\n');
        }
        t.write(bracketOn + 'sb> ');
        await tester.pumpAndSettle();
        scroll.jumpTo(0);
        controller.setSelection(t.buffer.createAnchor(0, 0), t.buffer.createAnchor(4, 0));
        await tester.pump();
        if (isMobile) {
          await tester.tap(find.byTooltip('Paste'));
        } else {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft, platform: 'windows');
          await tester.sendKeyEvent(LogicalKeyboardKey.keyV, platform: 'windows');
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft, platform: 'windows');
        }
        await tester.pumpAndSettle();
        expect(sent, [bracketStart + lines.join('\n') + bracketEnd]);
        expect(controller.selection, isNull);
        expect(scroll.offset, scroll.position.maxScrollExtent);
        writeFragmented(t, '\x1b[7m' + lines.join('\x1b[27m\r\n\r\x1b[7m') + '\x1b[27m');
        await tester.pumpAndSettle();
        expectOneLine(t, 'sb> ' + lines.first);
        for (final line in lines.skip(1)) { expectOneLine(t, line); }
        controller.setSelection(t.buffer.createAnchor(0, t.buffer.absoluteCursorY),
            t.buffer.createAnchor(3, t.buffer.absoluteCursorY));
        await tester.pump();
        resize.clear();
        final before = physicalLines(t);
        if (isMobile) {
          await tester.testTextInput.receiveAction(TextInputAction.done);
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'windows');
        }
        await tester.pump();
        expect(sent, [bracketStart + lines.join('\n') + bracketEnd, '\r']);
        expect(controller.selection, isNull);
        expect(physicalLines(t), before);
        expect(resize, isEmpty, reason: 'Input must not resize the PTY');
        writeFragmented(t, '\x1b[4A\r' + 'sb> ' +
            lines.join('\r\n\r') + '\r\n' + '\x1b[?2004l' +
            'SB_EXEC_OK\r\n' + bracketOn + 'sb> ');
        await tester.pumpAndSettle();
        expectOneLine(t, 'sb> ' + lines.first);
        for (final line in lines.skip(1)) { expectOneLine(t, line); }
        expectOneLine(t, 'SB_EXEC_OK');
        expect(scroll.offset, scroll.position.maxScrollExtent);
        expect(resize, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        focus.dispose();
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      }
    });
  }

  final fixture = File('test/.readline-paste.json');
  test('actual Bash PTY paste/Enter redisplay preserves complete command rows', () {
    final fixtures = jsonDecode(fixture.readAsStringSync()) as List<dynamic>;
    expect(fixtures, hasLength(2));
    for (final item in fixtures) {
      final f = item as Map<String, dynamic>;
      final t = MobileInputTerminal(maxLines: 1000);
      t.resize(f['width'] as int, f['height'] as int);
      final sent = <String>[];
      t.onOutput = sent.add;
      writeFragmented(t, f['initial'] as String);
      expect(t.bracketedPasteMode, isTrue);
      final script = f['script'] as String;
      t.paste(script.replaceAll('\n', '\r\n'));
      expect(sent, [bracketStart + script + bracketEnd]);
      writeFragmented(t, f['pasted'] as String);
      final rows = (f['rows'] as List).cast<String>();
      for (final row in rows) { expectOneLine(t, row); }
      t.keyInput(TerminalKey.enter);
      expect(sent, [bracketStart + script + bracketEnd, '\r']);
      writeFragmented(t, f['accepted'] as String);
      for (final row in rows) { expectOneLine(t, row); }
      expectOneLine(t, 'SB_HEREDOC');
      expectOneLine(t, 'SB_RUN_OK');
      expect(physicalLines(t).lastWhere((s) => s.isNotEmpty), 'SB_PROMPT>');
    }
  }, skip: fixture.existsSync() ? false : 'Real Bash PTY fixture is generated in Linux CI');
}
