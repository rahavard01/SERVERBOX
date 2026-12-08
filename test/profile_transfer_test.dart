import 'dart:io';
import 'dart:isolate';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/profile_transfer.dart';
import 'package:serverbox/server.dart';

final profile=Server(id:'test',name:'Test profile',host:'192.0.2.9',port:2222,user:'test',password:'example-only',group:'Lab',privateKey:'test-private-key',passphrase:'test-passphrase');

// A caller with an unsendable native resource must not leak into the isolate.
class WorkerCaller {
  final port=ReceivePort();
  Future<void> roundTrip(String path)async{
    final rows=[profile.toJson()];
    final bytes=await encryptBackupInWorker(rows,'backup-test-password');
    await writeEncryptedBackup(path,bytes);
    final saved=await readEncryptedBackup(path);
    expect(saved,bytes);
    expect(String.fromCharCodes(saved),isNot(contains('example-only')));
    expect(String.fromCharCodes(saved),isNot(contains('test-private-key')));
    expect(await decryptBackupInWorker(saved,'backup-test-password'),rows);
    await expectLater(decryptBackupInWorker(saved,'wrong-test-password'),throwsA(anything));
  }
}

void main(){
  test('actual encrypted file round-trip from a caller with a native resource',()async{
    final dir=await Directory.systemTemp.createTemp('serverbox-backup-test-');
    final caller=WorkerCaller();
    try{
      final path='${dir.path}${Platform.pathSeparator}$profileBackupName';
      await caller.roundTrip(path);
      expect(await File(path).exists(),isTrue);
    }finally{caller.port.close();await dir.delete(recursive:true);}
  },timeout:const Timeout(Duration(minutes:2)));

  testWidgets('export requests a destination after password and cancellation is neutral',(tester)async{
    await tester.binding.setSurfaceSize(const Size(700,800));
    int calls=0;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ProfileTransfer(
      servers:[profile],onImport:(_)async=>0,chooseDestination:()async{calls++;return null;},
    ))));
    await tester.tap(find.text('Export'));await tester.pumpAndSettle();
    expect(calls,0);
    await tester.enterText(find.byType(TextFormField).at(0),'backup-test-password');
    await tester.enterText(find.byType(TextFormField).at(1),'backup-test-password');
    await tester.tap(find.text('Encrypt'));await tester.pumpAndSettle();
    expect(calls,1);
    expect(find.text('Save cancelled.'),findsOneWidget);
    expect(find.byIcon(Icons.info_outline),findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton,'Export')).onPressed,isNotNull);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());await tester.binding.setSurfaceSize(null);
  });

  testWidgets('status messages have semantic icons, theme colors and 12px separation',(tester)async{
    for(final brightness in Brightness.values){
      for(final result in TransferResult.values){
        final dark=brightness==Brightness.dark;
        final icon=switch(result){TransferResult.success=>Icons.check_circle_outline,TransferResult.failure=>Icons.error_outline,TransferResult.cancelled=>Icons.info_outline};
        await tester.pumpWidget(MaterialApp(theme:ThemeData(brightness:brightness),home:Scaffold(body:Column(children:[
          const SizedBox(height:42,key:ValueKey('buttons')),
          TransferMessage(message:'Operation status',result:result),
        ]))));
        await tester.pumpAndSettle();
        expect(find.byIcon(icon),findsOneWidget);
        final text=tester.widget<Text>(find.text('Operation status'));
        if(result==TransferResult.failure)expect(text.style!.color,dark?const Color(0xfff08080):const Color(0xffc84f55));
        if(result==TransferResult.success)expect(text.style!.color,dark?const Color(0xff55d6a5):const Color(0xff16865d));
        expect(tester.getTopLeft(find.byIcon(icon)).dy-tester.getBottomLeft(find.byKey(const ValueKey('buttons'))).dy,12);
        expect(tester.takeException(),isNull);
      }
    }
  });
}
