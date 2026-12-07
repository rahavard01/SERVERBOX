import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:xterm/xterm.dart';
import 'package:serverbox/main.dart';
import 'package:serverbox/preferences.dart';
import 'package:serverbox/mobile_terminal.dart';
import 'package:serverbox/profile_transfer.dart';
import 'package:serverbox/metrics.dart';
import 'package:serverbox/server.dart';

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
}
