import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/terminal.dart';
import 'package:serverbox/mobile_terminal.dart';
import 'package:serverbox/tmux_stream.dart';
import 'package:xterm/xterm.dart';
void main(){
  testWidgets('terminal preview', (tester) async {
    await tester.runAsync(() async {
      final font=File('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf');
      final loader=FontLoader('monospace')..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
      await loader.load();
    });
    await tester.binding.setSurfaceSize(const Size(830,422));
    final key=GlobalKey();
    final focus=FocusNode();
    final t=MobileInputTerminal(maxLines:1000);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:RepaintBoundary(key:key,child:DesktopTerminalView(t,focusNode:focus,fontSize:17)))));
    await tester.pumpAndSettle();
    const logo=[
      '███████╗██████╗ ███████╗███████╗██████╗ ██████╗  ██████╗ ██╗  ██╗',
      '██╔════╝██╔══██╗██╔════╝██╔════╝██╔══██╗██╔══██╗██╔═══██╗╚██╗██╔╝',
      '███████╗██████╔╝█████╗  █████╗  ██║  ██║██████╔╝██║   ██║ ╚███╔╝ ',
      '╚════██║██╔═══╝ ██╔══╝  ██╔══╝  ██║  ██║██╔══██╗██║   ██║ ██╔██╗ ',
      '███████║██║     ███████╗███████╗██████╔╝██████╔╝╚██████╔╝██╔╝ ██╗',
      '╚══════╝╚═╝     ╚══════╝╚══════╝╚═════╝ ╚═════╝  ╚═════╝ ╚═╝  ╚═╝',
    ];
    final rows=[
      'Welcome to Ubuntu 24.04 LTS',
      '',
      '  System load:  0.89                Processes:  287',
      '  Memory usage: 42%                 Users logged in: 1',
      '  Swap usage:   12%',
      '',
      'Last login: Tue Dec 22 20:25:08 2026',
      'admin@demo:~\$ bash update.sh',
      '',
      for (final line in logo) ' '+[for(var i=0;i<line.length;i++) '\x1b[38;5;${[183,147,117,87,51][i*5~/line.length]}m${line[i]}'].join()+'\x1b[0m',
      '',
      ' \x1b[38;5;183mPANEL UPDATER\x1b[0m',
      ' '+'─'*65,
      for(var i=1;i<=240;i++) 'Output row ${i.toString().padLeft(3,"0")}',
    ];
    final wire=utf8.encode('%output %0 '+rows.join('\\015\\012').replaceAll('\x1b','\\033')+'\n');
    final data=await tmuxOutput(Stream.value(wire),resumed:false).join();
    t.write(data);
    await tester.pumpAndSettle();
    final scroll=tester.widget<TerminalView>(find.byType(TerminalView)).scrollController!;
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(t.buffer.getText(),contains('Output row 240'));
    final surface=key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image=await surface.toImage(pixelRatio:1.4);
      final buf=await image.toByteData(format:ui.ImageByteFormat.png);
      File('preview.png').writeAsBytesSync(buf!.buffer.asUint8List());
    });
    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
  });
}
