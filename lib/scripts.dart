import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SavedScript {
  const SavedScript(this.id,this.name,this.command);
  final String id,name,command;
  Map<String,String> toJson()=>{'id':id,'name':name,'command':command};
  factory SavedScript.fromJson(Map<String,dynamic> j)=>SavedScript(j['id'] as String,j['name'] as String,j['command'] as String);
}
class ScriptLibrary extends ChangeNotifier {
  final scripts=<SavedScript>[];
  static const store=FlutterSecureStorage();
  Future<void> load() async {
    try {
      final raw=await store.read(key:'serverbox.scripts.v1');
      if(raw!=null) scripts.addAll((jsonDecode(raw) as List).map((v)=>SavedScript.fromJson(Map<String,dynamic>.from(v as Map))));
      notifyListeners();
    } catch (_) {}
  }
  Future<void> commit(List<SavedScript> next) async {
    await store.write(key:'serverbox.scripts.v1',value:jsonEncode(next.map((v)=>v.toJson()).toList()));
    scripts..clear()..addAll(next); notifyListeners();
  }
  Future<void> save(SavedScript value) => commit([...scripts.where((v)=>v.id!=value.id),value]);
  Future<void> remove(SavedScript value)=>commit(scripts.where((v)=>v.id!=value.id).toList());
}
class ScriptPicker extends StatefulWidget {
  const ScriptPicker({super.key,required this.library,required this.input});
  final ScriptLibrary library;
  final TextEditingController input;
  @override
  State<ScriptPicker> createState()=>_ScriptPickerState();
}
class _ScriptPickerState extends State<ScriptPicker> {
  bool expanded=false;
  Future<void> edit([SavedScript? existing]) async {
    final name=TextEditingController(text:existing?.name??'');
    final cmd=TextEditingController(text:existing?.command??widget.input.text);
    final result=await showDialog<SavedScript>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(existing==null?'Save script':'Edit script'),
      scrollable:true,content:SizedBox(width:560,child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:name,autofocus:true,decoration:InputDecoration(labelText:'Name',border:OutlineInputBorder(borderRadius:BorderRadius.circular(16)))),
        const SizedBox(height:12),TextField(controller:cmd,minLines:4,maxLines:10,decoration:InputDecoration(labelText:'Script / command',border:OutlineInputBorder(borderRadius:BorderRadius.circular(16)))),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:(){if(name.text.trim().isNotEmpty&&cmd.text.trim().isNotEmpty)Navigator.pop(ctx,SavedScript(existing?.id??DateTime.now().microsecondsSinceEpoch.toString(),name.text.trim(),cmd.text));},child:const Text('Save'))]));
    name.dispose();cmd.dispose();
    if(result==null||!mounted)return;
    try{await widget.library.save(result);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Could not save script: $e')));}
  }
  Future<void> remove(SavedScript script) async {
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text('Delete ${script.name}?'),actions:[
      TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
      FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Delete'))]));
    if(yes==true&&mounted){try{await widget.library.remove(script);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Could not delete: $e')));}}
  }
  @override
  Widget build(BuildContext context)=>ListenableBuilder(listenable:widget.library,builder:(context,_){
    final scheme=Theme.of(context).colorScheme;
    return Card(margin:EdgeInsets.zero,clipBehavior:Clip.antiAlias,child:Column(mainAxisSize:MainAxisSize.min,children:[
      InkWell(borderRadius:BorderRadius.circular(18),onTap:()=>setState(()=>expanded=!expanded),child:Padding(padding:const EdgeInsets.fromLTRB(14,12,12,12),child:Row(children:[
        Icon(Icons.code,color:scheme.primary,size:21),const SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('Saved scripts',style:TextStyle(fontWeight:FontWeight.w700)),Text('${widget.library.scripts.length} saved',style:TextStyle(color:scheme.onSurfaceVariant,fontSize:12)),
        ])),Icon(expanded?Icons.expand_less:Icons.expand_more,color:scheme.onSurfaceVariant),
      ]))),
      if(expanded)...[
        Divider(height:1,color:scheme.outlineVariant),
        if(widget.library.scripts.isEmpty)Padding(padding:const EdgeInsets.all(14),child:Text('Save a command to use it again.',style:TextStyle(color:scheme.onSurfaceVariant))),
        for(final s in widget.library.scripts)...[
          Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),child:ListTile(
            contentPadding:const EdgeInsets.symmetric(horizontal:8),
            title:Text(s.name,maxLines:1,overflow:TextOverflow.ellipsis),
            subtitle:Text(s.command,maxLines:1,overflow:TextOverflow.ellipsis),
            shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(12)),
            onTap:(){widget.input.text=s.command;setState(()=>expanded=false);},
            trailing:Row(mainAxisSize:MainAxisSize.min,children:[
              IconButton(tooltip:'Load script',onPressed:(){widget.input.text=s.command;setState(()=>expanded=false);},icon:const Icon(Icons.arrow_downward,size:18)),
              IconButton(tooltip:'Edit script',onPressed:()=>edit(s),icon:const Icon(Icons.edit_outlined,size:18)),
              IconButton(tooltip:'Delete script',onPressed:()=>remove(s),icon:const Icon(Icons.delete_outline,size:18)),
            ]),
          )),
          Divider(height:1,indent:14,endIndent:14,color:scheme.outlineVariant),
        ],
        Padding(padding:const EdgeInsets.all(12),child:SizedBox(width:double.infinity,child:OutlinedButton.icon(onPressed:()=>edit(),icon:const Icon(Icons.add),label:const Text('Save new script')))),
      ],
    ]));
  });
}
