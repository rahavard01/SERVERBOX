import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/main.dart';
import 'package:serverbox/preferences.dart';
import 'package:serverbox/scripts.dart';
import 'package:serverbox/processes.dart';
import 'package:xterm/xterm.dart';
import 'package:serverbox/terminal.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(()=>FlutterSecureStorage.setMockInitialValues({}));
  test('window remains inside taskbar-excluded monitor area even after monitor removal',(){
    const area=Rect.fromLTWH(0,0,1024,600);
    final bounds=fitWindow(area,const Rect.fromLTWH(2000,-500,1600,900));
    expect(bounds.left,greaterThanOrEqualTo(area.left));
    expect(bounds.right,lessThanOrEqualTo(area.right));
    expect(bounds.top,greaterThanOrEqualTo(area.top));
    expect(bounds.bottom,lessThanOrEqualTo(area.bottom));
  });
  test('settings and saved scripts survive a new instance',()async{
    final prefs=Preferences()..theme=ThemeMode.light..interval=15..font=18;
    await prefs.save();
    final restored=Preferences();await restored.load();
    expect(restored.theme,ThemeMode.light);expect(restored.interval,15);expect(restored.font,18);
    final lib=ScriptLibrary();await lib.save(const SavedScript('1','Check disk','df -h'));
    final again=ScriptLibrary();await again.load();
    expect(again.scripts.single.command,'df -h');
    await again.save(const SavedScript('1','Check memory','free -h'));
    expect(again.scripts.single.command,'free -h');
    await again.remove(again.scripts.single);expect(again.scripts,isEmpty);
    lib.dispose();again.dispose();prefs.dispose();restored.dispose();
  });
  test('process parser retains command arguments and interval CPU',(){
    final rows=parseProcesses('CPU\t42\t12.5\nPROCESSES\n42 1 root 2.5 2048 01:12 S nginx nginx: worker process\n43 42 root 0.1 512 00:01 R sh sh -c test\n');
    expect(rows.length,2);expect(rows.first.cpu,12.5);expect(rows.first.command,'nginx: worker process');expect(rows.first.rss,2048);expect(rows.last.cpu,isNull);
  });
  testWidgets('terminal view delivers typed characters and enter to shell output', (tester)async{
    final output=StringBuffer();
    final terminal=Terminal()..onOutput=output.write;
    final focus=FocusNode();
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:DesktopTerminalView(terminal,focusNode:focus,autofocus:true))));
    focus.requestFocus();await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA,character:'a',platform:'windows');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter,platform:'windows');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp,platform:'windows');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab,platform:'windows');
    expect(output.toString(),contains('a'));
    expect(output.toString(),contains('\r'));
    expect(output.toString(),contains('\x1b[A'));
    expect(output.toString(),contains('\t'));
    await tester.pumpWidget(const SizedBox.shrink());focus.dispose();
  });
  testWidgets('main navigation works with no servers at compact size and both themes',(tester)async{
    await tester.binding.setSurfaceSize(const Size(1000,620));
    final prefs=Preferences();
    await tester.pumpWidget(ServerBox(preferences:prefs));
    await tester.pumpAndSettle();
    expect(find.text('Connect your first server'),findsOneWidget);
    expect(find.text('Search servers'),findsNothing);
    for(final item in ['Online servers','Batch scripts','Terminals','File manager','Groups','Settings']){
      final target=find.text(item).first;
      await tester.ensureVisible(target);await tester.tap(target);await tester.pumpAndSettle();
      expect(tester.takeException(),isNull,reason:'Page: $item');
    }
    prefs.change(()=>prefs.theme=ThemeMode.light);
    await tester.pumpAndSettle();
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    prefs.dispose();await tester.binding.setSurfaceSize(null);
  });
}
