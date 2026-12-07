import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'server.dart';
import 'terminal.dart';
import 'files.dart';
import 'management.dart';
import 'forwarding.dart';
import 'scripts.dart';
import 'metric_details.dart';

const _blue = Color(0xff54b9ff);
const _mint = Color(0xff38d4a5);
const _violet = Color(0xffba9aff);

class ServerDetails extends StatefulWidget {
  const ServerDetails({super.key, required this.server, required this.hub, required this.library, this.initialTab = 0, this.embedded = false, this.onBack,this.onEdit, this.mobile=false});
  final Server server;
  final TerminalHub hub;
  final ScriptLibrary library;
  final int initialTab;
  final bool embedded,mobile;
  final VoidCallback? onBack,onEdit;
  @override
  State<ServerDetails> createState() => _ServerDetailsState();
}
class _ServerDetailsState extends State<ServerDetails> {
  Timer? _timer;
  late int selected;
  final visited = <int>{};
  @override
  void initState() {
    super.initState();
    selected = widget.initialTab;
    visited.add(selected);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }
  @override
  void dispose() { _timer?.cancel(); super.dispose(); }
  void select(int index){FocusManager.instance.primaryFocus?.unfocus();setState((){selected=index;visited.add(index);});}
  Widget mobileShortcuts(){
    final actions=<({String title,IconData icon,VoidCallback action})>[
      (title:'Terminal',icon:Icons.terminal,action:()=>select(1)),
      (title:'Files',icon:Icons.folder_open,action:()=>select(2)),
      (title:'Scripts',icon:Icons.code,action:()=>select(3)),
      (title:'Processes',icon:Icons.list_alt,action:()=>select(4)),
      (title:'Services',icon:Icons.settings_outlined,action:()=>select(5)),
      (title:'Docker',icon:Icons.inventory_2_outlined,action:()=>select(6)),
      (title:'Tunnels',icon:Icons.swap_horiz,action:()=>select(7)),
      if(widget.onEdit!=null)(title:'Edit profile',icon:Icons.edit_outlined,action:widget.onEdit!),
    ];
    return GridView.count(crossAxisCount:4,shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),childAspectRatio:1.25,mainAxisSpacing:6,crossAxisSpacing:6,children:[
      for(final action in actions)Card(margin:EdgeInsets.zero,clipBehavior:Clip.antiAlias,child:InkWell(onTap:action.action,child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
        Icon(action.icon,color:Theme.of(context).colorScheme.primary,size:22),const SizedBox(height:3),Text(action.title,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:10)),
      ]))),
    ]);
  }
  Widget mobileDetails(){
    final s=widget.server;
    final labels=['Overview','Terminal','Files','Scripts','Processes','Services','Docker','Tunnels'];
    return Scaffold(
      appBar:selected==1?null:AppBar(
        leading:IconButton(tooltip:'Back',onPressed:selected==0?widget.onBack:()=>select(0),icon:const Icon(Icons.arrow_back)),
        title:Text(selected==0?s.name:labels[selected]),
        actions:[Padding(padding:const EdgeInsets.only(right:12),child:Center(child:Text(s.sample==null?'Disconnected':'● Online',style:TextStyle(color:s.sample==null?Colors.orangeAccent:_mint))))],
      ),
      body:Padding(padding:const EdgeInsets.fromLTRB(10,4,10,10),child:IndexedStack(index:selected,children:[
        _Overview(server:s,shortcuts:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('${s.user}@${s.host}:${s.port}',style:const TextStyle(color:Colors.grey)),const SizedBox(height:12),mobileShortcuts(),const SizedBox(height:14),
          const Text('Metrics',style:TextStyle(fontSize:20,fontWeight:FontWeight.w700)),const SizedBox(height:8),
        ])),
        selected==1?TerminalWorkspace(hub:widget.hub,server:s,servers:[s],mobile:true,library:widget.library,onBack:()=>select(0)):const SizedBox.shrink(),
        visited.contains(2)?FileWorkspace(server:s,active:selected==2):const SizedBox.shrink(),
        visited.contains(3)?_CommandPanel(server:s,library:widget.library,title:'Scripts',description:'Run a command or choose a saved script.',custom:true):const SizedBox.shrink(),
        visited.contains(4)?ManagementWorkspace(server:s,kind:ManagementKind.processes,active:selected==4):const SizedBox.shrink(),
        visited.contains(5)?ManagementWorkspace(server:s,kind:ManagementKind.services,active:selected==5):const SizedBox.shrink(),
        visited.contains(6)?ManagementWorkspace(server:s,kind:ManagementKind.docker,active:selected==6):const SizedBox.shrink(),
        visited.contains(7)?ForwardingWorkspace(server:s):const SizedBox.shrink(),
      ])),
    );
  }
  @override
  Widget build(BuildContext context) {
    final s = widget.server;
    if(widget.mobile)return mobileDetails();
    return Scaffold(
      appBar: AppBar(leading: widget.embedded ? IconButton(onPressed:widget.onBack,icon:const Icon(Icons.arrow_back),tooltip:'Back to servers') : null, title: Text(s.name), backgroundColor: Colors.transparent,
        actions: [Padding(padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Center(child: Text(s.sample == null ? 'Disconnected' : '●  Live SSH',
            style: TextStyle(color: s.sample == null ? Colors.orangeAccent : _mint))))]),
      body: Padding(padding: widget.mobile?const EdgeInsets.fromLTRB(12,6,12,12):const EdgeInsets.fromLTRB(28, 6, 28, 22),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${s.user}@${s.host}:${s.port}', style: const TextStyle(color: Colors.grey)),
          const SizedBox(height: 12),
          SizedBox(height:42,child:ListView(scrollDirection:Axis.horizontal,children: [
            for (final (i, item) in ['Overview', 'Terminal', 'Files', 'Scripts', 'Processes', 'Services', 'Docker', 'Tunnels'].indexed)
              Padding(padding:const EdgeInsets.only(right:8),child:ChoiceChip(label: Text(item), selected: selected == i, onSelected: (_) => setState(() { selected = i; visited.add(i); }))),
          ])),
          const SizedBox(height: 12),
          Expanded(child: IndexedStack(index: selected, children: [
            _Overview(server: s),
            selected == 1 ? TerminalWorkspace(hub: widget.hub, server: s, servers: [s],mobile:widget.mobile,library:widget.library) : const SizedBox.shrink(),
            visited.contains(2) ? FileWorkspace(server: s, active: selected == 2) : const SizedBox.shrink(),
            visited.contains(3) ? _CommandPanel(server: s, library: widget.library, title: 'Scripts', description: 'Run a command or choose a saved script. Results and exit status appear below.', custom: true) : const SizedBox.shrink(),
            visited.contains(4) ? ManagementWorkspace(server: s, kind: ManagementKind.processes, active: selected == 4) : const SizedBox.shrink(),
            visited.contains(5) ? ManagementWorkspace(server: s, kind: ManagementKind.services, active: selected == 5) : const SizedBox.shrink(),
            visited.contains(6) ? ManagementWorkspace(server: s, kind: ManagementKind.docker, active: selected == 6) : const SizedBox.shrink(),
            visited.contains(7) ? ForwardingWorkspace(server: s) : const SizedBox.shrink(),
          ])),
        ])),
    );
  }
}

