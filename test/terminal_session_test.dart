import 'dart:async';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/terminal.dart';
import 'package:serverbox/terminal_connection.dart';
import 'package:serverbox/server.dart';
import 'package:xterm/xterm.dart';

class TestShell extends Fake implements SSHSession {
  final exit = Completer<void>();
  final output = StreamController<Uint8List>();
  final sent = <int>[];
  @override
  Future<void> get done => exit.future;
  @override
  int? get exitCode => null;
  @override
  Stream<Uint8List> get stdout => output.stream;
  @override
  Stream<Uint8List> get stderr => const Stream.empty();
  @override
  void write(Uint8List data) => sent.addAll(data);
  @override
  void resizeTerminal(
    int width,
    int height, [
    int pixelWidth = 0,
    int pixelHeight = 0,
  ]) {}
}

class TestLink extends TerminalConnection {
  TestLink(super.server, super.verify, super.key);
  final opening = Completer<SSHSession>();
  late void Function(ConnectionStep) progress;
  bool closed = false;
  bool timeout = false;
  @override
  Future<SSHSession> open(
    void Function(ConnectionStep) step,
    int width,
    int height,
  ) {
    progress = step;
    return opening.future;
  }

  @override
  Future<void> ping() async {
    if (timeout) throw TimeoutException('test');
  }

  @override
  Future<void> close({bool terminate = false}) async {
    closed = true;
  }
}

class SessionFixture {
  final server = Server(
    id: '1',
    name: 'asiatec',
    host: '192.0.2.10',
    port: 22,
    user: 'root',
    password: 'no-display',
  );
  final links = <TestLink>[];
  late final hub = TerminalHub(
    connect: (s, v, k) {
      final link = TestLink(s, v, k);
      links.add(link);
      return link;
    },
  );
  Widget app({bool mobile = false, bool detail = false}) => MaterialApp(
    home: Scaffold(
      body: TerminalWorkspace(
        hub: hub,
        servers: [server],
        server: detail ? server : null,
        mobile: mobile,
      ),
    ),
  );
}

