import 'package:flutter/material.dart';

enum ServerConnection { online, connecting, unreachable }

ServerConnection serverConnection({required bool online,required bool failed}) =>
  online?ServerConnection.online:failed?ServerConnection.unreachable:ServerConnection.connecting;

class ServerStatusDot extends StatefulWidget {
  const ServerStatusDot({super.key,required this.status});
  final ServerConnection status;
  @override
  State<ServerStatusDot> createState()=>_ServerStatusDotState();
}
class _ServerStatusDotState extends State<ServerStatusDot> with SingleTickerProviderStateMixin {
  late final AnimationController pulse=AnimationController(vsync:this,duration:const Duration(milliseconds:1600));
  void sync(){
    if(widget.status==ServerConnection.online&&!MediaQuery.disableAnimationsOf(context)){
      if(!pulse.isAnimating)pulse.repeat();
    }else{pulse.stop();pulse.value=0;}
  }
  @override
  void didChangeDependencies(){super.didChangeDependencies();sync();}
  @override
  void didUpdateWidget(covariant ServerStatusDot oldWidget){super.didUpdateWidget(oldWidget);if(oldWidget.status!=widget.status)sync();}
  @override
  void dispose(){pulse.dispose();super.dispose();}
  @override
  Widget build(BuildContext context){
    final color=switch(widget.status){
      ServerConnection.online=>const Color(0xff00d85b),
      ServerConnection.connecting=>const Color(0xffe5a329),
      ServerConnection.unreachable=>const Color(0xffef5350),
    };
    final label=switch(widget.status){ServerConnection.online=>'Online',ServerConnection.connecting=>'Connecting',ServerConnection.unreachable=>'Unreachable'};
    return Tooltip(message:label,child:Semantics(label:label,child:RepaintBoundary(child:SizedBox.square(dimension:24,child:AnimatedBuilder(animation:pulse,builder:(context,_){
      final t=pulse.value;
      return Stack(alignment:Alignment.center,children:[
        if(widget.status==ServerConnection.online&&!MediaQuery.disableAnimationsOf(context))
          Container(width:10+14*t,height:10+14*t,decoration:BoxDecoration(shape:BoxShape.circle,color:color.withAlpha((95*(1-t)).round()))),
        Container(width:10,height:10,decoration:BoxDecoration(color:color,shape:BoxShape.circle)),
      ]);
    })))));
  }
}
