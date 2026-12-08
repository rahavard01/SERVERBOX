import 'dart:async';
import 'settings_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AndroidUpdate extends ChangeNotifier {
  static const channel=MethodChannel('com.serverbox.serverbox/update');
  String state='idle',version='';
  int progress=0;
  bool busy=false,disposed=false;
  Timer? poller;
  void apply(dynamic raw){
    if(disposed||raw is! Map)return;
    state=raw['state'] as String? ?? 'idle';
    version=raw['version'] as String? ?? '';
    progress=(raw['progress'] as num? ?? 0).toInt();
    notifyListeners();
  }
  Future<void> check()async{
    if(busy||disposed)return;
    busy=true;state='checking';notifyListeners();
    poller=Timer.periodic(const Duration(seconds:1),(_)async{
      try{apply(await channel.invokeMethod('status'));}catch(_){}
    });
    try{apply(await channel.invokeMethod('check'));}
    catch(_){if(!disposed){state='unavailable';notifyListeners();}}
    finally{poller?.cancel();busy=false;if(!disposed)notifyListeners();}
  }
  Future<void> install()async{
    if(busy||disposed)return;
    busy=true;notifyListeners();
    try{apply(await channel.invokeMethod('install'));}
    catch(_){if(!disposed){state='installError';notifyListeners();}}
    finally{busy=false;if(!disposed)notifyListeners();}
  }
  @override
  void dispose(){disposed=true;poller?.cancel();super.dispose();}
}

class AndroidUpdatePanel extends StatelessWidget {
  const AndroidUpdatePanel({super.key,required this.updater,required this.version,this.mobile=false});
  final AndroidUpdate updater;
  final String version;
  final bool mobile;
  @override
  Widget build(BuildContext context)=>ListenableBuilder(listenable:updater,builder:(context,_){
    final state=updater.state;
    final message=switch(state){
      'checking'=>'Checking for updates…',
      'downloading'=>'Downloading version ${updater.version}… ${updater.progress}%',
      'ready'=>'A new version of SERVERBOX is ready to install.',
      'permission'=>'Allow installation from this source, then tap Install again.',
      'installError'=>'Installation could not start. Check again.',
      'latest'=>'You are using the latest version.',
      'unavailable'=>'Could not check for updates. Try again later.',
      'debug'=>'Automatic updates require an official signed release.',
      _=>'Updates are checked automatically.',
    };
    if(mobile)return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Card(child:Padding(padding:const EdgeInsets.all(24),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Center(child:updater.busy?const SizedBox.square(dimension:42,child:CircularProgressIndicator(strokeWidth:3)):Icon(
          switch(state){'latest'=>Icons.check_circle_outline,'ready'||'permission'=>Icons.system_update,'unavailable'||'installError'=>Icons.error_outline,_=>Icons.system_update_alt},
          size:48,color:state=='latest'?const Color(0xff00b961):Theme.of(context).colorScheme.primary)),
        const SizedBox(height:16),
        Text(state=='latest'?"You're up to date":message,textAlign:TextAlign.center,style:const TextStyle(fontSize:20,fontWeight:FontWeight.w700)),
        const SizedBox(height:16),
        const Text('Installed version',textAlign:TextAlign.center),
        const SizedBox(height:4),
        Text(version,textAlign:TextAlign.center,style:const TextStyle(fontSize:28,fontWeight:FontWeight.w700)),
        if(state=='downloading')...[
          const SizedBox(height:16),LinearProgressIndicator(value:(updater.progress/100).clamp(0.0,1.0).toDouble()),
        ],
        const SizedBox(height:20),
        FilledButton(onPressed:updater.busy?null:updater.check,child:const Text('Check for updates')),
        if(state=='ready'||state=='permission')...[
          const SizedBox(height:8),FilledButton(onPressed:updater.busy?null:updater.install,child:const Text('Install')),
        ],
      ]))),
      const SizedBox(height:8),
      const SettingsSection(title:'Automatic updates',children:[
        ListTile(contentPadding:EdgeInsets.zero,leading:Icon(Icons.schedule),subtitle:Text('Updates are checked at launch and every 30 minutes while the app is active.')),
      ]),
    ]);
    return SettingsSection(title:'Updates',children:[
      ListTile(title:Text('Installed version $version'),subtitle:Text(message),
        trailing:IconButton(onPressed:updater.busy?null:updater.check,icon:updater.busy?const SizedBox.square(dimension:18,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.refresh),tooltip:'Check for updates')),
      if(state=='downloading')Padding(padding:const EdgeInsets.fromLTRB(16,0,16,8),child:LinearProgressIndicator(value:updater.progress/100)),
      if(state=='ready'||state=='permission')Padding(padding:const EdgeInsets.fromLTRB(16,8,16,8),child:FilledButton(onPressed:updater.busy?null:updater.install,child:const Text('Install'))),
    ]);
  });
}
