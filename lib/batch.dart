import 'package:flutter/material.dart';
import 'server.dart';
import 'scripts.dart';
import 'mobile_page_header.dart';
import 'server_selection_tile.dart';

class BatchWorkspace extends StatefulWidget {
  const BatchWorkspace({super.key, required this.servers, required this.library, this.embedded = false,this.mobile=false,this.onBack});
  final ScriptLibrary library;
  final bool embedded,mobile;
  final VoidCallback? onBack;
  final List<Server> servers;
  @override
  State<BatchWorkspace> createState() => _BatchWorkspaceState();
}
class _BatchWorkspaceState extends State<BatchWorkspace> {
  final command = TextEditingController();
  final selected = <String>{};
  final results = <String, String>{};
  bool busy = false;
  bool stop = false;
  @override
  void dispose() { stop = true; command.dispose(); super.dispose(); }
  Future<void> run() async {
    final targets = widget.servers.where((s) => selected.contains(s.id)).toList();
    final script = command.text.trim();
    if (busy || targets.isEmpty || script.isEmpty) return;
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('Execute on ${targets.length} selected servers?'),
      content: SingleChildScrollView(child: SelectableText('${targets.map((s) => s.name).join(', ')}\n\n$script')),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Run'))]));
    if (!mounted || confirmed != true) return;
    setState(() { busy = true; stop = false; results.clear(); });
    try {
      // Bound concurrency to avoid excessive simultaneous channels.
      for (var i = 0; i < targets.length && !stop; i += 3) {
        await Future.wait(targets.skip(i).take(3).map((s) async {
          String result;
          try {
            final r = await s.execute(script);
            final output = r.stdout + (r.stderr.isEmpty ? '' : '\n[stderr]\n${r.stderr}');
            result = 'Exit: ${r.exitCode ?? 'unknown'}\n${output.length > 50000 ? output.substring(0,50000) : output}';
          } catch (e) { result = 'Failed: $e'; }
          if (mounted) setState(() => results[s.id] = result);
        }));
      }
    } finally { if (mounted) setState(() => busy = false); }
  }
  void selectOnline()=>setState((){
    selected.clear();
    selected.addAll(widget.servers.where((s)=>s.sample!=null).map((s)=>s.id));
  });
  void selectTarget(Server server,bool checked)=>setState((){
    if(checked){selected.add(server.id);}else{selected.remove(server.id);}
  });
  Widget section(List<Widget> children)=>Card(
    margin:EdgeInsets.zero,child:Padding(padding:const EdgeInsets.all(16),child:Column(
      crossAxisAlignment:CrossAxisAlignment.stretch,children:children,
    )),
  );
  Widget targetHeader(){
    const heading=Text('Choose target servers',style:TextStyle(fontSize:18,fontWeight:FontWeight.w700));
    final button=OutlinedButton.icon(
      style:OutlinedButton.styleFrom(padding:const EdgeInsets.symmetric(horizontal:10,vertical:8),minimumSize:const Size(0,40),visualDensity:VisualDensity.compact),
      onPressed:busy||!widget.servers.any((s)=>s.sample!=null)?null:selectOnline,
      icon:const Icon(Icons.checklist,size:16),label:const Text('Select online',style:TextStyle(fontSize:12)),
    );
    return LayoutBuilder(builder:(context,limits){
      final scale=MediaQuery.textScalerOf(context).scale(18)/18;
      if(limits.maxWidth<260*scale)return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[heading,const SizedBox(height:8),Align(alignment:Alignment.centerRight,child:button)]);
      return Row(children:[const Expanded(child:heading),const SizedBox(width:8),button]);
    });
  }
  Widget workspaceBody()=>Padding(
    padding:widget.mobile?EdgeInsets.zero:const EdgeInsets.all(16),
    child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if(widget.mobile)MobilePageHeader(title:'Batch scripts',onBack:busy?null:widget.onBack)
      else if(widget.embedded)const Text('Batch scripts',style:TextStyle(fontSize:26,fontWeight:FontWeight.w700)),
      const SizedBox(height:12),
      Expanded(child:ListView(children:[
        section([
          const Text('Script / command',style:TextStyle(fontSize:18,fontWeight:FontWeight.w700)),
          const SizedBox(height:10),
          if(!busy)...[ScriptPicker(library:widget.library,input:command),const SizedBox(height:8)],
          TextField(controller:command,readOnly:busy,minLines:2,maxLines:4,
            decoration:InputDecoration(hintText:'Enter a script or command...',border:OutlineInputBorder(borderRadius:BorderRadius.circular(18)))),
        ]),
        const SizedBox(height:12),
        section([
          targetHeader(),
          const SizedBox(height:6),
          Divider(height:16,color:Theme.of(context).colorScheme.outlineVariant),
          if(widget.servers.isEmpty)const Padding(padding:EdgeInsets.all(8),child:Text('Add servers in Overview to run scripts.')),
          for(var i=0;i<widget.servers.length;i++)...[
            if(i>0)const SizedBox(height:8),
            ServerSelectionTile(
              key:ValueKey('batch-target-${widget.servers[i].id}'),
              server:widget.servers[i],
              selected:selected.contains(widget.servers[i].id),
              onTap:busy?null:()=>selectTarget(widget.servers[i],!selected.contains(widget.servers[i].id)),
              onChanged:busy?null:(checked)=>selectTarget(widget.servers[i],checked),
            ),
          ],
        ]),
        const SizedBox(height:12),
        FilledButton.icon(onPressed:busy?null:run,icon:const Icon(Icons.play_arrow),label:const Text('Run on selected')),
        if(busy)OutlinedButton(onPressed:()=>setState(()=>stop=true),child:const Text('Stop queue')),
        const SizedBox(height:8),
        Text('${results.length} completed'),
        if(busy)const LinearProgressIndicator(),
        const SizedBox(height:12),
        for(final s in widget.servers.where((s)=>results.containsKey(s.id)))
          Card(margin:EdgeInsets.zero,child:ExpansionTile(title:Text(s.name),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18)),collapsedShape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18)),children:[
            Padding(padding:const EdgeInsets.all(14),child:Align(alignment:Alignment.centerLeft,child:SelectableText(results[s.id]!,style:const TextStyle(fontFamily:'Consolas')))),
          ])),
      ])),
    ]),
  );
  @override
  Widget build(BuildContext context)=>PopScope(canPop:!busy,child:Scaffold(
    appBar:widget.embedded?null:AppBar(title:const Text('Batch scripts')),
    body:workspaceBody(),
  ));
}
