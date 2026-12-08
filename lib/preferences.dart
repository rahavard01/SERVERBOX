import 'dart:convert';
import 'dart:io';
import 'anchored_select.dart';
import 'android_update.dart';
import 'settings_section.dart';
import 'about.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class Preferences extends ChangeNotifier {
  static const store = FlutterSecureStorage();
  ThemeMode theme = ThemeMode.dark;
  int interval = 8, timeout = 8, retry = 8, history = 10000;
  double font = 14;
  bool terminalDefault = true, alerts = true;
  Rect? bounds;
  List<String> groups=[];
  Future<void> load() async {
    try {
      final raw = await store.read(key: 'serverbox.preferences.v1');
      if (raw == null) return;
      final j = jsonDecode(raw) as Map<String,dynamic>;
      theme = ThemeMode.values.firstWhere((v) => v.name == j['theme'], orElse: () => ThemeMode.dark);
      interval = (j['interval'] as int? ?? 8).clamp(5,60).toInt();
      timeout = (j['timeout'] as int? ?? 8).clamp(5,30).toInt();
      retry = (j['retry'] as int? ?? 8).clamp(5,60).toInt();
      history = (j['history'] as int? ?? 10000).clamp(1000,30000).toInt();
      font = (j['font'] as num? ?? 14).toDouble().clamp(11,24).toDouble();
      terminalDefault = j['terminalDefault'] as bool? ?? true;
      alerts = j['alerts'] as bool? ?? true;
      groups=(j['groups'] as List? ?? []).whereType<String>().where((s)=>s.trim().isNotEmpty).toSet().toList()..sort();
      final a = j['bounds'];
      if (a is List && a.length == 4 && a.every((v) => v is num)) {
        bounds = Rect.fromLTWH((a[0] as num).toDouble(),(a[1] as num).toDouble(),(a[2] as num).toDouble(),(a[3] as num).toDouble());
      }
    } catch (_) {}
  }
  Future<void> save() async {
    await store.write(key: 'serverbox.preferences.v1', value: jsonEncode({
      'theme':theme.name,'interval':interval,'timeout':timeout,'retry':retry,'history':history,'font':font,
      'terminalDefault':terminalDefault,'alerts':alerts,
      'groups':groups,
      'bounds':bounds == null ? null : [bounds!.left,bounds!.top,bounds!.width,bounds!.height],
    }));
  }
  void change(VoidCallback action) { action(); notifyListeners(); save().catchError((Object _) {}); }
}

class SettingsWorkspace extends StatefulWidget {
  const SettingsWorkspace({super.key, required this.prefs, required this.version, this.androidUpdate,this.transfer,this.preferencesOnly=false,this.showTitle=true});
  final Preferences prefs;
  final String version;
  final AndroidUpdate? androidUpdate;
  final Widget? transfer;
  final bool preferencesOnly,showTitle;
  @override
  State<SettingsWorkspace> createState() => _SettingsWorkspaceState();
}
class _SettingsWorkspaceState extends State<SettingsWorkspace> {
  @override
  Widget build(BuildContext context) {
    final p = widget.prefs;
    Widget section(String name,List<Widget> children) => SettingsSection(title:name,children:children);
    Widget choices(String title,int current,List<int> values,ValueChanged<int> change,String unit) => ListTile(
      title:Text(title),trailing:AnchoredSelect<int>(label:'$current $unit',width:155,options:[
        for(final v in {...values,current}.toList()..sort()) SelectOption(v,'$v $unit',icon:v==current?Icons.check:null),
      ],onSelected:(v){p.change(()=>change(v));setState((){});}));
    return ListView(children:[
      if(widget.showTitle)...[const Text('Settings',style:TextStyle(fontSize:30,fontWeight:FontWeight.w700)),const SizedBox(height:18)],
      section('Appearance', [ListTile(title:const Text('Theme'),trailing:AnchoredSelect<ThemeMode>(label:p.theme.name,width:155,options:[
        for(final v in ThemeMode.values) SelectOption(v,v.name,icon:v==p.theme?Icons.check:null),
      ],onSelected:(v){p.change(()=>p.theme=v);setState((){});}))]),
      section('Monitoring', [choices('Refresh interval',p.interval,[5,8,15,30,60],(v)=>p.interval=v,'sec')]),
      section('Notifications', [SwitchListTile(title:const Text('Show high resource / connection alerts'),subtitle:const Text('In-app alerts'),value:p.alerts,onChanged:(v){p.change(()=>p.alerts=v);setState((){});})]),
      section('Terminal', [choices('Font size',p.font.round(),[12,14,16,18,20,24],(v)=>p.font=v.toDouble(),'pt'),
        choices('Scrollback (new sessions)',p.history,[1000,5000,10000,20000,30000],(v)=>p.history=v,'lines'),
        SwitchListTile(title:const Text('Colored terminal palette'),value:p.terminalDefault,onChanged:(v){p.change(()=>p.terminalDefault=v);setState((){});})]),
      section('Connection', [choices('TCP connect timeout',p.timeout,[5,8,15,20,30],(v)=>p.timeout=v,'sec'),
        choices('Initial retry delay',p.retry,[5,8,15,30,60],(v)=>p.retry=v,'sec')]),
      if(!widget.preferencesOnly)...[
      if(widget.androidUpdate!=null)AndroidUpdatePanel(updater:widget.androidUpdate!,version:widget.version)else WindowsUpdatePanel(version:widget.version),
      if(widget.transfer!=null)widget.transfer!,
      AboutPanel(version:widget.version,platform:'Windows'),
      ],
    ]);
  }
}

