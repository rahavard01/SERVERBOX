import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'server.dart';

const processCommand = r'''
export LC_ALL=C
clock=$(getconf CLK_TCK 2>/dev/null || echo 100)
a=$(mktemp) || exit 1
b=$(mktemp) || { rm -f "$a"; exit 1; }
trap 'rm -f "$a" "$b"' EXIT HUP INT TERM
snap() {
  awk '{ pid=$1; sub(/^.*\) /,""); if (NF>=20) print pid,$12+$13,$20 }' /proc/[0-9]*/stat 2>/dev/null || :
}
t1=$(awk '{print $1}' /proc/uptime)
snap > "$a"
sleep 1
t2=$(awk '{print $1}' /proc/uptime)
snap > "$b"
awk -v dt="$t2" -v start="$t1" -v hz="$clock" 'NR==FNR {ticks[$1]=$2; born[$1]=$3;next} $1 in ticks && born[$1]==$3 && dt>start && hz>0 {printf "CPU\t%s\t%.1f\n",$1,100*($2-ticks[$1])/hz/(dt-start)}' "$a" "$b"
printf 'PROCESSES\n'
ps -eo pid=,ppid=,user:20=,pmem=,rss=,etime=,stat=,comm=,args=
''';

class ProcessEntry {
  const ProcessEntry(this.pid,this.parent,this.user,this.memory,this.rss,this.elapsed,this.status,this.name,this.command,this.cpu);
  final int pid,parent,rss;
  final String user,elapsed,status,name,command;
  final double memory;
  final double? cpu;
}
List<ProcessEntry> parseProcesses(String text) {
  final cpu=<int,double>{};final rows=<ProcessEntry>[];
  bool process=false;
  for(final line in const LineSplitter().convert(text)) {
    if(line=='PROCESSES'){process=true;continue;}
    if(!process) {
      final cols=line.split('\t');
      if(cols.length==3&&cols[0]=='CPU'){final id=int.tryParse(cols[1]);final v=double.tryParse(cols[2]);if(id!=null&&v!=null&&v.isFinite&&v>=0)cpu[id]=v;}
      continue;
    }
    final m=RegExp(r'^\s*(\d+)\s+(\d+)\s+(\S+)\s+([\d.]+)\s+(\d+)\s+(\S+)\s+(\S+)\s+(\S+)(?:\s+(.*))?$').firstMatch(line);
    if(m==null)continue;
    final id=int.parse(m[1]!);
    rows.add(ProcessEntry(id,int.parse(m[2]!),m[3]!,double.parse(m[4]!),int.parse(m[5]!),m[6]!,m[7]!,m[8]!,m[9]??m[8]!,cpu[id]));
  }
  return rows;
}
String rssLabel(int kib)=>kib>=1048576?'${(kib/1048576).toStringAsFixed(2)} GiB':'${(kib/1024).toStringAsFixed(1)} MiB';

