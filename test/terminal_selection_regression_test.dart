import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/mobile_terminal.dart';
import 'package:serverbox/terminal.dart';
import 'package:xterm/xterm.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  String clipboard = '';
  setUp(() {
    clipboard = '';
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String;
      }
      if (call.method == 'Clipboard.getData') return {'text': clipboard};
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

  Widget desktop(Terminal terminal, FocusNode focus) => MaterialApp(
      home: Scaffold(body: Center(child: SizedBox(width: 500, height: 260,
          child: DesktopTerminalView(terminal, focusNode: focus)))));
  Widget mobile(MobileInputTerminal terminal, FocusNode focus) => MaterialApp(
      home: Scaffold(body: Center(child: SizedBox(width: 390, height: 500,
          child: MobileTerminalView(terminal, focusNode: focus,
              fontSize: 14, colored: true)))));
  final finder = find.byType(TerminalView);
  TerminalView widget(WidgetTester tester) => tester.widget<TerminalView>(finder);
  TerminalViewState state(WidgetTester tester) => tester.state<TerminalViewState>(finder);
  void fill(Terminal terminal) {
    for (var i = 0; i < 100; i++) {
      terminal.write('alpha beta gamma $i\r\n');
    }
  }
  void selectFirst(Terminal terminal, TerminalController controller) {
    controller.setSelection(terminal.buffer.createAnchor(0, 0),
        terminal.buffer.createAnchor(5, 0));
  }

  for (final plain in [true, false]) {
    testWidgets('desktop actual key input clears selection, plain=$plain', (tester) async {
      final terminal = plain ? Terminal(maxLines: 1000) : MobileInputTerminal(maxLines: 1000);
      final output = <String>[];
      terminal.onOutput = output.add;
      final focus = FocusNode();
      await tester.pumpWidget(desktop(terminal, focus));
      fill(terminal);
      await tester.pumpAndSettle();
      focus.requestFocus();
      await tester.pump();
      final controller = widget(tester).controller!;
      final scroll = widget(tester).scrollController!;
      for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.backspace,
        LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.escape, LogicalKeyboardKey.tab,
        LogicalKeyboardKey.delete, LogicalKeyboardKey.keyA]) {
        scroll.jumpTo(0);
        selectFirst(terminal, controller);
        await tester.pump();
        final before = output.length;
        await tester.sendKeyEvent(key, character: key == LogicalKeyboardKey.keyA ? 'a' : null,
            platform: 'windows');
        await tester.pump();
        expect(output.length, greaterThan(before), reason: 'PTY input for $key');
        expect(controller.selection, isNull, reason: 'Clear selection for $key');
        expect(scroll.offset, scroll.position.maxScrollExtent);
      }
      scroll.jumpTo(0);
      selectFirst(terminal, controller);
      await tester.pump();
      final selected = controller.selection!.normalized;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft, platform: 'windows');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft, platform: 'windows');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'windows');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft, platform: 'windows');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft, platform: 'windows');
      await tester.pump();
      expect(clipboard, 'alpha');
      expect(controller.selection!.normalized, selected);
      expect(scroll.offset, 0);
      terminal.write('\x1b[6n'); // A terminal response is not a user keystroke.
      await tester.pump();
      expect(controller.selection!.normalized, selected);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft, platform: 'windows');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'windows');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft, platform: 'windows');
      await tester.pump();
      expect(controller.selection, isNull);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft, platform: 'windows');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'windows');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft, platform: 'windows');
      expect(output.last, '\x03');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      focus.dispose();
    });
  }

  for (final isMobile in [false, true]) {
    testWidgets('fresh mouse press recovers orphaned drag and edge scroll, mobile=$isMobile',
        (tester) async {
      final terminal = MobileInputTerminal(maxLines: 1000);
      final focus = FocusNode();
      await tester.pumpWidget(isMobile ? mobile(terminal, focus) : desktop(terminal, focus));
      fill(terminal);
      await tester.pumpAndSettle();
      final scroll = widget(tester).scrollController!;
      final controller = widget(tester).controller!;
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      final render = state(tester).renderTerminal;
      Offset p(double x, double y) => render.localToGlobal(Offset(x, y));
      final start = p(render.cellSize.width * 4, render.size.height / 2);
      final edge = p(render.cellSize.width * 2, 2);
      final old = await tester.startGesture(start, kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton, pointer: 41);
      await old.moveTo(edge);
      await tester.pump();
      final initial = scroll.offset;
      expect(controller.selection, isNotNull);
      await tester.pump(const Duration(milliseconds: 120));
      expect(scroll.offset, initial);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(scroll.offset, lessThan(initial));
      // No up or cancel was delivered for the old pointer. A fresh press
      // must take ownership rather than forcing a terminal restart.
      final fresh = await tester.startGesture(start, kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton, pointer: 42);
      await fresh.moveTo(p(render.cellSize.width * 9, render.size.height / 2));
      await tester.pump();
      final freshRange = controller.selection!.normalized;
      expect(freshRange.begin.y, freshRange.end.y);
      await old.up();
      await tester.pump();
      expect(controller.selection!.normalized, freshRange);
      await fresh.moveTo(edge);
      await tester.pump();
      for (var i = 0; i < 180; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(scroll.offset, scroll.position.minScrollExtent);
      expect(controller.selection!.normalized.begin.y, 0);
      await fresh.up();
      await tester.pump();
      final range = controller.selection!.normalized;
      final stopped = scroll.offset;
      await tester.pump(const Duration(milliseconds: 400));
      expect(scroll.offset, stopped);
      expect(controller.selection!.normalized, range);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      focus.dispose();
    });
  }

  testWidgets('Android IME insert, delete and done clear selection but copy does not',
      (tester) async {
    final terminal = MobileInputTerminal(maxLines: 1000);
    final output = <String>[];
    terminal.onOutput = output.add;
    final focus = FocusNode();
    await tester.pumpWidget(mobile(terminal, focus));
    fill(terminal);
    await tester.pumpAndSettle();
    final controller = widget(tester).controller!;
    final scroll = widget(tester).scrollController!;
    await tester.tap(find.byTooltip('Show keyboard'));
    await tester.pumpAndSettle();
    expect(state(tester).hasInputConnection, isTrue);
    scroll.jumpTo(0);
    selectFirst(terminal, controller);
    await tester.pump();
    await tester.tap(find.byTooltip('Copy selection'));
    await tester.pump();
    expect(clipboard, 'alpha');
    expect(controller.selection, isNotNull);
    expect(scroll.offset, 0);
    for (final action in <VoidCallback>[
      () => tester.testTextInput.updateEditingValue(const TextEditingValue(
          text: '  Z', selection: TextSelection.collapsed(offset: 3))),
      () => tester.testTextInput.updateEditingValue(const TextEditingValue(
          text: ' ', selection: TextSelection.collapsed(offset: 1))),
    ]) {
      scroll.jumpTo(0);
      selectFirst(terminal, controller);
      await tester.pump();
      final before = output.length;
      action();
      await tester.pump();
      expect(output.length, greaterThan(before));
      expect(controller.selection, isNull);
      expect(scroll.offset, scroll.position.maxScrollExtent);
    }
    scroll.jumpTo(0);
    selectFirst(terminal, controller);
    await tester.pump();
    final before = output.length;
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(output.length, greaterThan(before));
    expect(controller.selection, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
  });

  testWidgets('Android initial long-press selection expands through history at inner edge',
      (tester) async {
    final terminal = MobileInputTerminal(maxLines: 1000);
    final focus = FocusNode();
    await tester.pumpWidget(mobile(terminal, focus));
    fill(terminal);
    await tester.pumpAndSettle();
    final scroll = widget(tester).scrollController!;
    final controller = widget(tester).controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    final render = state(tester).renderTerminal;
    final start = render.localToGlobal(Offset(render.cellSize.width * 2,
        render.size.height / 2));
    final edge = render.localToGlobal(Offset(render.cellSize.width * 2, 2));
    final finger = await tester.startGesture(start, kind: PointerDeviceKind.touch);
    await tester.pump(const Duration(milliseconds: 600));
    expect(controller.selection, isNotNull);
    final first = controller.selection!.normalized;
    expect(first.isCollapsed, isFalse);
    await finger.moveTo(edge);
    await tester.pump();
    final initial = scroll.offset;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(scroll.offset, lessThan(initial));
    expect(controller.selection!.normalized.begin.y, lessThan(first.begin.y));
    expect(controller.selection!.normalized.end, first.end);
    await finger.up();
    await tester.pump();
    final stopped = scroll.offset;
    await tester.pump(const Duration(milliseconds: 400));
    expect(scroll.offset, stopped);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
  });
}
