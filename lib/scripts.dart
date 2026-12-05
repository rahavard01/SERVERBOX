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
  Future<void> edit([SavedScript? existing]) async {
    final name=TextEditingController(text:existing?.name??'');
    final cmd=TextEditingController(text:existing?.command??widget.input.text);
    final result=await showDialog<SavedScript>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(existing==null?'Save script':'Edit script'),
      content:SizedBox(width:560,child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:name,autofocus:true,decoration:const InputDecoration(labelText:'Name',border:OutlineInputBorder())),
        const SizedBox(height:12),TextField(controller:cmd,minLines:4,maxLines:10,decoration:const InputDecoration(labelText:'Script / command',border:OutlineInputBorder())),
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
  Widget build(BuildContext context)=>ListenableBuilder(listenable:widget.library,builder:(context,_)=>Card(child:ExpansionTile(
    initiallyExpanded:false,title:const Text('Saved scripts'),leading:const Icon(Icons.code),subtitle:Text('${widget.library.scripts.length} saved • select to load into editor'),
    children:[for(final s in widget.library.scripts)ListTile(title:Text(s.name),subtitle:Text(s.command,maxLines:1,overflow:TextOverflow.ellipsis),
      onTap:()=>widget.input.text=s.command,trailing:Row(mainAxisSize:MainAxisSize.min,children:[
        IconButton(tooltip:'Load script',onPressed:()=>widget.input.text=s.command,icon:const Icon(Icons.arrow_downward)),
        IconButton(tooltip:'Edit script',onPressed:()=>edit(s),icon:const Icon(Icons.edit_outlined)),
        IconButton(tooltip:'Delete script',onPressed:()=>remove(s),icon:const Icon(Icons.delete_outline)),
      ])),Padding(padding:const EdgeInsets.all(12),child:OutlinedButton.icon(onPressed:()=>edit(),icon:const Icon(Icons.add),label:const Text('Save new script')))],
  )));
}
