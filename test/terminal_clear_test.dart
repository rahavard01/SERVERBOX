import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/mobile_terminal.dart';
import 'package:serverbox/terminal.dart';
import 'package:xterm/xterm.dart';

void main() {
  test(
    'clear, region scroll, line deletion and reflow keep row anchors valid',
    () {
      final t = MobileInputTerminal(maxLines: 60)..resize(48, 10);
      void check(String sequence) {
        for (var y = 0; y < t.lines.length; y++) {
          final anchor = t.buffer.createAnchor(0, y);
          expect(anchor.attached, isTrue, reason: '$sequence row $y');
          expect(anchor.y, y, reason: '$sequence row $y');
          anchor.dispose();
        }
      }

      for (final seq in [
        '\x1b[H\x1b[2J\x1b[3J',
        '\x1b[2S',
        '\x1b[2S\x1b[3J',
        '\x1b[2T\x1b[999;1H\r\n' + 'new\r\n' * 12,
        '\x1b[2T',
        '\x1b[H\x1b[2M',
        '\x1b[1;5r\x1b[1;1H\x1bM',
        '\x1b[r',
        '\x1b[?1049h',
        '\x1b[?1049l',
      ]) {
        t.write('before\r\n' * 81);
        t.write(seq);
        check(seq);
        t.write('row\r\n' * 80);
        t.resize(51, 12);
        check('resize');
        t.resize(48, 10);
      }
    },
  );

  test('partial erase, regions and alternate screen preserve main history', () {
    final t = MobileInputTerminal(maxLines: 60)..resize(48, 10);
    t.write('keep\r\n' * 40);
    final before = t.buffer.scrollBack;
    expect(before, greaterThan(0));
    for (final sequence in [
      '\x1b[2;1H\x1b[J',
      '\x1b[2;1H\x1b[Jnew output\x1b[H\x1b[K',
      '\x1b[2;1H\x1b[J\x1b[1;3H\x1b[K',
      '\x1b[1;2H\x1b[0J',
      '\x1b[1;5r\x1b[H\x1b[2J\x1b[r',
      '\x1b[?1049h\x1b[H\x1b[J\x1b[2J\x1b[?1049l',
    ]) {
      t.write(sequence);
      expect(t.buffer.scrollBack, before);
      expect(t.lines[0].getText(), startsWith('keep'));
    }
    t.write('\x1b[Hvisible\x1b[3J');
    expect(t.buffer.scrollBack, 0);
    expect(t.lines[0].getText(), startsWith('visible'));
  });

  for (final mobile in [false, true]) {
    testWidgets(
      'full clear removes scrollback and keeps new output selectable (mobile=$mobile)',
      (tester) async {
        final t = MobileInputTerminal(maxLines: 100);
        final focus = FocusNode();
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (_) async => null,
        );
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: mobile
                    ? MobileTerminalView(
                        t,
                        focusNode: focus,
                        fontSize: 14,
                        colored: true,
                      )
                    : DesktopTerminalView(t, focusNode: focus),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final finder = find.byType(TerminalView);
          final controller = tester.widget<TerminalView>(finder).controller!;
          final r = tester.state<TerminalViewState>(finder).renderTerminal;
          Offset at(int x, int y) => r.localToGlobal(
            r.getOffset(CellOffset(x, y)) + Offset(1, r.lineHeight / 2),
          );
          final firstCell = at(0, 0);
          for (final clear in [
            '\r\n\x1b[K\x1b[2d\x1b[J\x1b[H\x1b[K',
            '\x1b[2;1H\x1b[J\x1b[H\x1b[K',
            '\x1b[H\x1b[J',
            '\x1b[1;1H\x1b[0J',
            '\x1b[H\x1b[2J',
            '\x1b[H\x1b[2J\x1b[3J',
          ]) {
            t.write('previous\r\n' * 137);
            await tester.pumpAndSettle();
            final old = await tester.startGesture(
              at(0, t.buffer.scrollBack + 2),
              kind: PointerDeviceKind.mouse,
            );
            await old.moveTo(at(6, t.buffer.scrollBack + 3));
            await tester.pump();
            expect(controller.selection, isNotNull);
            expect(t.buffer.scrollBack, greaterThan(0));
            for (final byte in clear.split('')) {
              t.write(byte);
            }
            expect(t.buffer.scrollBack, 0);
            expect(t.lines.length, t.viewHeight);
            expect(t.buffer.getText(), isNot(contains('previous')));
            t.write('sb> echo hello\r\nhello\r\nsb> ');
            await old.up();
            await tester.pumpAndSettle();
            expect(controller.selection, isNull);
            expect(at(0, 0), firstCell);
            final mouse = await tester.startGesture(
              at(0, 1),
              kind: PointerDeviceKind.mouse,
            );
            await mouse.moveTo(at(5, 1));
            await mouse.up();
            await tester.pumpAndSettle();
            expect(t.buffer.getText(controller.selection!), 'hello');
            t.textInput('x');
            await tester.pump();
            expect(controller.selection, isNull);
          }
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          focus.dispose();
          messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        }
      },
    );
  }
}
