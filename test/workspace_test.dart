import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:serverbox/anchored_select.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/main.dart';
import 'package:serverbox/server.dart';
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
    final prefs=Preferences()..theme=ThemeMode.light..interval=15..font=18..groups=['Europe'];
    await prefs.save();
    final restored=Preferences();await restored.load();
    expect(restored.theme,ThemeMode.light);expect(restored.interval,15);expect(restored.font,18);expect(restored.groups,['Europe']);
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
    expect(find.text('Search servers'),findsOneWidget);
    expect(find.textContaining('Auto-refresh'),findsNothing);
    expect(find.text('Online servers'),findsNothing);
    await tester.tap(find.text('Online'));await tester.pumpAndSettle();
    expect(find.text('Online servers'),findsOneWidget);
    await tester.tap(find.text('Overview').first);await tester.pumpAndSettle();
    for(final item in ['Batch scripts','Terminals','File manager','Groups','Settings']){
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
  testWidgets('anchored selector opens below its button and selects an option',(tester)async{
    String selected='All groups';
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Align(alignment:Alignment.topLeft,child:Padding(padding:const EdgeInsets.all(24),child:StatefulBuilder(builder:(context,update)=>AnchoredSelect<String>(label:selected,options:const [SelectOption('All groups','All groups'),SelectOption('Europe','Europe')],onSelected:(v)=>update(()=>selected=v))))))));
    final button=find.text('All groups').first;
    final bottom=tester.getBottomLeft(find.byType(AnchoredSelect<String>)).dy;
    await tester.tap(button);await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Europe')).dy,greaterThan(bottom));
    final row=find.ancestor(of:find.text('Europe'),matching:find.byType(MenuItemButton)).first;
    expect(tester.getSize(row).height,48);
    expect(tester.getSize(row).width,tester.getSize(find.byType(AnchoredSelect<String>)).width);
    final style=tester.widget<MenuItemButton>(row).style!;
    final shape=style.shape!.resolve({WidgetState.hovered}) as RoundedRectangleBorder;
    expect(shape.borderRadius,BorderRadius.zero);
    final menu=tester.widget<MenuAnchor>(find.byType(MenuAnchor).first);
    expect(menu.style!.padding!.resolve({}),EdgeInsets.zero);
    await tester.tap(find.text('Europe'));await tester.pumpAndSettle();
    expect(selected,'Europe');expect(tester.takeException(),isNull);
  });
  testWidgets('terminal right click pastes text into the PTY',(tester)async{
    final output=StringBuffer();
    final terminal=Terminal()..onOutput=output.write;
    final focus=FocusNode();
    final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform,(call)async{
      if(call.method=='Clipboard.getData')return {'text':'paste-test'};
      return null;
    });
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:DesktopTerminalView(terminal,focusNode:focus))));
    final location=tester.getCenter(find.byType(TerminalView));
    final gesture=await tester.startGesture(location,kind:PointerDeviceKind.mouse,buttons:kSecondaryMouseButton);
    await gesture.up();await tester.pumpAndSettle();
    expect(output.toString(),contains('paste-test'));
    await tester.pumpWidget(const SizedBox.shrink());focus.dispose();
    messenger.setMockMethodCallHandler(SystemChannels.platform,null);
  });
  testWidgets('saved scripts expand without clipping the library',(tester)async{
    final lib=ScriptLibrary();final input=TextEditingController();
    await lib.save(const SavedScript('1','Check disk','df -h'));
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ListView(children:[ScriptPicker(library:lib,input:input)]))));
    await tester.tap(find.text('Saved scripts'));await tester.pumpAndSettle();
    expect(find.text('Save new script'),findsOneWidget);
    expect(find.text('Check disk'),findsOneWidget);
    await tester.tap(find.text('Check disk'));await tester.pumpAndSettle();
    expect(input.text,'df -h');expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());lib.dispose();input.dispose();
  });
  test('server search matches profile name, host, user and group',(){
    final server=Server(id:'1',name:'Germany',host:'192.0.2.5',port:22,user:'root',password:'',group:'Europe');
    for(final query in ['ger','192.0.2','ROOT','europe','192.0.2.5:22',' ']){
      expect(matchesServerSearch(server,query),isTrue);
    }
    expect(matchesServerSearch(server,'france'),isFalse);
  });
  test('resource status thresholds are independent and consistent in both themes',(){
    for(final brightness in Brightness.values){
      expect(resourceColor(0,brightness),resourceColor(69.9,brightness));
      expect(resourceColor(70,brightness),resourceColor(89.9,brightness));
      expect(resourceColor(90,brightness),resourceColor(100,brightness));
      expect(resourceColor(70,brightness),isNot(resourceColor(69.9,brightness)));
      expect(resourceColor(90,brightness),isNot(resourceColor(89.9,brightness)));
      expect(resourceColor(null,brightness),isNot(resourceColor(0,brightness)));
    }
  });

}
