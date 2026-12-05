import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/main.dart';
import 'package:serverbox/server.dart';
import 'package:serverbox/metrics.dart';

Future<void> loadFont(String family, String path) async {
  final file = File(path);
  if (!file.existsSync()) return;
  final loader = FontLoader(family)..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  await loader.load();
}

List<Server> fixtures() {
  final now = DateTime.utc(2026,12,5,16,0);
  return List.generate(6, (i) {
    final s = Server(id: 'demo-$i', name: ['Frankfurt • Edge','Amsterdam • Core','Paris • Gateway','London • Edge','New York • Core','Singapore • Backup'][i],
      host: '192.0.2.${10+i}', port: 22, user: 'admin', password: '', group: i < 4 ? 'Europe' : 'Global');
    if (i == 5) { s.error = 'Connection unavailable'; return s; }
    final ram = 8589934592, disk = 107374182400;
    s.previous = Sample(10000, 7000, ram, 4800000000, disk, 42000000000, 15000000000, 7800000000, 1230000, .62, now.subtract(const Duration(seconds:8)));
    s.sample = Sample(11000, 7000 + [780,565,320,840,650][i], ram, 4900000000 - i*600000000, disk, 43000000000+i*5300000000, 15015000000+i*1000000, 7804500000+i*2000000, 1230008, .85+i*.17, now);
    for (var k=0;k<42;k++) {
      s.history.add((15 + ((k*17+i*13)%28) + (k%7==0 ? 20 : 0)).toDouble());
      s.ramHistory.add(45.0+i*7+(k%9)*.5);
      s.diskHistory.add(40.0+i*5+k*.05);
      s.rxHistory.add(800000.0+((k*19+i*8)%13)*190000);
      s.txHistory.add(300000.0+((k*11+i*3)%17)*100000);
    }
    return s;
  });
}
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Capture real desktop UI with fixture data', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440,1000));
    tester.view.devicePixelRatio = 1;
    await tester.runAsync(() async {
      await loadFont('Segoe UI', '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
      await loadFont('MaterialIcons', '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    });
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key:key, child: ServerBox(previewServers: fixtures())));
    await tester.pumpAndSettle();
    Future<void> capture(String name) async {
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio:1);
        final data = await image.toByteData(format:ui.ImageByteFormat.png);
        final dir = Directory('screenshots')..createSync(recursive:true);
        File('${dir.path}/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
    }
    await capture('01-dashboard-dark');
    await tester.tap(find.text('Light theme'));
    await capture('02-dashboard-light');
    await tester.tap(find.text('Dark theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Frankfurt • Edge'));
    await capture('03-server-overview');
    await tester.tap(find.text('Terminal').last);
    await capture('04-terminal');
    await tester.tap(find.text('Files').last);
    await capture('05-sftp');
    await tester.tap(find.text('Docker').last);
    await capture('06-docker');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.binding.setSurfaceSize(null);
    tester.view.resetDevicePixelRatio();
  });
}
