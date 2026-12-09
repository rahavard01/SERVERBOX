import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:serverbox/anchored_select.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/main.dart';
import 'package:serverbox/details.dart';
import 'package:serverbox/forwarding.dart';
import 'package:serverbox/server.dart';
import 'package:serverbox/metrics.dart';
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
    final refresh=find.byTooltip('Refresh servers');
    expect(refresh,findsOneWidget);
    expect(tester.getSize(refresh),const Size(42,42));
    final refreshButton=tester.widget<OutlinedButton>(find.descendant(of:refresh,matching:find.byType(OutlinedButton)));
    expect(refreshButton.onPressed,isNull,reason:'No servers to refresh');
    final search=find.byType(TextField).first;
    final groups=find.byType(AnchoredSelect<String>).first;
    expect(tester.getSize(search).height,42);
    expect(tester.getCenter(refresh).dy,closeTo(tester.getCenter(search).dy,1));
    expect(tester.getTopLeft(search).dx-tester.getTopRight(refresh).dx,8);
    final searchBorder=tester.widget<TextField>(search).decoration!.enabledBorder as OutlineInputBorder;
    expect(refreshButton.style!.side!.resolve({}),searchBorder.borderSide);
    expect((refreshButton.style!.shape!.resolve({}) as RoundedRectangleBorder).borderRadius,searchBorder.borderRadius);
    expect(tester.getCenter(search).dy,closeTo(tester.getCenter(groups).dy,1));
    expect(tester.getTopLeft(groups).dx-tester.getTopRight(search).dx,8);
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

  test('uptime and capacity labels show compact real values',(){
    expect(compactUptime(null),'—');
    expect(compactUptime(1860),'31m');
    expect(compactUptime(7500),'2h 5m');
    expect(compactUptime(180000),'2d 2h');
    expect(capacityLabel(4294967296),'4.0 GiB');
    expect(cpuCoreLabel(null),'—');
    expect(cpuCoreLabel(0),'—');
    expect(cpuCoreLabel(1),'1 Core');
    expect(cpuCoreLabel(4),'4 Cores');
  });
  testWidgets('server card displays independent circular gauges and uptime in both themes',(tester)async{
    final server=Server(id:'sample',name:'Test server',host:'192.0.2.5',port:22,user:'root',password:'');
    final now=DateTime(2026,12,6);
    server.previous=Sample(1000,400,4294967296,1073741824,1000,920,100,200,179992,0.8,now.subtract(const Duration(seconds:8)));
    server.sample=Sample(1100,450,4294967296,1073741824,1000,920,200,300,180000,0.8,now,cpuCores:4);
    for(final brightness in Brightness.values){
      await tester.pumpWidget(MaterialApp(theme:ThemeData(brightness:brightness),home:Scaffold(body:Center(child:SizedBox(width:340,height:300,child:ServerCard(server:server,onTerminal:(){}))))));
      // Online indicator intentionally animates continuously.
      await tester.pump(const Duration(milliseconds:300));
      expect(find.byTooltip('Online'),findsOneWidget);
      expect(find.text('Online'),findsNothing);
      expect(find.byType(ResourceRing),findsNWidgets(3));
      expect(find.byType(CircularProgressIndicator),findsNWidgets(3));
      final ring=find.byType(ResourceRing).first;
      final label=find.descendant(of:ring,matching:find.text('CPU'));
      final indicator=find.descendant(of:ring,matching:find.byType(CircularProgressIndicator));
      expect(tester.getTopLeft(indicator).dy-tester.getBottomLeft(label).dy,14);
      final card=tester.widget<Card>(find.byType(Card).first);
      expect(card.clipBehavior,Clip.antiAlias);
      expect(find.text('Uptime · 2d 2h'),findsOneWidget);
      expect(find.text('50.0%'),findsOneWidget);
      expect(find.text('4 Cores'),findsOneWidget);
      expect(find.text('Utilization'),findsNothing);
      expect(find.text('75.0%'),findsOneWidget);
      expect(find.text('92.0%'),findsOneWidget);
      expect(tester.takeException(),isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('detailed overview clips every gradient metric card to the rounded surface',(tester)async{
    final server=Server(id:'details',name:'Test server',host:'192.0.2.5',port:22,user:'root',password:'');
    server.sample=Sample(1000,400,4294967296,1073741824,1000,920,100,200,180000,0.8,DateTime(2026,12,6));
    final hub=TerminalHub();
    final library=ScriptLibrary();
    await tester.binding.setSurfaceSize(const Size(1100,850));
    for(final brightness in Brightness.values){
      await tester.pumpWidget(MaterialApp(theme:ThemeData(brightness:brightness),home:ServerDetails(server:server,hub:hub,library:library)));
      await tester.pump();
      final card=find.ancestor(of:find.text('Processor'),matching:find.byType(Card)).first;
      expect(tester.widget<Card>(card).clipBehavior,Clip.antiAlias);
      final inks=tester.widgetList<Ink>(find.descendant(of:card,matching:find.byType(Ink)));
      expect(inks.any((ink)=>ink.decoration is BoxDecoration && (ink.decoration as BoxDecoration).borderRadius==BorderRadius.circular(18)),isTrue);
      expect(tester.takeException(),isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.binding.setSurfaceSize(null);
    hub.dispose();library.dispose();
  });

  testWidgets('workspace actions share Add server button radius and minimum height in both themes',(tester)async{
    await tester.binding.setSurfaceSize(const Size(1100,800));
    final prefs=Preferences();
    for(final mode in [ThemeMode.light,ThemeMode.dark]){
      prefs.theme=mode;
      await tester.pumpWidget(ServerBox(key:ValueKey(mode),preferences:prefs));
      await tester.pumpAndSettle();
      final add=find.text('Add server');
      expect(add,findsOneWidget);
      final context=tester.element(add);
      final theme=Theme.of(context);
      final styles=[
        theme.filledButtonTheme.style!,
        theme.outlinedButtonTheme.style!,
        theme.textButtonTheme.style!,
        theme.elevatedButtonTheme.style!,
      ];
      for(final style in styles){
        expect(style.minimumSize!.resolve({})!.height,42);
        final shape=style.shape!.resolve({}) as RoundedRectangleBorder;
        expect(shape.borderRadius,BorderRadius.circular(12));
      }
      final addButton=find.ancestor(of:add,matching:find.byWidgetPredicate((widget)=>widget is FilledButton));
      expect(addButton,findsOneWidget);
      expect(tester.getSize(addButton.first).height,42);
      final addIcon=find.descendant(of:addButton,matching:find.byIcon(Icons.add));
      expect(addIcon,findsOneWidget);
      expect(tester.getCenter(add).dy,closeTo(tester.getCenter(addIcon).dy,1));
      expect(tester.getCenter(add).dy,closeTo(tester.getCenter(addButton).dy,1));
      await tester.tap(find.text('Groups').first);
      await tester.pumpAndSettle();
      final groupButton=find.ancestor(of:find.text('New group'),matching:find.byWidgetPredicate((widget)=>widget is FilledButton));
      expect(groupButton,findsOneWidget);
      expect(tester.getSize(groupButton.first).height,42);
      final groupIcon=find.descendant(of:groupButton,matching:find.byIcon(Icons.add));
      expect(groupIcon,findsOneWidget);
      expect(tester.getCenter(find.text('New group')).dy,closeTo(tester.getCenter(groupIcon).dy,1));
      expect(tester.getCenter(find.text('New group')).dy,closeTo(tester.getCenter(groupButton).dy,1));
      expect(tester.takeException(),isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    prefs.dispose();
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('all Tunnels fields share rounded form radius',(tester)async{
    final server=Server(id:'tunnel-test',name:'Test',host:'192.0.2.5',port:22,user:'root',password:'');
    for(final brightness in Brightness.values){
      await tester.pumpWidget(MaterialApp(theme:ThemeData(brightness:brightness),home:Scaffold(body:ForwardingWorkspace(server:server))));
      await tester.pumpAndSettle();
      final fields=tester.widgetList<TextField>(find.byType(TextField)).toList();
      expect(fields.length,3);
      expect(fields.map((field)=>field.decoration!.labelText),['Remote host','Remote port','Local port']);
      for(final field in fields){
        final border=field.decoration!.border as OutlineInputBorder;
        expect(border.borderRadius,BorderRadius.circular(18));
      }
      expect(tester.takeException(),isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('Overview tints share gradient geometry and retain distinct semantic colors',(){
    for(final brightness in Brightness.values){
      final blue=overviewGradient(brightness,OverviewTint.blue);
      final green=overviewGradient(brightness,OverviewTint.green);
      final orange=overviewGradient(brightness,OverviewTint.orange);
      for(final gradient in [blue,green,orange]){
        expect(gradient.begin,Alignment.topLeft);
        expect(gradient.end,Alignment.bottomRight);
        expect(gradient.stops,[0,.55,1]);
        expect(gradient.colors.length,3);
        expect(gradient.colors[1],blue.colors[1]);
      }
      expect(blue.colors.first,isNot(green.colors.first));
      expect(blue.colors.first,isNot(orange.colors.first));
      expect(green.colors.first,isNot(orange.colors.first));
    }
  });
  testWidgets('summary cards use the shared Overview tint palette in both themes',(tester)async{
    await tester.binding.setSurfaceSize(const Size(1100,800));
    final prefs=Preferences();
    for(final mode in [ThemeMode.light,ThemeMode.dark]){
      prefs.theme=mode;
      await tester.pumpWidget(ServerBox(key:ValueKey(mode),preferences:prefs));
      await tester.pumpAndSettle();
      final brightness=mode==ThemeMode.dark?Brightness.dark:Brightness.light;
      for(final entry in {'Total servers':OverviewTint.blue,'Online':OverviewTint.green,'Unreachable':OverviewTint.orange}.entries){
        final label=find.text(entry.key);
        final card=find.ancestor(of:label,matching:find.byType(Card)).first;
        final containers=tester.widgetList<Container>(find.descendant(of:card,matching:find.byType(Container)));
        expect(containers.any((widget)=>widget.decoration is BoxDecoration && (widget.decoration as BoxDecoration).gradient==overviewGradient(brightness,entry.value)),isTrue,reason:entry.key);
      }
      expect(tester.takeException(),isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    prefs.dispose();
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('mouse drag scrolls terminal history up and down and copies complete anchored selection',(tester)async{
    final terminal=Terminal(maxLines:1000);
    final focus=FocusNode();
    String? copied;
    final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform,(call)async{
      if(call.method=='Clipboard.setData')copied=(call.arguments as Map)['text'] as String?;
      return null;
    });
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Center(child:SizedBox(width:500,height:260,child:DesktopTerminalView(terminal,focusNode:focus))))));
    for(var i=0;i<100;i++){terminal.write('output-line-$i\r\n');}
    await tester.pumpAndSettle();
    final view=tester.widget<TerminalView>(find.byType(TerminalView));
    final scroll=view.scrollController!;
    final controller=view.controller!;
    final rect=tester.getRect(find.byType(TerminalView));
    expect(scroll.position.maxScrollExtent,greaterThan(500));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    final initial=scroll.offset;
    final up=await tester.startGesture(Offset(rect.left+100,rect.center.dy),kind:PointerDeviceKind.mouse,buttons:kPrimaryMouseButton);
    await up.moveTo(Offset(rect.left+60,rect.top-8));
    await tester.pump();
    final initialSelection=controller.selection!.normalized;
    for(var i=0;i<12;i++){await tester.pump(const Duration(milliseconds:40));}
    expect(scroll.offset,lessThan(initial));
    final expanded=controller.selection!.normalized;
    expect(expanded.begin.y,lessThan(initialSelection.begin.y));
    expect(expanded.end,initialSelection.end);
    final expected=terminal.buffer.getText(controller.selection!);
    expect(expected.split('\n').length,greaterThan(10));
    await up.up();await tester.pump();
    expect(copied,expected);
    final stopped=scroll.offset;
    await tester.pump(const Duration(milliseconds:200));
    expect(scroll.offset,stopped);

    scroll.jumpTo(scroll.position.maxScrollExtent/3);
    await tester.pump();
    final beforeDown=scroll.offset;
    final down=await tester.startGesture(Offset(rect.left+30,rect.center.dy),kind:PointerDeviceKind.mouse,buttons:kPrimaryMouseButton);
    await down.moveTo(Offset(rect.left+100,rect.bottom+8));
    await tester.pump();
    final first=controller.selection!.normalized;
    for(var i=0;i<12;i++){await tester.pump(const Duration(milliseconds:40));}
    expect(scroll.offset,greaterThan(beforeDown));
    final later=controller.selection!.normalized;
    expect(later.begin,first.begin);
    expect(later.end.y,greaterThan(first.end.y));
    await down.up();await tester.pump();
    expect(copied,terminal.buffer.getText(controller.selection!));
    final stopDown=scroll.offset;
    await tester.pump(const Duration(milliseconds:200));
    expect(scroll.offset,stopDown);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
    messenger.setMockMethodCallHandler(SystemChannels.platform,null);
  });

  testWidgets('typing and paste return to live terminal while copying retains scrollback',(tester)async{
    final output=StringBuffer();
    final terminal=Terminal(maxLines:1000)..onOutput=output.write;
    final focus=FocusNode();
    String? copied;
    final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform,(call)async{
      if(call.method=='Clipboard.getData')return {'text':'paste-test'};
      if(call.method=='Clipboard.setData')copied=(call.arguments as Map)['text'] as String?;
      return null;
    });
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Center(child:SizedBox(width:500,height:260,child:DesktopTerminalView(terminal,focusNode:focus))))));
    for(var i=0;i<100;i++){terminal.write('output-line-$i\r\n');}
    await tester.pumpAndSettle();
    focus.requestFocus();await tester.pump();
    final view=tester.widget<TerminalView>(find.byType(TerminalView));
    final scroll=view.scrollController!;
    final controller=view.controller!;
    expect(scroll.position.maxScrollExtent,greaterThan(500));
    scroll.jumpTo(0);await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA,character:'a',platform:'windows');
    await tester.pump();
    expect(output.toString(),contains('a'));
    expect(scroll.offset,scroll.position.maxScrollExtent);
    scroll.jumpTo(0);await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter,platform:'windows');
    await tester.pump();
    expect(output.toString(),contains('\r'));
    expect(scroll.offset,scroll.position.maxScrollExtent);
    scroll.jumpTo(0);await tester.pump();
    controller.setSelection(terminal.buffer.createAnchor(0,0),terminal.buffer.createAnchor(6,0));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft,platform:'windows');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft,platform:'windows');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC,platform:'windows');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft,platform:'windows');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft,platform:'windows');
    await tester.pump();
    expect(copied,isNotEmpty);
    expect(scroll.offset,0);
    final location=tester.getCenter(find.byType(TerminalView));
    final gesture=await tester.startGesture(location,kind:PointerDeviceKind.mouse,buttons:kSecondaryMouseButton);
    await gesture.up();await tester.pumpAndSettle();
    expect(output.toString(),contains('paste-test'));
    expect(scroll.offset,scroll.position.maxScrollExtent);
    expect(controller.selection,isNull);
    scroll.jumpTo(0);await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft,platform:'windows');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft,platform:'windows');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV,platform:'windows');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft,platform:'windows');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft,platform:'windows');
    await tester.pumpAndSettle();
    expect(output.toString().split('paste-test').length,3);
    expect(scroll.offset,scroll.position.maxScrollExtent);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
    messenger.setMockMethodCallHandler(SystemChannels.platform,null);
  });

  testWidgets('terminal drag is stable inside the viewport and copies exact text in either direction',(tester)async{
    final terminal=Terminal(maxLines:1000);
    final focus=FocusNode();
    String? copied;
    final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform,(call)async{
      if(call.method=='Clipboard.setData')copied=(call.arguments as Map)['text'] as String?;
      return null;
    });
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Center(child:SizedBox(width:500,height:260,child:DesktopTerminalView(terminal,focusNode:focus))))));
    for(var i=0;i<100;i++){terminal.write('alpha beta gamma\r\n');}
    await tester.pumpAndSettle();
    final finder=find.byType(TerminalView);
    final view=tester.widget<TerminalView>(finder);
    final state=tester.state<TerminalViewState>(finder);
    final render=state.renderTerminal;
    final scroll=view.scrollController!;
    final controller=view.controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent/2);
    await tester.pump();
    final offset=scroll.offset;
    final row=render.getCellOffset(Offset(0,render.size.height/2)).y;
    Offset point(int column,int line)=>render.localToGlobal(render.getOffset(CellOffset(column,line))+Offset(.1,render.lineHeight/2));
    for(final reverse in [false,true]){
      final start=reverse?10:6,end=reverse?6:10;
      final drag=await tester.startGesture(point(start,row),kind:PointerDeviceKind.mouse,buttons:kPrimaryMouseButton);
      await drag.moveTo(point(end,row));
      await tester.pump();
      final selection=controller.selection!.normalized;
      expect(selection.begin,CellOffset(6,row));
      expect(selection.end,CellOffset(10,row));
      expect(terminal.buffer.getText(selection),'beta');
      // A native xterm pan must not overwrite our anchored range.
      controller.setSelection(terminal.buffer.createAnchor(0,row),terminal.buffer.createAnchor(1,row));
      expect(controller.selection!.normalized,selection);
      await tester.pump(const Duration(milliseconds:240));
      expect(scroll.offset,offset);
      await drag.up();await tester.pump();
      expect(copied,'beta');
      expect(scroll.offset,offset);
    }
    final drag=await tester.startGesture(point(6,row),kind:PointerDeviceKind.mouse,buttons:kPrimaryMouseButton);
    final insideTop=render.localToGlobal(Offset(render.cellSize.width*3,2));
    await drag.moveTo(insideTop);await tester.pump();
    final selected=controller.selection!.normalized;
    expect(selected.end,CellOffset(6,row));
    await tester.pump(const Duration(milliseconds:160));
    expect(scroll.offset,offset,reason:'A quick selection of the visible first row must not scroll');
    expect(controller.selection!.normalized,selected);
    for(var i=0;i<15;i++){await tester.pump(const Duration(milliseconds:40));}
    expect(scroll.offset,lessThan(offset),reason:'Holding at the inner edge must extend scrollback');
    expect(controller.selection!.normalized.end,selected.end);
    await drag.up();await tester.pump();
    expect(copied,terminal.buffer.getText(controller.selection!));
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
    messenger.setMockMethodCallHandler(SystemChannels.platform,null);
  });

  testWidgets('session tab close is inside the selected surface and does not select it',(tester)async{
    int selected=0,closed=0;
    for(final brightness in Brightness.values){
      await tester.pumpWidget(MaterialApp(theme:ThemeData(brightness:brightness),home:Scaffold(body:SessionTabChip(label:'Germany · Shell 1',selected:true,onSelect:()=>selected++,onClose:()=>closed++))));
      final chip=find.byType(SessionTabChip);
      final close=find.byTooltip('Close session');
      final surface=find.descendant(of:chip,matching:find.byType(Material)).first;
      expect(tester.getRect(surface).contains(tester.getCenter(close)),isTrue);
      expect(find.descendant(of:chip,matching:find.byIcon(Icons.check)),findsNothing);
      await tester.tap(close);await tester.pump();
      expect(selected,0);
      await tester.tap(find.text('Germany · Shell 1'));await tester.pump();
      expect(tester.takeException(),isNull);
      expect(selected,1);selected=0;
    }
    expect(closed,2);
  });

  testWidgets('profile metadata and removal persist while an SSH poll is pending',(tester)async{
    await tester.binding.setSurfaceSize(const Size(1100,800));
    final prefs=Preferences()..interval=60..groups=['Europe'];
    final server=_PendingPollServer();
    await tester.pumpWidget(MaterialApp(home:Dashboard(preferences:prefs,loadProfiles:()async=>[server])));
    await tester.pump();await tester.pump(const Duration(milliseconds:300));
    expect(server.busy,isTrue);
    expect(find.text('Before edit'),findsOneWidget);
    final card=find.byType(ServerCard);
    final menu=find.descendant(of:card,matching:find.byType(PopupMenuButton<String>));
    await tester.tap(menu);await tester.pump();await tester.pump(const Duration(milliseconds:300));
    expect(find.text('Edit profile'),findsOneWidget);
    await tester.tap(find.text('Edit profile'));await tester.pump();await tester.pump(const Duration(milliseconds:300));
    final dialog=find.byType(AddServerDialog);
    await tester.enterText(find.descendant(of:dialog,matching:find.byType(TextFormField)).first,'After edit');
    await tester.tap(find.descendant(of:dialog,matching:find.text('No group')));
    await tester.pump();await tester.pump(const Duration(milliseconds:300));
    await tester.tap(find.text('Europe').last);
    await tester.pump();await tester.pump(const Duration(milliseconds:300));
    await tester.tap(find.text('Save & connect'));
    await tester.pump();await tester.pump(const Duration(milliseconds:500));
    expect(server.busy,isTrue,reason:'Save must not wait for monitoring');
    expect(server.name,'After edit');expect(server.group,'Europe');
    expect(server.removed,isFalse);
    expect(tester.widget<ServerCard>(find.byType(ServerCard)).server,same(server));
    final saved=await Vault.load();
    expect(saved.single.name,'After edit');expect(saved.single.group,'Europe');
    // Remove remains available while the same poll is still pending.
    await tester.tap(find.descendant(of:find.byType(ServerCard),matching:find.byType(PopupMenuButton<String>)));
    await tester.pump();await tester.pump(const Duration(milliseconds:300));
    expect(find.text('Edit profile'),findsOneWidget);
    expect(find.text('Remove profile'),findsOneWidget);
    await tester.tap(find.text('Remove profile'));
    await tester.pump();await tester.pump(const Duration(milliseconds:300));
    await tester.tap(find.widgetWithText(FilledButton,'Remove'));
    await tester.pump();await tester.pump(const Duration(milliseconds:500));
    expect(server.busy,isTrue,reason:'Remove must not wait for monitoring');
    expect(server.removed,isTrue);
    expect(find.byType(ServerCard),findsNothing);
    expect(await Vault.load(),isEmpty);
    server.finish.complete();await tester.pump();await tester.pump(const Duration(milliseconds:300));
    expect(server.busy,isFalse);
    expect(find.byType(ServerCard),findsNothing,reason:'A late poll cannot restore the removed profile');
    expect(await Vault.load(),isEmpty);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    prefs.dispose();await tester.binding.setSurfaceSize(null);
  });

}

class _PendingPollServer extends Server {
  _PendingPollServer():super(id:'pending',name:'Before edit',host:'192.0.2.10',port:22,user:'root',password:'test');
  final finish=Completer<void>();
  @override
  Future<void> poll(Future<bool> Function(String) verify,{bool manual=false}) async {
    busy=true;
    await finish.future;
    busy=false;
  }
}
