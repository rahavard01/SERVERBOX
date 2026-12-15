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

  for (final mobile in [false, true]) {
    testWidgets(
      'selection follows visible text across repeated clear and split ED3 (mobile=$mobile)',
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
          for (var i = 0; i < 3; i++) {
            t.write('previous\r\n' * 137);
            await tester.pumpAndSettle();
            final old = await tester.startGesture(
              at(0, t.buffer.scrollBack + 2),
              kind: PointerDeviceKind.mouse,
            );
            await old.moveTo(at(6, t.buffer.scrollBack + 3));
            await tester.pump();
            expect(controller.selection, isNotNull);
            t.write('\x1b[H\x1b[2J\x1b[3');
            t.write('Jsb> echo hello\r\nhello\r\nsb> ');
            await old.up();
            await tester.pumpAndSettle();
            expect(controller.selection, isNull);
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