class WindowsUpdatePanel extends StatefulWidget {
  const WindowsUpdatePanel({super.key,required this.version});
  final String version;
  @override
  State<WindowsUpdatePanel> createState()=>_WindowsUpdatePanelState();
}
class _WindowsUpdatePanelState extends State<WindowsUpdatePanel>{
  bool checking=false;
  String state='idle';
  String message='Automatic updates are checked at launch and every 30 minutes.';
  String? pendingVersion(){
    final marker=Platform.environment['SERVERBOX_HEALTH_FILE'];
    if(marker==null||marker.isEmpty)return null;
    final file=File('${File(marker).parent.path}${Platform.pathSeparator}state.json');
    if(!file.existsSync())return null;
    final data=jsonDecode(file.readAsStringSync()) as Map<String,dynamic>;
    final pending=data['Pending'] as String? ?? '';
    return pending.isEmpty?null:pending;
  }
  void status(){
    try{
      final pending=pendingVersion();
      if(pending!=null){state='ready';message='Version $pending is ready for the next launch.';return;}
      state='idle';
      message=Platform.environment['SERVERBOX_HEALTH_FILE']==null?
        'Start the application using the SERVERBOX launcher to enable automatic updates.':
        'No staged update. The launcher checks automatically.';
    }catch(_){state='unavailable';message='Update status is temporarily unavailable.';}
  }
  @override
  void initState(){super.initState();status();}
  Future<void> checkLatest()async{
    if(checking)return;
    setState(status);
    if(state=='ready')return;
    setState((){checking=true;state='checking';message='Checking for updates…';});
    final client=HttpClient()..connectionTimeout=const Duration(seconds:8);
    try{
      final req=await client.getUrl(Uri.https('api.github.com','/repos/rahavard01/SERVERBOX/releases/latest')).timeout(const Duration(seconds:10));
      req.followRedirects=false;
      req.headers.set('User-Agent','SERVERBOX');
      final res=await req.close().timeout(const Duration(seconds:10));
      if(res.statusCode!=200)throw StateError('HTTP ${res.statusCode}');
      final body=await res.transform(utf8.decoder).join().timeout(const Duration(seconds:10));
      final j=jsonDecode(body) as Map<String,dynamic>;
      final tag=j['tag_name'] as String? ?? '';
      if(!RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(tag)||j['draft']==true||j['prerelease']==true)throw StateError('No regular release');
      final version=tag.substring(1);
      final a=version.split('.').map(int.parse).toList(),b=widget.version.split('.').map(int.parse).toList();
      var newer=false;
      for(var i=0;i<3;i++){if(a[i]!=b[i]){newer=a[i]>b[i];break;}}
      if(mounted)setState((){
        final pending=pendingVersion();
        if(pending!=null){state='ready';message='Version $pending is ready for the next launch.';}
        else{state=newer?'available':'latest';message=newer?'Version $version available. The launcher downloads updates automatically.':"You're up to date";}
      });
    }catch(_){if(mounted)setState((){state='unavailable';message='Could not check for updates. Try again later.';});}
    finally{client.close(force:true);if(mounted)setState(()=>checking=false);}
  }
  @override
  Widget build(BuildContext context)=>UpdateStatusPanel(
    version:widget.version,status:state,message:message,busy:checking,onCheck:checking?null:checkLatest,
    automaticDescription:'The launcher checks at startup and every 30 minutes. Downloaded updates are applied on the next launch.',
  );
}