String bytes(num? v) {
  if (v == null) return '—';
  if (v >= 1073741824) return '${(v / 1073741824).toStringAsFixed(2)} GiB';
  if (v >= 1048576) return '${(v / 1048576).toStringAsFixed(1)} MiB';
  if (v >= 1024) return '${(v / 1024).toStringAsFixed(1)} KiB';
  return '${v.toStringAsFixed(0)} B';
}
String percent(double? v) => v == null ? '—' : '${v.toStringAsFixed(1)}%';
String uptime(double? seconds) {
  if (seconds == null) return '—';
  final d = Duration(seconds: seconds.floor());
  return '${d.inDays}d ${d.inHours % 24}h ${d.inMinutes % 60}m';
}

class _Overview extends StatelessWidget {
  const _Overview({required this.server,this.shortcuts});
  final Server server;
  final Widget? shortcuts;
  @override
  Widget build(BuildContext context) {
    final s = server, m = s.sample;
    final down = m?.rate(s.previous, false), up = m?.rate(s.previous, true);
    return LayoutBuilder(builder: (context, c) {
      final w = (c.maxWidth - (c.maxWidth > 760 ? 16 : 0)) / (c.maxWidth > 760 ? 2 : 1);
      return ListView(children: [
        if(shortcuts!=null)shortcuts!,
        if (m == null) const Padding(padding: EdgeInsets.only(bottom: 16), child: Text('No current metrics. Check the SSH connection.', style: TextStyle(color: Colors.orangeAccent))),
        Wrap(spacing: 16, runSpacing: 16, children: [
          SizedBox(width: w, child: _MetricCard(onTap: () => showMetricDetails(context,s,MetricKind.cpu), label: 'Processor', value: percent(s.cpu), subtitle: 'Load average: ${m?.load.toStringAsFixed(2) ?? '—'}', color: _blue, values: s.history, max: 100)),
          SizedBox(width: w, child: _MetricCard(onTap: () => showMetricDetails(context,s,MetricKind.memory), label: 'Memory', value: percent(m?.ram), subtitle: m == null ? '—' : '${bytes(m.ramTotal - m.ramAvailable)} / ${bytes(m.ramTotal)}', color: _mint, values: s.ramHistory, max: 100)),
          SizedBox(width: w, child: _MetricCard(onTap: () => showMetricDetails(context,s,MetricKind.disk), label: 'Root filesystem', value: percent(m?.disk), subtitle: m == null ? '—' : '${bytes(m.diskUsed)} / ${bytes(m.diskTotal)}', color: _violet, values: s.diskHistory, max: 100)),
          SizedBox(width: w, child: _MetricCard(onTap: () => showMetricDetails(context,s,MetricKind.network), label: 'Network • receive', value: down == null ? '—' : '${bytes(down)}/s', subtitle: 'Total received: ${bytes(m?.rx)}', color: _blue, values: s.rxHistory)),
          SizedBox(width: w, child: _MetricCard(onTap: () => showMetricDetails(context,s,MetricKind.network), label: 'Network • transmit', value: up == null ? '—' : '${bytes(up)}/s', subtitle: 'Total sent: ${bytes(m?.tx)}', color: _mint, values: s.txHistory)),
          SizedBox(width:w,child:Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            const Text('Disk I/O',style:TextStyle(fontWeight:FontWeight.w700)),
            const SizedBox(height:8),
            Text('Read: ${m?.diskRate(s.previous,false)==null?'—':'${bytes(m!.diskRate(s.previous,false))}/s'}'),
            Text('Write: ${m?.diskRate(s.previous,true)==null?'—':'${bytes(m!.diskRate(s.previous,true))}/s'}'),
            const Text('Whole disk counters',style:TextStyle(color:Colors.grey,fontSize:12)),
          ])))),

          SizedBox(width: w, child: Card(clipBehavior: Clip.antiAlias, child: InkWell(onTap: () => showMetricDetails(context,s,MetricKind.system),borderRadius:BorderRadius.circular(18), child: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('System uptime', style: TextStyle(color: Colors.grey)),
            const SizedBox(height: 12), Text(uptime(m?.uptime), style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12), Text('Last sample: ${m?.at.toLocal().toString().split('.').first ?? '—'}'),
            const SizedBox(height: 24), const Text('Agentless Linux telemetry', style: TextStyle(color: Colors.grey)),
          ]))))),
        ]),
      ]);
    });
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.label, required this.value, required this.subtitle, required this.color, required this.values, this.max, required this.onTap});
  final VoidCallback onTap;
  final String label, value, subtitle;
  final Color color;
  final List<double> values;
  final double? max;
  @override
  Widget build(BuildContext context) => Card(elevation: 0, clipBehavior: Clip.antiAlias, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: Theme.of(context).cardTheme.shape is RoundedRectangleBorder ? (Theme.of(context).cardTheme.shape as RoundedRectangleBorder).side : BorderSide(color: Theme.of(context).colorScheme.outlineVariant)), child: InkWell(onTap:onTap,borderRadius:BorderRadius.circular(18),child: Ink(decoration:BoxDecoration(borderRadius:BorderRadius.circular(18),gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[color.withAlpha(19),Colors.transparent,color.withAlpha(6)])),
    padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children:[Expanded(child:Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w600))),const Icon(Icons.open_in_new,size:15,color:Colors.grey)]),
      const SizedBox(height: 8), Text(value, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
      Text(subtitle, style: const TextStyle(color: Colors.grey, fontSize: 12)),
      const SizedBox(height: 16),
      _HoverGraph(values:List.of(values),color:color,maximum:max),
      const SizedBox(height: 6),
      Text(values.length < 2 ? 'Waiting for samples' : 'Latest ${values.length} samples', style: const TextStyle(color: Colors.grey, fontSize: 11)),
    ]))));
}

