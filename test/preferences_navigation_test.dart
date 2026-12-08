import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:serverbox/main.dart';
import 'package:serverbox/preferences.dart';
import 'package:serverbox/about.dart';
import 'package:serverbox/android_update.dart';
import 'package:serverbox/profile_transfer.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(()=>FlutterSecureStorage.setMockInitialValues({}));
  testWidgets('desktop Preferences has independent pages without duplicate theme shortcut',(tester)async{
    await tester.binding.setSurfaceSize(const Size(1100,800));
    final prefs=Preferences();
    for(final brightness in Brightness.values){
      await tester.pumpWidget(MaterialApp(theme:ThemeData(brightness:brightness),home:Dashboard(
        key:ValueKey(brightness),preferences:prefs,loadProfiles:()async=>[])));
      await tester.pumpAndSettle();
      expect(find.text('PREFERENCES'),findsOneWidget);
      expect(find.text('Light theme'),findsNothing);
      expect(find.text('Dark theme'),findsNothing);
      Future<void> open(String title)async{
        final nav=find.ancestor(of:find.text(title),matching:find.byType(InkWell)).first;
        await tester.ensureVisible(nav);await tester.pumpAndSettle();
        await tester.tap(nav);await tester.pumpAndSettle();
      }
      await open('Settings');
      expect(find.text('Theme'),findsOneWidget);
      expect(find.byType(ProfileTransfer),findsNothing);
      expect(find.byType(WindowsUpdatePanel),findsNothing);
      expect(find.byType(AboutPanel),findsNothing);
      await open('Profile transfer');
      expect(find.text('Export profiles'),findsOneWidget);
      expect(find.text('Import profiles'),findsOneWidget);
      expect(find.text('Export'),findsOneWidget);
      expect(find.text('Import'),findsOneWidget);
      await open('Updates');
      expect(find.byType(UpdateStatusPanel),findsOneWidget);
      expect(find.text('Installed version'),findsOneWidget);
      expect(find.text(appVersion),findsOneWidget);
      expect(find.text('Automatic updates'),findsOneWidget);
      expect(find.text('Check for updates'),findsOneWidget);
      await open('About');
      expect(find.byType(AboutPanel),findsOneWidget);
      expect(find.byType(ServerboxLogo),findsOneWidget);
      expect(find.text('Windows'),findsOneWidget);
      expect(find.text('GitHub repository'),findsNothing);
      expect(tester.takeException(),isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
    prefs.dispose();await tester.binding.setSurfaceSize(null);
  });
  testWidgets('download percentage is separately centered below status and progress is accurate',(tester)async{
    final updater=AndroidUpdate();
    updater.apply({'state':'downloading','version':'0.3.9','progress':10});
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ListView(children:[
      AndroidUpdatePanel(updater:updater,version:'0.3.8',mobile:true),
    ]))));
    await tester.pump();
    final message=find.text('Downloading version 0.3.9…');
    final percent=find.text('10%');
    expect(message,findsOneWidget);
    expect(percent,findsOneWidget);
    expect(tester.getTopLeft(percent).dy,greaterThan(tester.getBottomLeft(message).dy));
    expect(tester.getCenter(percent).dx,closeTo(tester.getCenter(message).dx,.1));
    expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value,.1);
    updater.apply({'state':'downloading','version':'0.3.9','progress':64});
    await tester.pump();
    expect(find.text('10%'),findsNothing);
    expect(find.text('64%'),findsOneWidget);
    updater.apply({'state':'ready','version':'0.3.9','progress':100});await tester.pump();
    expect(find.text('64%'),findsNothing);
    expect(find.text('Install'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());updater.dispose();
  });
}
