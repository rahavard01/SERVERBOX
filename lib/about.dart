import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'settings_section.dart';

class ServerboxLogo extends StatelessWidget {
  const ServerboxLogo({super.key,this.size=44});
  final double size;
  @override
  Widget build(BuildContext context)=>Semantics(label:'SERVERBOX logo',image:true,child:SizedBox.square(dimension:size,child:CustomPaint(painter:_LogoPainter())));
}
class _LogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas,Size size){
    canvas.save();canvas.scale(size.width/64,size.height/64);
    final rect=const Rect.fromLTWH(0,0,64,64);
    canvas.drawRRect(RRect.fromRectAndRadius(rect,const Radius.circular(13)),Paint()..shader=const LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xff203f65),Color(0xff11233a),Color(0xff0e1a2d)]).createShader(rect));
    for(final y in [15.0,28.0,41.0]){
      final frame=RRect.fromRectAndRadius(Rect.fromLTWH(9,y,46,10),const Radius.circular(3));
      canvas.drawRRect(frame,Paint()..color=const Color(0xff112437));
      canvas.drawRRect(frame,Paint()..color=const Color(0xffebf5fc)..style=PaintingStyle.stroke..strokeWidth=1.8);
      canvas.drawCircle(Offset(16,y+5),1.65,Paint()..color=const Color(0xff3ce4ad));
      canvas.drawLine(Offset(23,y+5),Offset(48,y+5),Paint()..color=const Color(0xff56bbff)..strokeWidth=2.2..strokeCap=StrokeCap.round);
    }
    canvas.restore();
  }
  @override
  bool shouldRepaint(covariant _LogoPainter oldDelegate)=>false;
}

class AboutPanel extends StatelessWidget {
  const AboutPanel({super.key,required this.version,required this.platform,this.showTitle=true});
  final String version,platform;
  final bool showTitle;
  Future<void> openRepository(BuildContext context)async{
    try{
      if(await launchUrl(Uri.https('github.com','/rahavard01/SERVERBOX'),mode:LaunchMode.externalApplication))return;
    }catch(_){}
    if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Could not open the GitHub repository.')));
  }
  @override
  Widget build(BuildContext context){
    final children=<Widget>[
      const ListTile(contentPadding:EdgeInsets.zero,leading:ServerboxLogo(),title:Text('SERVERBOX',style:TextStyle(fontWeight:FontWeight.w600)),subtitle:Text('Agentless SSH infrastructure workspace')),
      const Divider(height:20),
      ListTile(contentPadding:EdgeInsets.zero,dense:true,title:const Text('Version'),trailing:Text(version)),
      ListTile(contentPadding:EdgeInsets.zero,dense:true,title:const Text('Platform'),trailing:Text(platform)),
      const Divider(height:20),
      ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.code),title:const Text('GitHub repository'),trailing:const Icon(Icons.open_in_new,size:18),onTap:()=>openRepository(context)),
    ];
    return showTitle?SettingsSection(title:'About',children:children):Card(child:Padding(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:children)));
  }
}