class _HoverGraph extends StatefulWidget {
 const _HoverGraph({required this.values,required this.color,required this.maximum});
 final List<double> values;
 final Color color;
 final double? maximum;
 @override
 State<_HoverGraph> createState()=>_HoverGraphState();
}
class _HoverGraphState extends State<_HoverGraph>{
 double? cursor;
 @override
 Widget build(BuildContext context)=>SizedBox(height:100,width:double.infinity,child:LayoutBuilder(builder:(context,c){
   final values=widget.values;
   final index=cursor==null||values.isEmpty?null:(cursor!.clamp(0,1)*(values.length-1)).round();
   return MouseRegion(onHover:(e){setState(()=>cursor=e.localPosition.dx/c.maxWidth);},onExit:(_)=>setState(()=>cursor=null),
     child:Stack(children:[
       Positioned.fill(child:CustomPaint(painter:_Graph(values,widget.color,widget.maximum))),
       if(index!=null)...[
         Positioned(left:(index/math.max(1,values.length-1)*c.maxWidth).clamp(0.0,math.max(0.0,c.maxWidth-1)).toDouble(),top:0,bottom:0,child:Container(width:1,color:widget.color.withAlpha(180))),
         Positioned(top:2,right:3,child:Container(padding:const EdgeInsets.symmetric(horizontal:8,vertical:5),decoration:BoxDecoration(color:Theme.of(context).colorScheme.surface,border:Border.all(color:widget.color.withAlpha(110)),borderRadius:BorderRadius.circular(8)),child:Text(widget.maximum==100?percent(values[index]):'${bytes(values[index])}/s',style:const TextStyle(fontSize:11,fontWeight:FontWeight.w600)))),
       ],
     ]));
 }));
}

