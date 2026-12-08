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
  const AndroidUpdatePanel({super.key,required this.updater,required this.version});
  final AndroidUpdate updater;
  final String version;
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
    return SettingsSection(title:'Updates',children:[
      ListTile(title:Text('Installed version $version'),subtitle:Text(message),
        trailing:IconButton(onPressed:updater.busy?null:updater.check,icon:updater.busy?const SizedBox.square(dimension:18,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.refresh),tooltip:'Check for updates')),
      if(state=='downloading')Padding(padding:const EdgeInsets.fromLTRB(16,0,16,8),child:LinearProgressIndicator(value:updater.progress/100)),
      if(state=='ready'||state=='permission')Padding(padding:const EdgeInsets.fromLTRB(16,8,16,8),child:FilledButton(onPressed:updater.busy?null:updater.install,child:const Text('Install'))),
    ]);
  });
}
