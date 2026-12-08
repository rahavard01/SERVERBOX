import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:xterm/xterm.dart';
import 'package:serverbox/main.dart';
import 'package:serverbox/server_status.dart';
import 'package:serverbox/anchored_select.dart';
import 'package:serverbox/preferences.dart';
import 'package:serverbox/mobile_terminal.dart';
import 'package:serverbox/profile_transfer.dart';
import 'package:serverbox/metrics.dart';
import 'package:serverbox/server.dart';
import 'package:serverbox/about.dart';
import 'package:serverbox/mobile_page_header.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(()=>FlutterSecureStorage.setMockInitialValues({}));
  test('terminal modifiers are one-shot and paste remains literal',(){
    final terminal=MobileInputTerminal();
    final output=<String>[];
    terminal.onOutput=output.add;
    terminal.control=true;
    terminal.keyInput(TerminalKey.keyC);
    expect(output.single,'\x03');
    expect(terminal.control,isFalse);
    terminal.textInput('x');
    expect(output.last,'x');
    terminal.control=true;
    terminal.paste('echo ready');
    expect(output.last,'echo ready');
    expect(terminal.control,isFalse);
  });
  test('disk counter deltas are genuine and unknown values remain unknown',(){
    final at=DateTime.utc(2026,1,1);
    final a=Sample.parse('100 60\n1000 400\n2000 1000\n100 200\n12\n0.2\n4\n1000 2000',at);
    final b=Sample.parse('200 110\n1000 300\n2000 1200\n300 600\n14\n0.4\n4\n3000 6000',at.add(const Duration(seconds:2)));
    expect(b.diskRate(a,false),1000);expect(b.diskRate(a,true),2000);
    expect(a.diskRate(null,false),isNull);
  });
  test('encrypted profile transfer authenticates the backup and password',()async{
    final server=Server(id:'one',name:'Test',host:'192.0.2.1',port:22,user:'root',password:'test-secret');
    final bytes=await encryptProfiles([server.toJson()],'test-password-only');
    expect(String.fromCharCodes(bytes),isNot(contains('test-secret')));
    final decoded=await decryptProfiles(bytes,'test-password-only');
    expect(decoded.single,server.toJson());
    await expectLater(decryptProfiles(bytes,'incorrect-password'),throwsA(anything));
    final corrupt=Uint8List.fromList(bytes)..[0]=0;
    await expectLater(decryptProfiles(corrupt,'test-password-only'),throwsA(anything));
  },timeout:const Timeout(Duration(minutes:2)));
  testWidgets('mobile navigation and dashboard fit a phone in both themes',(tester)async{
    await tester.binding.setSurfaceSize(const Size(360,800));
    final prefs=Preferences();
    for(final brightness in Brightness.values){
      await tester.pumpWidget(MaterialApp(theme:ThemeData(brightness:brightness),home:Dashboard(key:ValueKey(brightness),preferences:prefs,mobile:true,loadProfiles:()async=>[])));
      await tester.pumpAndSettle();
      expect(find.text('SERVERBOX'),findsOneWidget);
      expect(find.text('Connect your first server'),findsOneWidget);
      expect(find.byType(NavigationBar),findsOneWidget);
      await tester.tap(find.text('More'));await tester.pumpAndSettle();
      expect(find.text('Settings'),findsOneWidget);
      await tester.tap(find.text('Settings'));await tester.pumpAndSettle();
      expect(tester.takeException(),isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
    prefs.dispose();await tester.binding.setSurfaceSize(null);
  });
  testWidgets('mobile terminal has IME and independent command controls',(tester)async{
    await tester.binding.setSurfaceSize(const Size(360,800));
    final terminal=MobileInputTerminal(),focus=FocusNode();
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:MobileTerminalView(terminal,focusNode:focus,fontSize:14,colored:true))));
    await tester.pumpAndSettle();
    final view=tester.widget<TerminalView>(find.byType(TerminalView));
    expect(view.hardwareKeyboardOnly,isFalse);
    await tester.tap(find.text('CTRL'));await tester.pump();
    expect(terminal.control,isTrue);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());focus.dispose();await tester.binding.setSurfaceSize(null);
  });
  testWidgets('mobile overview controls share equal height and width, and server selectors use full-width headers',(tester)async{
    await tester.binding.setSurfaceSize(const Size(360,800));
    final prefs=Preferences();
    for(final brightness in Brightness.values){
      await tester.pumpWidget(MaterialApp(theme:ThemeData(brightness:brightness),home:Dashboard(key:ValueKey(brightness),preferences:prefs,mobile:true,loadProfiles:()async=>[])));
      await tester.pumpAndSettle();
      final search=find.byWidgetPredicate((w)=>w is TextField&&w.decoration?.hintText=='Search servers');
      final group=find.byType(AnchoredSelect<String>);
      expect(tester.getSize(search).height,42);
      expect(tester.getSize(group).height,42);
      expect(tester.getSize(search).width,closeTo(tester.getSize(group).width,0.1));
      expect(find.text('All groups'),findsOneWidget);
      for(final tab in ['Files','Docker']){
        await tester.tap(find.text(tab).last);await tester.pumpAndSettle();
        final picker=find.byType(AnchoredSelect<Server>);
        expect(picker,findsOneWidget);
        final w=tester.widget<AnchoredSelect<Server>>(picker);
        expect(w.icon,Icons.dns_outlined);
        expect(w.width,greaterThan(300));
        expect(find.text('Choose server'),findsOneWidget);
        expect(find.text(tab=='Files'?'File manager':'Docker'),findsWidgets);
        expect(tester.takeException(),isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }
    prefs.dispose();await tester.binding.setSurfaceSize(null);
  });

  testWidgets('editing a saved password starts hidden and can reveal and hide without modifying it',(tester)async{
    await tester.binding.setSurfaceSize(const Size(380,800));
    final server=Server(id:'reveal',name:'Test server',host:'192.0.2.4',port:22,user:'root',password:'example-only');
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Builder(builder:(context)=>TextButton(onPressed:()=>showDialog<Server>(context:context,builder:(_)=>AddServerDialog(existing:server)),child:const Text('Edit'))))));
    await tester.tap(find.text('Edit'));await tester.pumpAndSettle();
    final field=find.byWidgetPredicate((w)=>w is TextField&&w.decoration?.labelText=='Password');
    await tester.ensureVisible(field);await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).obscureText,isTrue);
    await tester.tap(find.byTooltip('Show password'));await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).obscureText,isFalse);
    expect(tester.widget<TextField>(field).controller!.text,'example-only');
    await tester.tap(find.byTooltip('Hide password'));await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).obscureText,isTrue);
    await tester.tap(find.text('Cancel'));await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());await tester.binding.setSurfaceSize(null);
  });

  testWidgets('server status dot pulses without changing layout and respects reduced motion',(tester)async{
    Widget app(ServerConnection state,{bool reduced=false})=>MaterialApp(home:MediaQuery(data:MediaQueryData(disableAnimations:reduced),child:Scaffold(body:Center(child:ServerStatusDot(status:state)))));
    await tester.pumpWidget(app(ServerConnection.online));
    final before=tester.getSize(find.byType(ServerStatusDot));
    await tester.pump(const Duration(milliseconds:500));
    expect(tester.getSize(find.byType(ServerStatusDot)),before);
    expect(find.byTooltip('Online'),findsOneWidget);
    expect(find.text('Online'),findsNothing);
    await tester.pumpWidget(app(ServerConnection.unreachable));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Unreachable'),findsOneWidget);
    await tester.pumpWidget(app(ServerConnection.online,reduced:true));
    await tester.pumpAndSettle();
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('mobile terminal retains its input view and settles one resize after keyboard animation',(tester)async{
    await tester.binding.setSurfaceSize(const Size(360,800));
    final terminal=MobileInputTerminal(),focus=FocusNode();
    final heights=<int>[];
    terminal.onResize=(w,h,pw,ph)=>heights.add(h);
    Widget app(double inset)=>MaterialApp(home:MediaQuery(data:MediaQueryData(size:const Size(360,800),viewInsets:EdgeInsets.only(bottom:inset)),child:Scaffold(body:MobileTerminalView(terminal,focusNode:focus,fontSize:14,colored:true))));
    await tester.pumpWidget(app(0));await tester.pumpAndSettle();
    final state=tester.state<TerminalViewState>(find.byType(TerminalView));
    final full=terminal.viewHeight;
    heights.clear();
    for(final inset in [80.0,160.0,240.0,320.0]){
      await tester.pumpWidget(app(inset));await tester.pump(const Duration(milliseconds:20));
    }
    await tester.pump(const Duration(milliseconds:160));await tester.pump();
    expect(terminal.viewHeight,lessThan(full));expect(heights.length,1);
    expect(identical(tester.state<TerminalViewState>(find.byType(TerminalView)),state),isTrue);
    heights.clear();
    for(final inset in [240.0,160.0,80.0,0.0]){
      await tester.pumpWidget(app(inset));await tester.pump(const Duration(milliseconds:20));
    }
    await tester.pump(const Duration(milliseconds:160));await tester.pump();
    expect(terminal.viewHeight,full);expect(heights.length,1);
    expect(identical(tester.state<TerminalViewState>(find.byType(TerminalView)),state),isTrue);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());focus.dispose();await tester.binding.setSurfaceSize(null);
  });

  testWidgets('original toolbar supports selection and clipboard with keyboard open and closed',(tester)async{
    await tester.binding.setSurfaceSize(const Size(390,800));
    String clipboard='';
    final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform,(call)async{
      if(call.method=='Clipboard.setData'){clipboard=(call.arguments as Map)['text'] as String;return null;}
      if(call.method=='Clipboard.getData')return {'text':clipboard};
      return null;
    });
    final terminal=MobileInputTerminal(),focus=FocusNode();
    final output=<String>[];
    terminal.onOutput=output.add;
    try{
      await tester.pumpWidget(MaterialApp(home:Scaffold(body:MobileTerminalView(terminal,focusNode:focus,fontSize:14,colored:true))));
      await tester.pumpAndSettle();
      terminal.write('alpha beta');await tester.pump();
      final view=find.byType(TerminalView);
      final state=tester.state<TerminalViewState>(view);
      Offset wordPoint()=>state.renderTerminal.localToGlobal(state.renderTerminal.getOffset(CellOffset(1,terminal.buffer.absoluteCursorY))+Offset(2,state.renderTerminal.lineHeight/2));
      expect(tester.widget<TerminalView>(view).readOnly,isTrue);
      await tester.longPressAt(wordPoint());await tester.pump();
      expect(find.text('Copy'),findsNothing);
      expect(find.byTooltip('Select text'),findsNothing);
      expect(find.byTooltip('Select all'),findsNothing);
      expect(find.text('Select all'),findsNothing);
      expect(tester.widget<TerminalView>(view).readOnly,isTrue);
      await tester.tap(find.byTooltip('Copy selection'));await tester.pump();
      expect(clipboard,'alpha');
      expect(find.text('Cut'),findsNothing);
      clipboard='echo test';
      await tester.tap(find.byTooltip('Paste'));await tester.pump();
      expect(output.join(),contains('echo test'));
      expect(tester.widget<TerminalView>(view).readOnly,isTrue);
      await tester.tapAt(wordPoint());await tester.pumpAndSettle();
      expect(tester.widget<TerminalView>(view).readOnly,isFalse);
      await tester.longPressAt(wordPoint());await tester.pump();
      await tester.tap(find.byTooltip('Copy selection'));await tester.pump();
      expect(clipboard,'alpha');
      expect(tester.widget<TerminalView>(view).readOnly,isFalse);
      clipboard='echo open';
      await tester.tap(find.byTooltip('Paste'));await tester.pump();
      expect(output.join(),contains('echo open'));
      expect(tester.takeException(),isNull);
    }finally{
      await tester.pumpWidget(const SizedBox.shrink());focus.dispose();
      messenger.setMockMethodCallHandler(SystemChannels.platform,null);
      await tester.binding.setSurfaceSize(null);
    }
  });

  testWidgets('compact resource rings leave a larger gap while desktop dimensions stay unchanged',(tester)async{
    for(final compact in [true,false]){
      await tester.pumpWidget(MaterialApp(home:Scaffold(body:Center(child:SizedBox(width:100,child:ResourceRing(label:'CPU',value:50,caption:'2 Cores',compact:compact))))));
      final ring=find.byType(CircularProgressIndicator);
      expect(tester.getSize(ring).width,compact?52:72);
      expect(tester.getTopLeft(ring).dy-tester.getBottomLeft(find.text('CPU')).dy,compact?12:14);
      expect(tester.getTopLeft(find.text('2 Cores')).dy-tester.getBottomLeft(ring).dy,compact?9:6);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('More contains six independent destinations and Android Settings contains preferences only',(tester)async{
    await tester.binding.setSurfaceSize(const Size(360,800));
    const updateChannel=MethodChannel('com.serverbox.serverbox/update');
    final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(updateChannel,(call)async=>{'state':'latest','version':'','progress':0});
    addTearDown(()=>messenger.setMockMethodCallHandler(updateChannel,null));
    final prefs=Preferences();
    for(final brightness in Brightness.values){
      await tester.pumpWidget(MaterialApp(theme:ThemeData(brightness:brightness),home:Dashboard(key:ValueKey(brightness),preferences:prefs,mobile:true,loadProfiles:()async=>[])));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More').last);await tester.pumpAndSettle();
      final cards=<Card>[];
      for(final title in ['Batch scripts','Groups','Settings','Profile transfer','Updates','About']){
        final item=find.text(title);
        expect(item,findsOneWidget);
        cards.add(tester.widget<Card>(find.ancestor(of:item,matching:find.byType(Card)).first));
      }
      expect(cards.toSet().length,6);
      expect(tester.getTopLeft(find.text('Settings')).dy,lessThan(tester.getTopLeft(find.text('Profile transfer')).dy));
      expect(find.text('Switch theme'),findsNothing);
      expect(find.text('SERVERBOX'),findsNothing);
      expect(find.text('Version $appVersion'),findsNothing);
      await tester.tap(find.text('Settings'));await tester.pumpAndSettle();
      expect(find.text('Appearance'),findsOneWidget);
      expect(find.text('Theme'),findsOneWidget);
      expect(find.text('Updates'),findsNothing);
      expect(find.text('Profile transfer'),findsNothing);
      expect(find.text('About'),findsNothing);
      expect(find.byTooltip('Back'),findsOneWidget);
      await tester.tap(find.byTooltip('Back'));await tester.pumpAndSettle();
      expect(find.text('Batch scripts'),findsOneWidget);
      await tester.tap(find.text('Profile transfer'));await tester.pumpAndSettle();
      expect(find.byType(MobilePageHeader),findsOneWidget);
      expect(find.text('Export profiles'),findsOneWidget);
      expect(find.text('Import profiles'),findsOneWidget);
      expect(find.text('Export'),findsOneWidget);
      expect(find.text('Import'),findsOneWidget);
      await tester.binding.handlePopRoute();await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(find.text('Updates')),alignment:.5);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Updates').hitTestable());await tester.pumpAndSettle();
      expect(find.text('Installed version'),findsOneWidget);
      expect(find.text(appVersion),findsOneWidget);
      expect(find.text("You're up to date"),findsOneWidget);
      expect(find.widgetWithText(FilledButton,'Check for updates'),findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton,'Check for updates'));await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(find.text('About')),alignment:.5);
      await tester.pumpAndSettle();
      await tester.tap(find.text('About').hitTestable());await tester.pumpAndSettle();
      expect(find.text('SERVERBOX'),findsOneWidget);
      expect(find.text(appVersion),findsOneWidget);
      expect(find.byType(ServerboxLogo),findsOneWidget);
      expect(find.text('Android'),findsOneWidget);
      expect(find.text('GitHub repository'),findsNothing);
      await tester.tap(find.byTooltip('Back'));await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(find.text('Groups')),alignment:.5);await tester.pumpAndSettle();
      await tester.tap(find.text('Groups').hitTestable());await tester.pumpAndSettle();
      expect(find.byType(MobilePageHeader),findsOneWidget);
      await tester.binding.handlePopRoute();await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(find.text('Batch scripts')),alignment:.5);await tester.pumpAndSettle();
      await tester.tap(find.text('Batch scripts').hitTestable());await tester.pumpAndSettle();
      expect(find.byType(MobilePageHeader),findsOneWidget);
      expect(tester.getTopLeft(find.text('Script / command')).dy,lessThan(tester.getTopLeft(find.text('Choose target servers')).dy));
      expect(tester.getTopLeft(find.text('Choose target servers')).dy,lessThan(tester.getTopLeft(find.text('Run on selected')).dy));
      await tester.tap(find.byTooltip('Back'));await tester.pumpAndSettle();
      expect(find.text('Batch scripts'),findsOneWidget);
      expect(tester.takeException(),isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
    prefs.dispose();await tester.binding.setSurfaceSize(null);
  });

  testWidgets('mobile error cards measure content and keep a readable gap at larger system font sizes',(tester)async{
    final server=Server(id:'offline',name:'Offline server',host:'192.0.2.10',port:22,user:'root',password:'');
    for(final brightness in Brightness.values){
      for(final scale in [1.0,1.3,1.6,2.0]){
        for(final error in [null,'SSHSocketError','TimeoutException']){
          server.error=error;
          await tester.pumpWidget(MaterialApp(theme:ThemeData(brightness:brightness),builder:(context,child)=>MediaQuery(data:MediaQuery.of(context).copyWith(textScaler:TextScaler.linear(scale)),child:child!),home:Scaffold(body:Align(alignment:Alignment.topCenter,child:SizedBox(width:320,child:ListView(children:[
            ServerCard(server:server,compact:true,onTerminal:(){},onEdit:(){},onRemove:(){}),
          ]))))));
          await tester.pump();
          expect(tester.takeException(),isNull,reason:'scale=$scale error=$error');
          if(error!=null){
            final ring=find.byType(ResourceRing).last;
            expect(tester.getTopLeft(find.text(error)).dy-tester.getBottomLeft(ring).dy,greaterThanOrEqualTo(9));
            expect(tester.getBottomLeft(find.text(error)).dy,lessThan(tester.getTopLeft(find.text('↓ —')).dy));
          }
          expect(find.text('↑ —'),findsOneWidget);
        }
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());server.dispose();
  });

  testWidgets('desktop About shares the logo and inline information layout', (tester)async{
    final prefs=Preferences();
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:SettingsWorkspace(prefs:prefs,version:appVersion))));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byType(AboutPanel),300,scrollable:find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    final panel=find.byType(AboutPanel);
    expect(panel,findsOneWidget);
    expect(tester.widget<AboutPanel>(panel).platform,'Windows');
    expect(find.text('GitHub repository'),findsNothing);
    final logo=find.byType(ServerboxLogo);
    final title=find.descendant(of:panel,matching:find.text('SERVERBOX'));
    expect(tester.getTopLeft(logo).dx,lessThan(tester.getTopLeft(title).dx));
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());prefs.dispose();
  });

}