class _Graph extends CustomPainter {
  _Graph(this.values, this.color, this.maximum);
  final List<double> values;
  final Color color;
  final double? maximum;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final grid = Paint()..color = color.withAlpha(24)..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0,y), Offset(size.width,y), grid);
    }
    if (values.length < 2) return;
    final max = maximum ?? values.fold<double>(1, (a,b) => math.max(a,b));
    final line = Path();
    for (var i = 0; i < values.length; i++) {
      final x = i * size.width / (values.length - 1);
      final y = size.height * (1 - (values[i] / max).clamp(0,1).toDouble());
      if (i == 0) { line.moveTo(x,y); } else { line.lineTo(x,y); }
    }
    final fill = Path.from(line)..lineTo(size.width, size.height)..lineTo(0,size.height)..close();
    canvas.drawPath(fill, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [color.withAlpha(64), color.withAlpha(0)]).createShader(Offset.zero & size));
    canvas.drawPath(line, Paint()..color = color..strokeWidth = 2..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round);
  }
  @override
  bool shouldRepaint(covariant _Graph oldDelegate) => oldDelegate.color!=color||oldDelegate.maximum!=maximum||!listEquals(oldDelegate.values,values);
}

class _CommandPanel extends StatefulWidget {
  const _CommandPanel({required this.server, required this.title, required this.description, required this.library, this.custom = false});
  final ScriptLibrary library;
  final Server server;
  final String title, description;
  final bool custom;
  @override
  State<_CommandPanel> createState() => _CommandPanelState();
}
class _CommandPanelState extends State<_CommandPanel> {
  final input = TextEditingController();
  bool busy = false;
  String output = '';
  String status = 'Not run';
  @override
  void dispose() { input.dispose(); super.dispose(); }
  Future<void> run() async {
    final command = input.text.trim();
    if (command.isEmpty || busy) return;
    setState(() { busy = true; status = 'Running…'; output = ''; });
    try {
      final result = await widget.server.execute(command);
      if (!mounted) return;
      setState(() {
        final text = result.stdout + (result.stderr.isEmpty ? '' : '\n[stderr]\n${result.stderr}');
        output = text.length > 100000 ? '${text.substring(0,100000)}\n[Display truncated]' : text;
        status = 'Exit code: ${result.exitCode ?? 'not reported'}';
      });
    } catch (e) {
      if (mounted) setState(() { status = 'Command failed'; output = e.toString(); });
    } finally { if (mounted) setState(() => busy = false); }
  }
  @override
  Widget build(BuildContext context)=>ListView(children:[
    Text(widget.title,style:const TextStyle(fontSize:25,fontWeight:FontWeight.w700)),
    const SizedBox(height:8),Text(widget.description,style:const TextStyle(color:Colors.grey)),
    const SizedBox(height:16),
    if(widget.custom)...[
      if(!busy)ScriptPicker(library:widget.library,input:input),
      const SizedBox(height:12),
      TextField(controller:input,readOnly:busy,minLines:2,maxLines:4,decoration:InputDecoration(labelText:'Script / command',hintText:'uname -a',border:OutlineInputBorder(borderRadius:BorderRadius.circular(18)))),
      const SizedBox(height:12),
    ],
    Wrap(spacing:16,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
      FilledButton.icon(onPressed:busy||widget.server.sample==null?null:run,icon:const Icon(Icons.play_arrow),label:const Text('Run command')),
      Text(status),
    ]),
    const SizedBox(height:16),
    Container(constraints:const BoxConstraints(minHeight:180),width:double.infinity,padding:const EdgeInsets.all(16),
      decoration:BoxDecoration(color:const Color(0xff10151f),borderRadius:BorderRadius.circular(14)),
      child:SelectableText(output.isEmpty?'No output yet.':output,style:const TextStyle(color:Color(0xffd5e2ee),fontFamily:'Consolas',fontSize:13,height:1.5))),
  ]);
}
