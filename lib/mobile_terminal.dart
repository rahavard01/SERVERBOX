import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';
import 'scripts.dart';

/// One-shot modifiers apply to hardware input and Android IME input.
class MobileInputTerminal extends Terminal {
  MobileInputTerminal({super.maxLines});
  bool control=false, alternate=false;
  VoidCallback? modifiersChanged;
  void clearModifiers(){
    if(!control&&!alternate)return;
    control=false;alternate=false;modifiersChanged?.call();
  }
  @override
  bool keyInput(TerminalKey key,{bool shift=false,bool alt=false,bool ctrl=false}){
    final c=control||ctrl,a=alternate||alt;
    final handled=super.keyInput(key,shift:shift,alt:a,ctrl:c);
    if(handled)clearModifiers();
    return handled;
  }
  @override
  void textInput(String text){
    final c=control,a=alternate;
    clearModifiers();
    if((a||c)&&text.runes.length==1){
      if(super.charInput(text.toLowerCase().runes.first,alt:a,ctrl:c))return;
    }
    super.textInput(text);
  }
  @override
  void paste(String text){clearModifiers();super.paste(text);}
}

class MobileTerminalView extends StatefulWidget {
  const MobileTerminalView(this.terminal,{super.key,required this.focusNode,required this.fontSize,required this.colored,this.library,this.onReconnect});
  final MobileInputTerminal terminal;
  final FocusNode focusNode;
  final double fontSize;
  final bool colored;
  final ScriptLibrary? library;
  final VoidCallback? onReconnect;
  @override
  State<MobileTerminalView> createState()=>_MobileTerminalViewState();
}
class _MobileTerminalViewState extends State<MobileTerminalView>{
  final controller=TerminalController();
  final scroll=ScrollController();
  final view=GlobalKey<TerminalViewState>();
  late double font=widget.fontSize;
  MobileInputTerminal get t=>widget.terminal;
  void changed(){if(mounted)setState((){});}
  @override
  void initState(){super.initState();t.modifiersChanged=changed;controller.addListener(changed);}
  @override
  void dispose(){t.modifiersChanged=null;t.clearModifiers();controller.removeListener(changed);controller.dispose();scroll.dispose();super.dispose();}
  void bottom(){controller.clearSelection();if(scroll.hasClients)scroll.jumpTo(scroll.position.maxScrollExtent);}
  void send(TerminalKey key,{bool shift=false}){bottom();t.keyInput(key,shift:shift);}
  Future<void> copy()async{
    final selected=controller.selection;
    if(selected!=null)await Clipboard.setData(ClipboardData(text:t.buffer.getText(selected)));
  }
  Future<void> paste()async{
    final data=await Clipboard.getData(Clipboard.kTextPlain);
    if(!mounted||data?.text==null)return;
    bottom();t.paste(data!.text!);
  }
  Future<void> scripts()async{
    final library=widget.library;
    if(library==null)return;
    final script=await showModalBottomSheet<SavedScript>(context:context,builder:(ctx)=>SafeArea(child:ListView(shrinkWrap:true,children:[
      const ListTile(title:Text('Saved scripts'),subtitle:Text('Insert a command into the terminal.')),
      for(final s in library.scripts)ListTile(title:Text(s.name),subtitle:Text(s.command,maxLines:2,overflow:TextOverflow.ellipsis),onTap:()=>Navigator.pop(ctx,s)),
      if(library.scripts.isEmpty)const ListTile(title:Text('No saved scripts')),
    ])));
    if(!mounted||script==null)return;
    bottom();t.paste(script.command);
  }
  Widget button(String label,VoidCallback tap,{bool selected=false})=>Padding(padding:const EdgeInsets.only(right:5),child:Material(
    color:selected?Theme.of(context).colorScheme.primaryContainer:Theme.of(context).colorScheme.surfaceContainerHighest,
    borderRadius:BorderRadius.circular(8),child:InkWell(canRequestFocus:false,borderRadius:BorderRadius.circular(8),onTap:tap,child:Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:10),child:Text(label,style:const TextStyle(fontSize:12,fontWeight:FontWeight.w600))))));
  @override
  Widget build(BuildContext context)=>Column(children:[
    Expanded(child:ClipRRect(borderRadius:BorderRadius.circular(10),child:TerminalView(t,key:view,controller:controller,scrollController:scroll,focusNode:widget.focusNode,
      autofocus:false,hardwareKeyboardOnly:false,deleteDetection:true,alwaysShowCursor:true,textStyle:TerminalStyle(fontSize:font),
      theme:widget.colored?TerminalThemes.defaultTheme:TerminalThemes.whiteOnBlack,
      keyboardType:TextInputType.visiblePassword,padding:const EdgeInsets.all(5)))),
    SizedBox(height:42,child:ListView(scrollDirection:Axis.horizontal,children:[
      if(widget.onReconnect!=null)IconButton(tooltip:'Reconnect',onPressed:widget.onReconnect,icon:const Icon(Icons.refresh)),
      IconButton(tooltip:'Copy selection',onPressed:controller.selection==null?null:copy,icon:const Icon(Icons.copy)),
      IconButton(tooltip:'Paste',onPressed:paste,icon:const Icon(Icons.content_paste)),
      IconButton(tooltip:'Saved scripts',onPressed:widget.library==null?null:scripts,icon:const Icon(Icons.code)),
      IconButton(tooltip:'Scroll to bottom',onPressed:bottom,icon:const Icon(Icons.vertical_align_bottom)),
      IconButton(tooltip:'Smaller font',onPressed:()=>setState(()=>font=(font-1).clamp(9.0,24.0).toDouble()),icon:const Icon(Icons.text_decrease)),
      IconButton(tooltip:'Larger font',onPressed:()=>setState(()=>font=(font+1).clamp(9.0,24.0).toDouble()),icon:const Icon(Icons.text_increase)),
      IconButton(tooltip:'Show keyboard',onPressed:(){widget.focusNode.requestFocus();view.currentState?.requestKeyboard();},icon:const Icon(Icons.keyboard)),
      IconButton(tooltip:'Hide keyboard',onPressed:(){view.currentState?.closeKeyboard();widget.focusNode.unfocus();},icon:const Icon(Icons.keyboard_hide)),
    ])),
    SizedBox(height:44,child:ListView(scrollDirection:Axis.horizontal,children:[
      button('ESC',()=>send(TerminalKey.escape)),
      button('CTRL',()=>setState(()=>t.control=!t.control),selected:t.control),
      button('ALT',()=>setState(()=>t.alternate=!t.alternate),selected:t.alternate),
      button('TAB',()=>send(TerminalKey.tab)),
      button('Shift+Tab',()=>send(TerminalKey.tab,shift:true)),
      for(final item in [('←',TerminalKey.arrowLeft),('↑',TerminalKey.arrowUp),('↓',TerminalKey.arrowDown),('→',TerminalKey.arrowRight),('Home',TerminalKey.home),('End',TerminalKey.end),('PgUp',TerminalKey.pageUp),('PgDn',TerminalKey.pageDown)])button(item.$1,()=>send(item.$2)),
      for(final char in ['/','-','|','~','_',';',':'])button(char,(){bottom();t.textInput(char);}),
    ])),
  ]);
}