void main() {
  for (final mobile in [true, false]) {
    testWidgets(
      'offline picker opens immediately, one retry then manual recovery mobile=$mobile',
      (tester) async {
        final f = SessionFixture();
        addTearDown(f.hub.dispose);
        await tester.binding.setSurfaceSize(
          mobile ? const Size(360, 680) : const Size(980, 710),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        f.server.busy = true;
        await tester.pumpWidget(f.app(mobile: mobile));
        await tester.tap(find.text('New session'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('asiatec'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final warning = find.byIcon(Icons.error);
        expect(warning, findsNothing);
        expect(find.text('Connecting'), findsOneWidget);
        expect(find.byType(TerminalView), findsNothing);
        final tab = f.hub.sessions.single;
        final shell = TestShell();
        f.links.single.opening.complete(shell);
        await tester.pumpAndSettle();
        expect(find.byType(TerminalView), findsOneWidget);
        tab.terminal.textInput('first');
        shell.output.addError(StateError('offline'));
        shell.exit.complete();
        await tester.pump();
        await tester.pump();
        expect(f.links.length, 2);
        expect(find.text('Reconnecting'), findsOneWidget);
        expect(warning, findsOneWidget);
        expect(f.links.first.closed, isTrue);
        f.links.last.opening.completeError(StateError('private error'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(hours: 1));
        expect(f.links.length, 2);
        expect(find.text('Retry'), findsOneWidget);
        expect(warning, findsOneWidget);
        expect(find.textContaining('private error'), findsNothing);
        await tester.tap(find.text('Retry'));
        await tester.pump();
        expect(f.links.length, 3);
        final replacement = TestShell();
        f.links.last.opening.complete(replacement);
        await tester.pumpAndSettle();
        expect(f.hub.sessions.single, same(tab));
        expect(warning, findsNothing);
        expect(find.byType(TerminalView), findsOneWidget);
        expect(replacement.sent, isEmpty);
        tab.terminal.textInput('second');
        expect(replacement.sent, 'second'.codeUnits);
        expect(shell.sent, 'first'.codeUnits);
        await tester.tap(find.byTooltip('Close session'));
        await tester.pumpAndSettle();
        expect(find.text('New session'), findsOneWidget);
        expect(f.links.last.closed, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'selected borders match in strength and only Windows labels move',
    (tester) async {
      for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
        for (final brightness in Brightness.values) {
          final theme = ThemeData(platform: platform, brightness: brightness);
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Row(
                  children: [
                    for (final label in ['test', 'آسیاتک'])
                      SessionTabChip(
                        label: label,
                        selected: true,
                        disconnected: label == 'test',
                        onSelect: () {},
                        onClose: () {},
                      ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final chips = find.byType(SessionTabChip);
          for (var i = 0; i < 2; i++) {
            final chip = chips.at(i);
            final label = find.descendant(
              of: chip,
              matching: find.byType(Text),
            );
            final close = find.descendant(
              of: chip,
              matching: find.byIcon(Icons.close),
            );
            final surface = find
                .descendant(of: chip, matching: find.byType(Material))
                .first;
            final shape =
                tester.widget<Material>(surface).shape!
                    as RoundedRectangleBorder;
            expect(shape.side.color.a, closeTo(110 / 255, 0.001));
            expect(
              tester.getCenter(label).dy - tester.getCenter(close).dy,
              platform == TargetPlatform.windows ? -1.5 : 0.0,
            );
            expect(tester.getCenter(close).dy, tester.getCenter(surface).dy);
          }
          expect(tester.widget<Icon>(find.byIcon(Icons.error)).color!.a, 1.0);
        }
      }
    },
  );

  testWidgets('failed background tab marks only its own session', (
    tester,
  ) async {
    final f = SessionFixture();
    addTearDown(f.hub.dispose);
    await tester.pumpWidget(f.app(detail: true));
    await tester.pump();
    await tester.tap(find.byTooltip('New session'));
    await tester.pump();
    f.links.first.opening.completeError(StateError('offline'));
    f.links.last.opening.complete(TestShell());
    await tester.pumpAndSettle();

    final chip = find.byType(SessionTabChip).first;
    final warning = find.descendant(
      of: chip,
      matching: find.byIcon(Icons.error),
    );
    final close = find.byTooltip('Close session').first;
    final label = find.descendant(of: chip, matching: find.text('asiatec'));
    final surface = find
        .descendant(of: chip, matching: find.byType(Material))
        .first;
    final scheme = Theme.of(tester.element(chip)).colorScheme;
    expect(tester.getSize(surface).height, 32);
    expect(tester.widget<Material>(surface).color, scheme.surfaceContainerLow);
    expect(tester.getCenter(warning).dx, lessThan(tester.getCenter(label).dx));
    expect(tester.getCenter(close).dx, greaterThan(tester.getCenter(label).dx));
    expect(find.byIcon(Icons.error), findsOneWidget);
    expect(find.text('Retry'), findsNothing);

    await tester.tap(warning);
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    final selected = tester.widget<Material>(surface);
    expect(
      selected.color,
      Color.alphaBlend(
        Colors.red.shade800.withAlpha(40),
        scheme.surfaceContainerLow,
      ),
    );
    expect(
      (selected.shape! as RoundedRectangleBorder).side.color,
      Colors.red.shade800.withAlpha(110),
    );
    expect(tester.widget<Icon>(warning).color, Colors.red.shade800);
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(f.hub.sessions.length, 1);
    expect(find.byIcon(Icons.error), findsNothing);
    expect(find.byType(TerminalView), findsOneWidget);
    await tester.tap(find.byTooltip('Close session'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'detail tabs open concurrently, stay reachable and keep plus fixed at overflow',
    (tester) async {
      final f = SessionFixture();
      addTearDown(f.hub.dispose);
      await tester.binding.setSurfaceSize(const Size(430, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(f.app(detail: true));
      await tester.pump();
      expect(f.links.length, 1);
      final plus = find.byTooltip('New session');
      final start = tester.getCenter(plus).dx;
      for (var i = 1; i <= 7; i++) {
        await tester.tap(plus);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('asiatec ($i)').hitTestable(), findsOneWidget);
      }
      expect(f.links.length, 8);
      expect(find.textContaining('Shell '), findsNothing);
      final edge = tester.getCenter(plus);
      expect(edge.dx, greaterThan(start));
      final last = find.text('asiatec (7)');
      await tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: tester.getCenter(last),
          scrollDelta: const Offset(0, -3000),
        ),
      );
      await tester.pump();
      expect(find.text('asiatec').first.hitTestable(), findsOneWidget);
      expect(tester.getCenter(plus), edge);
      await tester.tap(find.text('asiatec').first);
      await tester.pump();
      await tester.tap(find.byTooltip('Close session').first);
      await tester.pump();
      expect(f.links.first.closed, isTrue);
      f.links.first.opening.complete(TestShell());
      await tester.pump();
      expect(f.hub.sessions.length, 7);
      expect(f.links.length, 8);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'watchdog handles a silent socket and ignores a late completion',
    (tester) async {
      final f = SessionFixture();
      addTearDown(f.hub.dispose);
      final tab = f.hub.start(f.server)!;
      final shell = TestShell();
      f.links.single
        ..timeout = true
        ..opening.complete(shell);
      await tester.pump();
      await tester.pump(const Duration(seconds: 11));
      expect(f.links.length, 2);
      shell.exit.complete();
      await tester.pump();
      expect(tab.state, SessionState.reconnecting);
      f.hub.remove(tab);
      f.links.last.opening.completeError(StateError('late'));
      await tester.pump();
      expect(f.hub.sessions, isEmpty);
      expect(f.links.length, 2);
    },
  );
}
