import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class Preferences extends ChangeNotifier {
  static const store = FlutterSecureStorage();
  ThemeMode theme = ThemeMode.dark;
  int interval = 8, timeout = 8, retry = 8, history = 10000;
  double font = 14;
  bool terminalDefault = true, alerts = true;
  Rect? bounds;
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
      'bounds':bounds == null ? null : [bounds!.left,bounds!.top,bounds!.width,bounds!.height],
    }));
  }
  void change(VoidCallback action) { action(); notifyListeners(); save().catchError((Object _) {}); }
}

class SettingsWorkspace extends StatefulWidget {
  const SettingsWorkspace({super.key, required this.prefs, required this.version});
  final Preferences prefs;
  final String version;
  @override
  State<SettingsWorkspace> createState() => _SettingsWorkspaceState();
}
class _SettingsWorkspaceState extends State<SettingsWorkspace> {
  bool checking=false;
  String update = 'Automatic updates are checked at launch and every 30 minutes.';
  void status() {
    try {
      final marker = Platform.environment['SERVERBOX_HEALTH_FILE'];
      if (marker == null) { setState(() => update = 'Start the application using the SERVERBOX launcher to enable automatic updates.'); return; }
      final dir = File(marker).parent;
      final file = File('${dir.path}${Platform.pathSeparator}state.json');
      final state = file.existsSync() ? jsonDecode(file.readAsStringSync()) as Map<String,dynamic> : <String,dynamic>{};
      final pending = state['Pending'] as String? ?? '';
      setState(() => update = pending.isEmpty ? 'No staged update. The launcher checks automatically.' : 'Version $pending is ready for the next launch.');
    } catch (_) { setState(() => update = 'Update status is temporarily unavailable.'); }
  }
  Future<void> checkLatest() async {
    if(checking)return;
    status();
    if(update.contains('ready for the next launch'))return;
    setState(()=>checking=true);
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
      if(mounted)setState(()=>update=newer?'Version $version available. The launcher downloads updates automatically.':'You are using the latest version.');
    }catch(e){if(mounted)setState(()=>update='Could not check for updates. Try again later.');}
    finally{client.close(force:true);if(mounted)setState(()=>checking=false);}
  }
  @override
  void initState() { super.initState(); status(); }
  @override
  Widget build(BuildContext context) {
    final p = widget.prefs;
    Widget section(String name,List<Widget> children) => Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(name,style: const TextStyle(fontSize: 18,fontWeight: FontWeight.w700)), const SizedBox(height:8), ...children,
    ])));
    Widget choices(String title,int current,List<int> values,ValueChanged<int> change,String unit) => ListTile(title:Text(title),trailing:DropdownButton<int>(value:current,items:[
      for(final v in {...values,current}.toList()..sort()) DropdownMenuItem(value:v,child:Text('$v $unit')),
    ],onChanged:(v){if(v!=null){p.change(()=>change(v));setState((){});}}));
    return ListView(children:[
      const Text('Settings',style:TextStyle(fontSize:30,fontWeight:FontWeight.w700)),const SizedBox(height:18),
      section('Appearance', [ListTile(title:const Text('Theme'),trailing:DropdownButton<ThemeMode>(value:p.theme,items:[
        for(final v in ThemeMode.values) DropdownMenuItem(value:v,child:Text(v.name)),
      ],onChanged:(v){if(v!=null){p.change(()=>p.theme=v);setState((){});}}))]),
      section('Monitoring', [choices('Refresh interval',p.interval,[5,8,15,30,60],(v)=>p.interval=v,'sec')]),
      section('Notifications', [SwitchListTile(title:const Text('Show high resource / connection alerts'),subtitle:const Text('In-app alerts'),value:p.alerts,onChanged:(v){p.change(()=>p.alerts=v);setState((){});})]),
      section('Terminal', [choices('Font size',p.font.round(),[12,14,16,18,20,24],(v)=>p.font=v.toDouble(),'pt'),
        choices('Scrollback (new sessions)',p.history,[1000,5000,10000,20000,30000],(v)=>p.history=v,'lines'),
        SwitchListTile(title:const Text('Colored terminal palette'),value:p.terminalDefault,onChanged:(v){p.change(()=>p.terminalDefault=v);setState((){});})]),
      section('Connection', [choices('TCP connect timeout',p.timeout,[5,8,15,20,30],(v)=>p.timeout=v,'sec'),
        choices('Initial retry delay',p.retry,[5,8,15,30,60],(v)=>p.retry=v,'sec')]),
      section('Updates', [ListTile(title:Text('Installed version ${widget.version}'),subtitle:Text(update),trailing:IconButton(onPressed:checking?null:checkLatest,icon:const Icon(Icons.refresh),tooltip:'Check for updates'))]),
      section('About',[const ListTile(title:Text('SERVERBOX'),subtitle:Text('Agentless SSH infrastructure workspace\nhttps://github.com/rahavard01/SERVERBOX'))]),
    ]);
  }
}
).hasMatch(tag)||j['draft']==true||j['prerelease']==true)throw StateError('No regular release');
      final version=tag.substring(1);
      final a=version.split('.').map(int.parse).toList(),b=widget.version.split('.').map(int.parse).toList();
      var newer=false;
      for(var i=0;i<3;i++){if(a[i]!=b[i]){newer=a[i]>b[i];break;}}
      if(mounted)setState(()=>update=newer?'Version $version available. The launcher downloads updates automatically.':'You are using the latest version.');
    }catch(e){if(mounted)setState(()=>update='Could not check for updates. Try again later.');}
    finally{client.close(force:true);if(mounted)setState(()=>checking=false);}
  }
  @override
  void initState() { super.initState(); status(); }
  @override
  Widget build(BuildContext context) {
    final p = widget.prefs;
    Widget section(String name,List<Widget> children) => Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(name,style: const TextStyle(fontSize: 18,fontWeight: FontWeight.w700)), const SizedBox(height:8), ...children,
    ])));
    Widget choices(String title,int current,List<int> values,ValueChanged<int> change,String unit) => ListTile(title:Text(title),trailing:DropdownButton<int>(value:current,items:[
      for(final v in {...values,current}.toList()..sort()) DropdownMenuItem(value:v,child:Text('$v $unit')),
    ],onChanged:(v){if(v!=null){p.change(()=>change(v));setState((){});}}));
    return ListView(children:[
      const Text('Settings',style:TextStyle(fontSize:30,fontWeight:FontWeight.w700)),const SizedBox(height:18),
      section('Appearance', [ListTile(title:const Text('Theme'),trailing:DropdownButton<ThemeMode>(value:p.theme,items:[
        for(final v in ThemeMode.values) DropdownMenuItem(value:v,child:Text(v.name)),
      ],onChanged:(v){if(v!=null){p.change(()=>p.theme=v);setState((){});}}))]),
      section('Monitoring', [choices('Refresh interval',p.interval,[5,8,15,30,60],(v)=>p.interval=v,'sec'),
        SwitchListTile(title:const Text('Show high resource / connection alerts'),subtitle:const Text('In-app alerts'),value:p.alerts,onChanged:(v){p.change(()=>p.alerts=v);setState((){});})]),
      section('Terminal', [choices('Font size',p.font.round(),[12,14,16,18,20,24],(v)=>p.font=v.toDouble(),'pt'),
        choices('Scrollback (new sessions)',p.history,[1000,5000,10000,20000,30000],(v)=>p.history=v,'lines'),
        SwitchListTile(title:const Text('Colored terminal palette'),value:p.terminalDefault,onChanged:(v){p.change(()=>p.terminalDefault=v);setState((){});})]),
      section('Connection', [choices('TCP connect timeout',p.timeout,[5,8,15,20,30],(v)=>p.timeout=v,'sec'),
        choices('Initial retry delay',p.retry,[5,8,15,30,60],(v)=>p.retry=v,'sec')]),
      section('Updates', [ListTile(title:Text('Installed version ${widget.version}'),subtitle:Text(update),trailing:IconButton(onPressed:status,icon:const Icon(Icons.refresh),tooltip:'Refresh update status'))]),
      section('About',[const ListTile(title:Text('SERVERBOX'),subtitle:Text('Agentless SSH infrastructure workspace\nhttps://github.com/rahavard01/SERVERBOX'))]),
    ]);
  }
}
