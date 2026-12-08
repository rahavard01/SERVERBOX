import 'package:flutter/material.dart';
import 'server.dart';
import 'scripts.dart';
import 'mobile_page_header.dart';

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
  Widget mobileBody()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    MobilePageHeader(title:'Batch scripts',onBack:busy?null:widget.onBack),
    const SizedBox(height:12),
    Expanded(child:ListView(children:[
      Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const Text('Script / command',style:TextStyle(fontSize:18,fontWeight:FontWeight.w700)),
        const SizedBox(height:10),
        if(!busy)ScriptPicker(library:widget.library,input:command),
        const SizedBox(height:8),
        TextField(controller:command,readOnly:busy,minLines:2,maxLines:4,
          decoration:InputDecoration(hintText:'Enter a script or command...',border:OutlineInputBorder(borderRadius:BorderRadius.circular(18)))),
      ]))),
      const SizedBox(height:8),
      Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const Text('Choose target servers',style:TextStyle(fontSize:18,fontWeight:FontWeight.w700)),
        const SizedBox(height:6),
        Align(alignment:Alignment.centerLeft,child:TextButton(onPressed:busy?null:()=>setState((){selected.clear();selected.addAll(widget.servers.where((s)=>s.sample!=null).map((s)=>s.id));}),child:const Text('Select online'))),
        if(widget.servers.isEmpty)const Padding(padding:EdgeInsets.all(8),child:Text('Add servers in Overview to run scripts.')),
        for(final s in widget.servers)CheckboxListTile(
          contentPadding:EdgeInsets.zero,value:selected.contains(s.id),onChanged:busy?null:(v)=>setState((){if(v==true){selected.add(s.id);}else{selected.remove(s.id);}}),
          title:Text(s.name),subtitle:Text(s.sample==null?'Disconnected':s.group.isEmpty?s.host:s.group)),
      ]))),
      const SizedBox(height:12),
      FilledButton.icon(onPressed:busy?null:run,icon:const Icon(Icons.play_arrow),label:const Text('Run on selected')),
      if(busy)OutlinedButton(onPressed:()=>setState(()=>stop=true),child:const Text('Stop queue')),
      const SizedBox(height:8),
      Text('${results.length} completed'),
      if(busy)const LinearProgressIndicator(),
      const SizedBox(height:12),
      for(final s in widget.servers.where((s)=>results.containsKey(s.id)))
        Card(child:ExpansionTile(title:Text(s.name),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18)),collapsedShape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18)),children:[
          Padding(padding:const EdgeInsets.all(14),child:Align(alignment:Alignment.centerLeft,child:SelectableText(results[s.id]!,style:const TextStyle(fontFamily:'Consolas')))),
        ])),
    ])),
  ]);
  @override
  Widget build(BuildContext context) => PopScope(canPop: !busy, child: Scaffold(
    appBar: widget.embedded ? null : AppBar(title: const Text('Batch scripts')),
    body: widget.mobile?mobileBody():LayoutBuilder(builder:(context,c)=>Padding(padding: const EdgeInsets.all(16), child: Flex(direction:c.maxWidth<600?Axis.vertical:Axis.horizontal,children: [
      SizedBox(width:c.maxWidth<600?double.infinity:c.maxWidth<700?172:245,height:c.maxWidth<600?200:null, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Choose target servers', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (widget.servers.isEmpty) const Text('Add servers in Overview to run scripts.'),
        TextButton(onPressed: busy ? null : () => setState(() { selected.clear(); selected.addAll(widget.servers.where((s) => s.sample != null).map((s) => s.id)); }), child: const Text('Select online')),
        Expanded(child: ListView(children: [for (final s in widget.servers)
          CheckboxListTile(value: selected.contains(s.id), onChanged: busy ? null : (v) => setState(() { if (v == true) { selected.add(s.id); } else { selected.remove(s.id); } }),
            title: Text(s.name), subtitle: Text(s.sample == null ? 'Disconnected' : s.group.isEmpty ? s.host : s.group))])),
      ])),
      const SizedBox(width: 12,height:12),
      Expanded(child: ListView(children: [
        const Text('Batch scripts',style:TextStyle(fontSize:26,fontWeight:FontWeight.w700)),
        const SizedBox(height: 8),
        if (!busy) ScriptPicker(library:widget.library,input:command),
        const SizedBox(height: 8),
        TextField(controller: command, readOnly: busy, minLines: 2, maxLines: 4,
          decoration: InputDecoration(labelText:'Script / command',border:OutlineInputBorder(borderRadius:BorderRadius.circular(18)))),
        const SizedBox(height: 12),
        Wrap(spacing:8,runSpacing:6,crossAxisAlignment:WrapCrossAlignment.center,children: [FilledButton.icon(onPressed: busy ? null : run, icon: const Icon(Icons.play_arrow), label: const Text('Run on selected')),
          if (busy) OutlinedButton(onPressed: () => setState(() => stop = true), child: const Text('Stop queue')),
          Text('${results.length} completed')]),
        if (busy) const LinearProgressIndicator(),
        const SizedBox(height: 12),
        for(final s in widget.servers.where((s)=>results.containsKey(s.id)))
          Card(child:ExpansionTile(title:Text(s.name),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18)),collapsedShape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18)),children:[
            Padding(padding:const EdgeInsets.all(14),child:Align(alignment:Alignment.centerLeft,child:SelectableText(results[s.id]!,style:const TextStyle(fontFamily:'Consolas')))),
          ])),
      ])),
    ]))),
  ));
}
