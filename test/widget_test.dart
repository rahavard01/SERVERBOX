import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/main.dart';
import 'package:serverbox/server.dart';

void main() {
  testWidgets('A new server displays no fabricated metrics', (tester) async {
    final server = Server(id: 'test', name: 'Test server', host: 'example.invalid',
        port: 22, user: 'test', password: 'not-a-real-password');
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
      child: SizedBox(width: 400, height: 310, child: ServerCard(server: server)),
    ))));
    expect(find.text('Test server'), findsOneWidget);
    expect(find.byTooltip('Connecting'), findsOneWidget);
    expect(find.text('Connecting'), findsNothing);
    final gauges=find.byType(ResourceRing);
    expect(gauges,findsNWidgets(3));
    for(final gauge in tester.widgetList<ResourceRing>(gauges)) {
      expect(gauge.value,isNull);
    }
    expect(find.descendant(of:gauges,matching:find.text('—')),findsNWidgets(6));
    expect(find.text('Uptime · —'),findsOneWidget);
    expect(find.textContaining('0.0%'),findsNothing);
    expect(find.textContaining('GiB'),findsNothing);
    expect(tester.takeException(), isNull);
  });
}
