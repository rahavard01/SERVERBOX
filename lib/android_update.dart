import 'dart:async';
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
    return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('Updates',style:TextStyle(fontSize:18,fontWeight:FontWeight.w700)),
      const SizedBox(height:6),Text('Installed version $version'),const SizedBox(height:4),Text(message),
      if(state=='downloading')Padding(padding:const EdgeInsets.only(top:8),child:LinearProgressIndicator(value:updater.progress/100)),
      const SizedBox(height:8),
      Wrap(spacing:8,children:[
        OutlinedButton(onPressed:updater.busy?null:updater.check,child:const Text('Check for updates')),
        if(state=='ready'||state=='permission')FilledButton(onPressed:updater.busy?null:updater.install,child:const Text('Install')),
      ]),
    ])));
  });
}