class ProcessWorkspace extends StatefulWidget {
  const ProcessWorkspace({super.key,required this.server,required this.active});
  final Server server;
  final bool active;
  @override
  State<ProcessWorkspace> createState()=>_ProcessWorkspaceState();
}
class _ProcessWorkspaceState extends State<ProcessWorkspace> {
  Timer? timer;
  List<ProcessEntry> rows=[];
  bool busy=false,descending=true,attempted=false;
  String sort='CPU',query='',message='';
  @override
  void initState(){super.initState();activatePage();}
  @override
  void didUpdateWidget(covariant ProcessWorkspace oldWidget){super.didUpdateWidget(oldWidget);if(widget.active&&!oldWidget.active){attempted=false;activatePage();}else if(!widget.active){timer?.cancel();timer=null;}else if(!attempted)activatePage();}
  void activatePage(){
    if(!widget.active||widget.server.sample==null||attempted)return;
    attempted=true;
    WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted&&widget.active)unawaited(load());else attempted=false;});
    timer?.cancel();timer=Timer.periodic(const Duration(seconds:6),(_){if(widget.active)unawaited(load());});
  }
  @override
  void dispose(){timer?.cancel();super.dispose();}
  Future<void> load()async{
    if(busy||!mounted||!widget.active||widget.server.sample==null)return;
    setState(()=>busy=true);
    try{
      final r=await widget.server.execute(processCommand);
      if(!mounted)return;
      if(r.exitCode!=0)throw StateError(r.stderr.isEmpty?'Process listing unavailable':r.stderr);
      setState((){rows=parseProcesses(r.stdout);message='${rows.length} processes · sampled CPU over 1 second';});
    }catch(e){if(mounted)setState(()=>message='Could not load processes: $e');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> details(ProcessEntry p) async {
    if(!mounted)return;
    final result=widget.server.execute('printf "Executable: "; readlink /proc/${p.pid}/exe || true; grep -E "^(Threads|VmRSS|State|PPid):" /proc/${p.pid}/status 2>/dev/null || true');
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:Text('${p.name} · PID ${p.pid}'),content:SizedBox(width:660,child:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('User: ${p.user}   Parent: ${p.parent}   Elapsed: ${p.elapsed}'),
      const SizedBox(height:8),Text('CPU: ${p.cpu?.toStringAsFixed(1)??'—'}%   RAM: ${rssLabel(p.rss)} (${p.memory}%)'),
      const SizedBox(height:12),const Text('Command',style:TextStyle(fontWeight:FontWeight.bold)),SelectableText(p.command,style:const TextStyle(fontFamily:'Consolas')),
      const SizedBox(height:12),FutureBuilder<CommandResult>(future:result,builder:(context,snapshot)=>SelectableText(snapshot.hasError?'Details unavailable':snapshot.data?.stdout??'Loading details…')),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
  }
  Future<void> terminate(ProcessEntry p) async {
    if(p.pid<=1)return;
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text('Terminate ${p.name}?'),content:Text('Send SIGTERM to PID ${p.pid} on ${widget.server.name}. This may stop a service.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Terminate'))]));
    if(yes!=true||!mounted)return;
    try{
      final r=await widget.server.execute('kill -TERM -- ${p.pid}');
      if(mounted){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(r.exitCode==0?'Signal sent':r.stderr)));unawaited(load());}
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}
  }
  void setSort(String value)=>setState((){if(sort==value){descending=!descending;}else{sort=value;descending=true;}});
  @override
  Widget build(BuildContext context){
    final list=rows.where((p)=>'${p.name} ${p.pid} ${p.user} ${p.command}'.toLowerCase().contains(query.toLowerCase())).toList();
    list.sort((a,b){final n=switch(sort){'CPU'=>(a.cpu??-1).compareTo(b.cpu??-1),'RAM'=>a.rss.compareTo(b.rss),'PID'=>a.pid.compareTo(b.pid),_=>a.name.compareTo(b.name)};return descending?-n:n;});
    final compact=MediaQuery.sizeOf(context).width<600;
    Widget heading(String name,int flex)=>Expanded(flex:flex,child:TextButton(onPressed:()=>setSort(name),style:TextButton.styleFrom(alignment:name=='Process'?Alignment.centerLeft:Alignment.center,padding:const EdgeInsets.symmetric(horizontal:8,vertical:10),minimumSize:Size.zero),child:Text('$name${sort==name?(descending?' ↓':' ↑'):''}',maxLines:1,overflow:TextOverflow.ellipsis)));
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[const Expanded(child:Text('Processes',style:TextStyle(fontSize:24,fontWeight:FontWeight.w700))),Text(busy?'Sampling…':'Live · 6s',style:const TextStyle(color:Colors.grey)),const SizedBox(width:12),IconButton(onPressed:busy?null:load,icon:const Icon(Icons.refresh),tooltip:'Refresh')]),
      const SizedBox(height:8),TextField(onChanged:(v)=>setState(()=>query=v),decoration:InputDecoration(prefixIcon:const Icon(Icons.search),hintText:'Filter processes',border:OutlineInputBorder(borderRadius:BorderRadius.circular(18)))),
      const SizedBox(height:8),Text(message,style:const TextStyle(color:Colors.grey)),if(busy)const LinearProgressIndicator(),
      const SizedBox(height:8),Expanded(child:Card(clipBehavior:Clip.antiAlias,child:Column(children:[
        if(compact)Wrap(children:[for(final label in ['Process','PID','CPU','RAM'])TextButton(onPressed:()=>setSort(label),child:Text('$label${sort==label?(descending?' ↓':' ↑'):''}'))])else Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Row(children:[heading('Process',4),heading('PID',1),heading('CPU',2),heading('RAM',2),const SizedBox(width:48)])),const Divider(height:1),
        Expanded(child:ListView.separated(itemCount:list.length,separatorBuilder:(_,_)=>const Divider(height:1),itemBuilder:(context,i){
          final p=list[i];
          if(compact)return ListTile(title:Text(p.name,maxLines:1,overflow:TextOverflow.ellipsis),subtitle:Text('PID ${p.pid} · ${p.user}\nCPU ${p.cpu?.toStringAsFixed(1)??'—'}% · RAM ${rssLabel(p.rss)}'),isThreeLine:true,onTap:()=>details(p),trailing:PopupMenuButton<String>(onSelected:(v){if(v=='details'){unawaited(details(p));}else{unawaited(terminate(p));}},itemBuilder:(_)=>[const PopupMenuItem(value:'details',child:Text('Details')),if(p.pid>1)const PopupMenuItem(value:'terminate',child:Text('Terminate'))]));
          return InkWell(onTap:()=>details(p),child:Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:9),child:Row(children:[
            Expanded(flex:4,child:Padding(padding:const EdgeInsets.symmetric(horizontal:8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(p.name,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w600)),Text('${p.user} · ${p.status}',overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:11,color:Colors.grey))]))),
            Expanded(child:Text('${p.pid}',textAlign:TextAlign.center)),
            Expanded(flex:2,child:Padding(padding:const EdgeInsets.symmetric(horizontal:8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Center(child:Text(p.cpu==null?'—':'${p.cpu!.toStringAsFixed(1)}%')),const SizedBox(height:4),LinearProgressIndicator(value:((p.cpu??0)/100).clamp(0,1).toDouble(),minHeight:4,borderRadius:BorderRadius.circular(4))]))),
            Expanded(flex:2,child:Padding(padding:const EdgeInsets.symmetric(horizontal:8),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[Text(rssLabel(p.rss),textAlign:TextAlign.center,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:12)),const SizedBox(height:2),Text('${p.memory.toStringAsFixed(1)}%',textAlign:TextAlign.center,style:const TextStyle(fontSize:12))]))),
            SizedBox(width:48,child:PopupMenuButton<String>(onSelected:(v){if(v=='details'){unawaited(details(p));}else{unawaited(terminate(p));}},itemBuilder:(_)=>[const PopupMenuItem(value:'details',child:Text('Details')),if(p.pid>1)const PopupMenuItem(value:'terminate',child:Text('Terminate'))])),
          ])));})),
      ]))),
    ]);
  }
}
