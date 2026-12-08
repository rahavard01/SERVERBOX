import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serverbox/batch.dart';
import 'package:serverbox/metrics.dart';
import 'package:serverbox/scripts.dart';
import 'package:serverbox/server.dart';
import 'package:serverbox/server_selection_tile.dart';

void main(){
  testWidgets('batch uses the SSH picker cards inline and preserves multiple selection in both layouts and themes',(tester)async{
    final library=ScriptLibrary();
    final online=Server(id:'a',name:'Alpha',host:'192.0.2.1',port:22,user:'root',password:'',group:'Group A')
      ..sample=Sample(100,60,1000,400,2000,1000,100,200,12,0.2,DateTime(2026,12,8));
    final offline=Server(id:'b',name:'Beta',host:'192.0.2.2',port:22,user:'root',password:'',group:'Group B')
      ..error='SSHSocketError';
    for(final mobile in [true,false]){
      await tester.binding.setSurfaceSize(mobile?const Size(360,900):const Size(940,800));
      for(final brightness in Brightness.values){
        await tester.pumpWidget(MaterialApp(theme:ThemeData(brightness:brightness),home:BatchWorkspace(
          key:ValueKey('$mobile-${brightness.name}'),servers:[online,offline],library:library,embedded:true,mobile:mobile,onBack:(){})));
        await tester.pumpAndSettle();
        final first=find.byKey(const ValueKey('batch-target-a'));
        final second=find.byKey(const ValueKey('batch-target-b'));
        final select=find.ancestor(of:find.text('Select online'),matching:find.byWidgetPredicate((w)=>w is OutlinedButton));
        final run=find.ancestor(of:find.text('Run on selected'),matching:find.byWidgetPredicate((w)=>w is FilledButton));
        final command=find.text('Script / command');
        final target=find.text('Choose target servers');
        expect(find.byType(ServerSelectionTile),findsNWidgets(2));
        expect(find.descendant(of:first,matching:find.text('192.0.2.1')),findsOneWidget);
        expect(find.descendant(of:second,matching:find.text('192.0.2.2')),findsOneWidget);
        expect(find.text('Group A'),findsNothing);
        expect(find.text('Group B'),findsNothing);
        expect(tester.getTopLeft(command).dy,lessThan(tester.getTopLeft(target).dy));
        expect(tester.getTopLeft(select).dx,greaterThan(tester.getTopLeft(target).dx));
        expect(tester.getTopLeft(run).dy,greaterThan(tester.getBottomLeft(second).dy));
        final card=find.ancestor(of:target,matching:find.byType(Card)).first;
        expect(tester.getRect(run).left,closeTo(tester.getRect(card).left,.1));
        expect(tester.getRect(run).right,closeTo(tester.getRect(card).right,.1));
        final firstCheck=find.descendant(of:first,matching:find.byType(Checkbox));
        final secondCheck=find.descendant(of:second,matching:find.byType(Checkbox));
        bool checked(Finder f)=>tester.widget<Checkbox>(f).value!;
        await tester.tap(select);await tester.pumpAndSettle();
        expect(checked(firstCheck),isTrue);
        expect(checked(secondCheck),isFalse);
        await tester.tap(find.descendant(of:second,matching:find.text('Beta')));await tester.pumpAndSettle();
        expect(checked(firstCheck),isTrue);
        expect(checked(secondCheck),isTrue);
        expect(find.byType(Dialog),findsNothing);
        await tester.tap(firstCheck);await tester.pumpAndSettle();
        expect(checked(firstCheck),isFalse);
        expect(checked(secondCheck),isTrue);
        await tester.tap(select);await tester.pumpAndSettle();
        expect(checked(firstCheck),isTrue);
        expect(checked(secondCheck),isFalse);
        await tester.enterText(find.byType(TextField).first,'echo ready');await tester.pump();
        await tester.ensureVisible(run);await tester.pumpAndSettle();
        await tester.tap(run);await tester.pumpAndSettle();
        expect(find.text('Execute on 1 selected servers?'),findsOneWidget);
        expect(find.text('Alpha\n\necho ready'),findsOneWidget);
        await tester.tap(find.text('Cancel'));await tester.pumpAndSettle();
        expect(tester.takeException(),isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
    library.dispose();online.dispose();offline.dispose();
    await tester.binding.setSurfaceSize(null);
  });
}
