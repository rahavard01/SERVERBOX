import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/connection_panel.dart';
import 'package:serverbox/terminal_connection.dart';
import 'package:serverbox/terminal_surface.dart';
import 'package:xterm/xterm.dart';
import 'terminal_session_test.dart';

void main() {
  for (final mobile in [true, false]) {
    testWidgets(
      'one terminal rectangle for progress, success, error and Retry mobile=$mobile',
      (tester) async {
        final f = SessionFixture();
        addTearDown(f.hub.dispose);
        await tester.binding.setSurfaceSize(
          mobile ? const Size(375, 720) : const Size(1100, 760),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(f.app(mobile: mobile));
        Color? fill(Finder button) => tester
            .widgetList<Material>(
              find.descendant(of: button, matching: find.byType(Material)),
            )
            .first
            .color;
        final initial = fill(find.bySubtype<FilledButton>());
        expect(initial, isNotNull);
        await tester.tap(find.text('New session'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('asiatec'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final surface = find.byType(TerminalSurface);
        final panel = find.byType(ConnectionPanel);
        final rect = tester.getRect(surface);
        expect(tester.getRect(panel), rect);
        expect(
          find.descendant(of: panel, matching: find.byType(Card)),
          findsNothing,
        );
        expect(
          fill(
            find.ancestor(
              of: find.byIcon(Icons.add),
              matching: find.bySubtype<IconButton>(),
            ),
          ),
          initial,
        );
        if (mobile) {
          expect(find.byTooltip('Paste'), findsOneWidget);
          expect(find.text('CTRL').hitTestable(), findsNothing);
        }
        final first = f.links.single;
        final line = find.byKey(const ValueKey('step-line-0'));
        expect(tester.getSize(line).height, 0);
        first.progress(ConnectionStep.auth);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 85));
        final partial = tester.getSize(line).height;
        expect(partial, greaterThan(0));
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.getSize(line).height, greaterThan(partial));
        expect(
          tester.getCenter(line).dx,
          closeTo(tester.getCenter(find.byIcon(Icons.check_circle)).dx, 0.01),
        );
        expect(
          tester.widget<Icon>(find.byIcon(Icons.check_circle)).color,
          const Color(0xff38d4a5),
        );
        first.progress(ConnectionStep.shell);
        await tester.pump();
        expect(find.byIcon(Icons.check_circle), findsNWidgets(2));
        first.progress(ConnectionStep.initialize);
        await tester.pump();
        final shell = TestShell();
        first.opening.complete(shell);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Connected'), findsOneWidget);
        expect(find.byIcon(Icons.check_circle), findsNWidgets(5));
        expect(tester.getRect(panel), rect);
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        expect(tester.getRect(find.byType(TerminalView)), rect);
        shell.exit.complete();
        await tester.pump();
        await tester.pump();
        expect(find.text('Reconnecting'), findsOneWidget);
        expect(tester.getRect(panel), rect);
        f.links.last.progress(ConnectionStep.auth);
        f.links.last.opening.completeError(StateError('rejected'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Icon>(find.byIcon(Icons.cancel)).color,
          const Color(0xffff706e),
        );
        expect(tester.getRect(panel), rect);
        await tester.tap(find.text('Retry'));
        await tester.pump();
        await tester.pump();
        expect(find.byIcon(Icons.cancel), findsNothing);
        expect(tester.getSize(line).height, 0);
        expect(tester.getRect(panel), rect);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'loss during the success transition immediately restores the panel',
    (tester) async {
      final f = SessionFixture();
      addTearDown(f.hub.dispose);
      await tester.pumpWidget(f.app(detail: true, mobile: true));
      await tester.pump();
      final shell = TestShell();
      f.links.single.opening.complete(shell);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Connected'), findsOneWidget);
      shell.exit.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text('Reconnecting'), findsOneWidget);
      expect(find.byType(TerminalView), findsNothing);
      f.links.last.opening.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'compact mobile viewport keeps retry reachable with a long name and large text',
    (tester) async {
      final f = SessionFixture();
      addTearDown(f.hub.dispose);
      await tester.binding.setSurfaceSize(const Size(320, 128));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 1.35;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      f.server.name = 'A very long profile name that should use ellipsis';
      await tester.pumpWidget(f.app(detail: true, mobile: true));
      await tester.pump();
      f.links.single.opening.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Retry'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(f.links.length, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
