import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/mobile_terminal.dart';
import 'package:serverbox/terminal.dart';
import 'package:xterm/xterm.dart';

const pasteOn = '\x1b[?2004h', pasteOff = '\x1b[?2004l';

bool inverseAt(Terminal t, String needle) {
  for (var i = 0; i < t.buffer.lines.length; i++) {
    final line = t.buffer.lines[i];
    final start = line.getText().indexOf(needle);
    if (start >= 0) {
      return List.generate(needle.length, (n) => n + start)
          .every((x) => (line.getAttributes(x) & CellAttr.inverse) != 0);
    }
  }
  throw StateError('Missing row: $needle');
}

void main() {
  test('temporary inverse region clears even when long-paste repair falls back', () {
    final t = MobileInputTerminal();
    final sent = <String>[];
    t.onOutput = sent.add;
    t.resize(70, 12);
    t.write('\x1b[7mOLD STYLE\x1b[27m\r\n' + pasteOn + 'sb> ');
    // Tab makes this intentionally ineligible for the full redraw repair.
    t.paste('alpha\n\tbeta');
    t.write('\x1b[7malpha\x1b[27m\r\n');
    for (final byte in '\x1b[7m    beta\x1b[27m'.codeUnits) {
      t.write(String.fromCharCode(byte));
    }
    expect(inverseAt(t, 'alpha'), isTrue);
    expect(inverseAt(t, 'beta'), isTrue);
    final before = t.buffer.getText();
    t.keyInput(TerminalKey.enter);
    expect(t.buffer.getText(), before);
    expect(inverseAt(t, 'alpha'), isFalse);
    expect(inverseAt(t, 'beta'), isFalse);
    t.write('\r\n' + pasteOff + '\x1b[7mREAL STYLE\x1b[27m\r\n' + pasteOn + 'sb> ');
    expect(inverseAt(t, 'OLD STYLE'), isTrue);
    expect(inverseAt(t, 'REAL STYLE'), isTrue);
    expect(sent, ['\x1b[200~alpha\n\tbeta\x1b[201~', '\r']);
  });

  test('late echoed inverse region clears at the parsed mode boundary', () {
    final t = MobileInputTerminal();
    t.resize(70, 12);
    t.write(pasteOn + 'sb> ');
    t.paste('late alpha\n\tlate beta');
    t.keyInput(TerminalKey.enter);
    final raw = '\x1b[7mlate alpha\r\n    late beta\x1b[27m\r\n' +
        pasteOff + '\x1b[7mlate beta result\x1b[27m\r\n';
    for (final byte in raw.codeUnits) {
      t.write(String.fromCharCode(byte));
    }
    expect(inverseAt(t, 'late alpha'), isFalse);
    expect(inverseAt(t, 'late beta'), isFalse);
    expect(inverseAt(t, 'late beta result'), isTrue);
    expect(t.cursor.isInverse, isFalse);
  });

  test('unrelated inverse output is not cleared by a pending paste', () {
    final t = MobileInputTerminal();
    t.write(pasteOn + 'sb> ');
    t.paste('alpha\n\tbeta');
    t.write('\x1b[7munrelated output\x1b[27m\r\n');
    t.keyInput(TerminalKey.enter);
    t.write(pasteOff + '\r\n');
    expect(inverseAt(t, 'unrelated output'), isTrue);
  });

  for (final mobile in [false, true]) {
    testWidgets('wheel selection keeps origin and extends through all retained rows, mobile=$mobile',
        (tester) async {
      final t = MobileInputTerminal(maxLines: 1000);
      final sent = <String>[];
      t.onOutput = sent.add;
      final focus = FocusNode();
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        if (call.method == 'Clipboard.getData') return {'text': 'never-paste-on-wheel'};
        return null;
      });
      try {
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child:
          SizedBox(width: 500, height: 360, child: mobile
              ? MobileTerminalView(t, focusNode: focus, fontSize: 14, colored: true)
              : DesktopTerminalView(t, focusNode: focus))))));
        for (var i = 0; i < 180; i++) { t.write('row-$i alpha beta\r\n'); }
        t.write('sb> ');
        await tester.pumpAndSettle();
        final finder = find.byType(TerminalView);
        final view = tester.widget<TerminalView>(finder);
        final scroll = view.scrollController!, controller = view.controller!;
        scroll.jumpTo(scroll.position.maxScrollExtent);
        await tester.pump();
        final render = tester.state<TerminalViewState>(finder).renderTerminal;
        Offset point(double x, double y) => render.localToGlobal(Offset(x, y));
        final start = point(render.cellSize.width * 8, render.size.height * .75);
        final endpoint = point(render.cellSize.width * 2, render.size.height * .35);
        final mouse = await tester.startGesture(start, kind: PointerDeviceKind.mouse,
            buttons: kPrimaryMouseButton, pointer: 55);
        await mouse.moveTo(endpoint);
        await tester.pump();
        final original = controller.selection!.normalized;
        final anchor = original.end;
        var previous = original.begin.y;
        final offset = scroll.offset;
        // Real pointer-signal events, without moving or releasing the mouse.
        for (var i = 0; i < 12; i++) {
          await tester.sendEventToBinding(PointerScrollEvent(
              kind: PointerDeviceKind.mouse, position: endpoint,
              scrollDelta: const Offset(0, -100)));
          await tester.pump();
          await tester.pump();
          final range = controller.selection!.normalized;
          expect(range.end, anchor, reason: 'Original row must remain fixed');
          expect(range.begin.y, lessThanOrEqualTo(previous));
          previous = range.begin.y;
        }
        expect(scroll.offset, lessThan(offset));
        expect(previous, lessThan(original.begin.y - 10));
        // Scroll all the way back while the mouse remains held.
        scroll.jumpTo(0);
        await tester.pump();
        await tester.pump();
        final range = controller.selection!.normalized;
        expect(range.end, anchor);
        expect(range.begin.y, lessThan(15));
        expect(t.buffer.getText(range).split('\n').length, greaterThan(100));
        // Incoming SSH output must not change the selected starting row.
        t.write('\r\nlive-output\r\nsb> ');
        await tester.pump();
        expect(controller.selection!.normalized.end, anchor);
        await mouse.up();
        await tester.pump();
        await tester.pump();
        expect(controller.selection!.normalized, range);
        if (!mobile) expect(copied, t.buffer.getText(range));
        expect(sent, isEmpty, reason: 'Selection and wheel must not send input to SSH');
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        focus.dispose();
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      }
    });
  }

  testWidgets('middle-click never pastes selected text into the prompt; right-click does',
      (tester) async {
    final t = MobileInputTerminal();
    final sent = <String>[];
    t.onOutput = sent.add;
    final focus = FocusNode();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': 'intentional-paste'};
      return null;
    });
    try {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body:
          DesktopTerminalView(t, focusNode: focus))));
      t.write('alpha beta gamma\r\nsb> ');
      await tester.pumpAndSettle();
      final p = tester.getCenter(find.byType(TerminalView));
      final middle = await tester.startGesture(p, kind: PointerDeviceKind.mouse,
          buttons: kMiddleMouseButton);
      await middle.up();
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
      final right = await tester.startGesture(p, kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton);
      await right.up();
      await tester.pumpAndSettle();
      expect(sent, ['intentional-paste']);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      focus.dispose();
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    }
  });

  testWidgets('mouse double-click selects a word without competing native drag', (tester) async {
    final t = MobileInputTerminal();
    final focus = FocusNode();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
        DesktopTerminalView(t, focusNode: focus))));
    t.write('alpha beta gamma');
    await tester.pumpAndSettle();
    final finder = find.byType(TerminalView);
    final render = tester.state<TerminalViewState>(finder).renderTerminal;
    final point = render.localToGlobal(render.getOffset(CellOffset(7, t.buffer.absoluteCursorY)) +
        Offset(2, render.lineHeight / 2));
    for (var i = 0; i < 2; i++) {
      final mouse = await tester.startGesture(point, kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton);
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 30));
    }
    final c = tester.widget<TerminalView>(finder).controller!;
    expect(t.buffer.getText(c.selection!), 'beta');
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
  });
}
