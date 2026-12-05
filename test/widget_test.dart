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
    expect(find.text('Connecting'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });
}
