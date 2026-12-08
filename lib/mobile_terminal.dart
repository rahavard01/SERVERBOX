import 'dart:async';
import 'dart:ui' show FlutterView;
import 'package:flutter/gestures.dart';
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
class _MobileTerminalViewState extends State<MobileTerminalView> with WidgetsBindingObserver{
  final controller=TerminalController();
  final scroll=ScrollController();
  final view=GlobalKey<TerminalViewState>();
  late double font=widget.fontSize;
  final surface=GlobalKey();
  final fingers=<int,Offset>{};
  double? pinchDistance,pinchFont;
  CellAnchor? fixedAnchor;
  Buffer? fixedBuffer;
  Offset? handlePoint;
  Offset handleDelta=Offset.zero;
  bool movingStart=false;
  Timer? handleTimer, resizeTimer;
  Size? pendingViewport;
  double? pendingFont;
  TextScaler? pendingScaler;
  bool sized=false,keyboardEnabled=false,wasKeyboardVisible=false;
  FlutterView? platformView;
  Offset? tapOrigin,lastTerminalPoint;
  Duration? tapTime;
  int? tapPointer;
  bool tapCanOpen=false;
  MobileInputTerminal get t=>widget.terminal;
  void changed(){if(mounted)setState((){});}
  @override
  void initState(){super.initState();WidgetsBinding.instance.addObserver(this);t.modifiersChanged=changed;controller.addListener(changed);scroll.addListener(scrollChanged);}
  @override
  void didChangeDependencies(){super.didChangeDependencies();platformView=View.of(context);wasKeyboardVisible=platformView!.viewInsets.bottom>0;if(wasKeyboardVisible)keyboardEnabled=true;}
  @override
  void didChangeMetrics(){
    final visible=(platformView?.viewInsets.bottom??0)>0;
    if(wasKeyboardVisible&&!visible&&keyboardEnabled&&mounted){setState(()=>keyboardEnabled=false);}
    wasKeyboardVisible=visible;
  }
  void showKeyboard(){
    if(!keyboardEnabled)setState(()=>keyboardEnabled=true);
    WidgetsBinding.instance.addPostFrameCallback((_){if(mounted&&keyboardEnabled){widget.focusNode.requestFocus();view.currentState?.requestKeyboard();}});
    WidgetsBinding.instance.ensureVisualUpdate();
  }
  void hideKeyboard(){
    if(keyboardEnabled)setState(()=>keyboardEnabled=false);
    view.currentState?.closeKeyboard();widget.focusNode.unfocus();
  }
  void scrollChanged(){if(controller.selection!=null)changed();}
  @override
  void dispose(){WidgetsBinding.instance.removeObserver(this);resizeTimer?.cancel();stopHandle();t.modifiersChanged=null;t.clearModifiers();controller.removeListener(changed);scroll.removeListener(scrollChanged);controller.dispose();scroll.dispose();super.dispose();}
  void bottom(){controller.clearSelection();if(scroll.hasClients)scroll.jumpTo(scroll.position.maxScrollExtent);}
  void send(TerminalKey key,{bool shift=false}){bottom();t.keyInput(key,shift:shift);}
  Future<void> copy()async{
    final selected=controller.selection;
    if(selected!=null&&!selected.isCollapsed)await Clipboard.setData(ClipboardData(text:t.buffer.getText(selected)));
  }
  void selectAll(){
    final buffer=t.buffer;
    if(buffer.height==0)return;
    controller.setSelection(buffer.createAnchor(0,0),buffer.createAnchor(t.viewWidth,buffer.height-1),mode:SelectionMode.line);
  }
  void selectText(){
    final selected=controller.selection;
    if(selected!=null&&!selected.isCollapsed)return;
    final render=view.currentState?.renderTerminal;
    if(render==null||!render.hasSize||t.buffer.height==0)return;
    final position=lastTerminalPoint==null?render.cursorOffset:render.globalToLocal(lastTerminalPoint!);
    final cell=render.getCellOffset(position);
    final word=t.buffer.getWordBoundary(cell);
    controller.setSelection(t.buffer.createAnchorFromOffset(word?.begin??cell),
      t.buffer.createAnchorFromOffset(word?.end??CellOffset((cell.x+1).clamp(0,t.viewWidth),cell.y)),mode:SelectionMode.line);
  }
  void terminalDown(PointerDownEvent e){
    if(e.kind!=PointerDeviceKind.touch)return;
    lastTerminalPoint=e.position;
    if(tapPointer!=null){tapCanOpen=false;return;}
    tapPointer=e.pointer;tapOrigin=e.position;tapTime=e.timeStamp;
    tapCanOpen=!keyboardEnabled&&controller.selection==null;
  }
  void terminalMove(PointerMoveEvent e){
    if(e.pointer==tapPointer&&tapOrigin!=null&&(e.position-tapOrigin!).distance>12)tapCanOpen=false;
  }
  void terminalEnd(PointerEvent e){
    if(e.pointer!=tapPointer)return;
    final open=e is PointerUpEvent&&tapCanOpen&&tapTime!=null&&e.timeStamp-tapTime!<const Duration(milliseconds:350)&&controller.selection==null;
    tapPointer=null;tapOrigin=null;tapTime=null;tapCanOpen=false;
    if(open)showKeyboard();
  }
  Widget menuAction(String label,VoidCallback? action)=>TextButton(style:TextButton.styleFrom(minimumSize:const Size(0,40),padding:const EdgeInsets.symmetric(horizontal:8),tapTargetSize:MaterialTapTargetSize.shrinkWrap,textStyle:const TextStyle(fontSize:13)),onPressed:action,child:Text(label));
  Widget selectionMenu(){
    final selection=controller.selection;
    final hasSelection=selection!=null&&!selection.isCollapsed;
    final render=view.currentState?.renderTerminal;
    final box=surface.currentContext?.findRenderObject();
    var atBottom=false;
    if(hasSelection&&render!=null&&render.hasSize&&box is RenderBox&&box.hasSize){
      final start=box.globalToLocal(render.localToGlobal(render.getOffset(selection.normalized.begin))).dy;
      atBottom=start<64;
    }
    return Positioned(left:6,right:6,top:atBottom?null:6,bottom:atBottom?6:null,child:Center(child:
      Focus(canRequestFocus:false,descendantsAreFocusable:false,child:Material(
        elevation:5,color:Theme.of(context).colorScheme.surfaceContainerHighest,borderRadius:BorderRadius.circular(10),
        child:Wrap(alignment:WrapAlignment.center,crossAxisAlignment:WrapCrossAlignment.center,children:[
          menuAction('Select',selectText),
          menuAction('Select all',selectAll),
          menuAction('Copy',hasSelection?copy:null),
          menuAction('Paste',paste),
          IconButton(tooltip:'Close selection',onPressed:controller.clearSelection,icon:const Icon(Icons.close,size:18),constraints:const BoxConstraints(minWidth:36,minHeight:40),padding:const EdgeInsets.all(8)),
        ]),
      )),
    ));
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
  void touchDown(PointerDownEvent e){
    if(e.kind!=PointerDeviceKind.touch)return;
    fingers[e.pointer]=e.position;
    if(fingers.length==2){
      final points=fingers.values.toList();
      pinchDistance=(points.first-points.last).distance;
      pinchFont=font;
      controller.clearSelection();stopHandle();
    }
  }
  void touchMove(PointerMoveEvent e){
    if(!fingers.containsKey(e.pointer))return;
    fingers[e.pointer]=e.position;
    if(fingers.length!=2||pinchDistance==null||pinchDistance!<16||pinchFont==null)return;
    final points=fingers.values.toList();
    final next=(pinchFont!*(points.first-points.last).distance/pinchDistance!).clamp(9.0,24.0).toDouble();
    if((next-font).abs()>=.5)setState(()=>font=next);
  }
  void touchEnd(PointerEvent e){
    fingers.remove(e.pointer);
    if(fingers.length<2){pinchDistance=null;pinchFont=null;}
  }
  void stopHandle(){
    handleTimer?.cancel();handleTimer=null;
    fixedAnchor?.dispose();fixedAnchor=null;fixedBuffer=null;handlePoint=null;handleDelta=Offset.zero;
  }
  void startHandle(bool start,Offset point){
    stopHandle();
    final range=controller.selection?.normalized;
    if(range==null)return;
    movingStart=start;fixedBuffer=t.buffer;
    fixedAnchor=t.buffer.createAnchorFromOffset(start?range.end:range.begin);
    handlePoint=point;
    final render=view.currentState?.renderTerminal;
    if(render!=null)handleDelta=point-render.localToGlobal(render.getOffset(start?range.begin:range.end));
  }
  void updateHandle(Offset point){
    handlePoint=point;extendHandle();
    final render=view.currentState?.renderTerminal;
    if(render==null)return;
    final y=render.globalToLocal(point).dy;
    if(y>=12&&y<=render.size.height-12){handleTimer?.cancel();handleTimer=null;return;}
    handleTimer??=Timer.periodic(const Duration(milliseconds:50),(_){
      final current=handlePoint,r=view.currentState?.renderTerminal;
      if(!mounted||current==null||r==null||!scroll.hasClients||fixedAnchor?.attached!=true||fixedBuffer!=t.buffer){stopHandle();return;}
      final local=r.globalToLocal(current).dy;
      final direction=local<12?-1:local>r.size.height-12?1:0;
      if(direction==0){handleTimer?.cancel();handleTimer=null;return;}
      final p=scroll.position;
      final target=(p.pixels+direction*r.lineHeight).clamp(p.minScrollExtent,p.maxScrollExtent).toDouble();
      if(target!=p.pixels)p.jumpTo(target);
      extendHandle();
    });
  }
  void extendHandle(){
    final anchor=fixedAnchor,point=handlePoint,r=view.currentState?.renderTerminal;
    if(anchor==null||!anchor.attached||point==null||r==null||fixedBuffer!=t.buffer)return;
    final local=r.globalToLocal(point-handleDelta);
    final bounded=Offset(local.dx.clamp(0.0,r.size.width).toDouble(),local.dy.clamp(0.0,(r.size.height-.01).clamp(0.0,r.size.height)).toDouble());
    final cell=r.getCellOffset(bounded);
    final origin=r.getOffset(cell);
    final x=(cell.x+(bounded.dx>=origin.dx+r.cellSize.width/2?1:0)).clamp(0,t.viewWidth);
    var endpoint=CellOffset(x,cell.y);
    final fixed=anchor.offset;
    if(movingStart&&endpoint.isAfter(fixed)||!movingStart&&endpoint.isBefore(fixed))endpoint=fixed;
    final start=movingStart?endpoint:fixed,end=movingStart?fixed:endpoint;
    controller.setSelection(t.buffer.createAnchorFromOffset(start),t.buffer.createAnchorFromOffset(end),mode:SelectionMode.line);
  }
  List<Widget> selectionHandles(){
    final range=controller.selection?.normalized;
    final r=view.currentState?.renderTerminal;
    final box=surface.currentContext?.findRenderObject();
    if(range==null||r==null||!r.attached||!r.hasSize||box is! RenderBox||!box.hasSize)return [];
    if(range.isCollapsed&&fixedAnchor==null)return [];
    final items=<Widget>[];
    for(final start in [true,false]){
      final cell=start?range.begin:range.end;
      final pos=box.globalToLocal(r.localToGlobal(r.getOffset(cell)+Offset(0,r.lineHeight)));
      if(pos.dy<0||pos.dy>box.size.height+1)continue;
      items.add(Positioned(key:ValueKey(start),left:(pos.dx-14).clamp(0.0,(box.size.width-28).clamp(0.0,box.size.width)).toDouble(),top:(pos.dy-4).clamp(0.0,(box.size.height-30).clamp(0.0,box.size.height)).toDouble(),width:28,height:30,
        child:GestureDetector(behavior:HitTestBehavior.opaque,onPanStart:(d)=>startHandle(start,d.globalPosition),onPanUpdate:(d)=>updateHandle(d.globalPosition),onPanEnd:(_)=>stopHandle(),onPanCancel:stopHandle,
          child:Align(alignment:Alignment.topCenter,child:Column(mainAxisSize:MainAxisSize.min,children:[
            Container(width:2,height:9,color:Theme.of(context).colorScheme.primary),
            Container(width:14,height:14,decoration:BoxDecoration(color:Theme.of(context).colorScheme.primary,shape:BoxShape.circle)),
          ])))));
    }
    return items;
  }
  Widget button(String label,VoidCallback tap,{bool selected=false})=>Padding(padding:const EdgeInsets.only(right:5),child:Material(
    color:selected?Theme.of(context).colorScheme.primaryContainer:Theme.of(context).colorScheme.surfaceContainerHighest,
    borderRadius:BorderRadius.circular(8),child:InkWell(canRequestFocus:false,borderRadius:BorderRadius.circular(8),onTap:tap,child:Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:10),child:Text(label,style:const TextStyle(fontSize:12,fontWeight:FontWeight.w600))))));
  // Android reports several intermediate viewport heights during an IME
  // transition. Let the visible frame follow the keyboard, but only resize
  // the terminal buffer/remote PTY once the new geometry has settled.
  void scheduleViewport(Size viewport,TextScaler scaler){
    if(viewport==pendingViewport&&font==pendingFont&&scaler==pendingScaler)return;
    pendingViewport=viewport;pendingFont=font;pendingScaler=scaler;
    resizeTimer?.cancel();
    void apply(){
      if(!mounted)return;
      final render=view.currentState?.renderTerminal;
      if(render==null||!render.attached||!render.hasSize)return;
      final cell=render.cellSize;
      if(cell.width<=0||cell.height<=0)return;
      final columns=render.size.width~/cell.width,rows=render.size.height~/cell.height;
      if(columns<1||rows<1)return;
      if(t.viewWidth!=columns||t.viewHeight!=rows)t.resize(columns,rows,cell.width.round(),cell.height.round());
      sized=true;
    }
    if(!sized){WidgetsBinding.instance.addPostFrameCallback((_)=>apply());}
    else{resizeTimer=Timer(const Duration(milliseconds:140),apply);}
  }
  @override
  Widget build(BuildContext context)=>Column(children:[
    Expanded(child:ClipRRect(borderRadius:BorderRadius.circular(10),child:Listener(
      onPointerDown:touchDown,onPointerMove:touchMove,onPointerUp:touchEnd,onPointerCancel:touchEnd,
      child:Stack(key:surface,fit:StackFit.expand,children:[
        Listener(onPointerDown:terminalDown,onPointerMove:terminalMove,onPointerUp:terminalEnd,onPointerCancel:terminalEnd,child:LayoutBuilder(builder:(context,limits){
          scheduleViewport(limits.biggest,MediaQuery.textScalerOf(context));
          return MediaQuery.removePadding(context:context,removeTop:true,removeBottom:true,removeLeft:true,removeRight:true,child:
            TerminalView(t,key:view,controller:controller,scrollController:scroll,focusNode:widget.focusNode,
              autofocus:false,autoResize:false,readOnly:!keyboardEnabled,hardwareKeyboardOnly:false,deleteDetection:true,alwaysShowCursor:true,textStyle:TerminalStyle(fontSize:font),
              theme:widget.colored?TerminalThemes.defaultTheme:TerminalThemes.whiteOnBlack,
              keyboardType:TextInputType.visiblePassword,padding:const EdgeInsets.all(5)));
        })),
        ...selectionHandles(),
        if(controller.selection!=null&&!controller.selection!.isCollapsed)selectionMenu(),
      ])))),

    SizedBox(height:42,child:Focus(canRequestFocus:false,descendantsAreFocusable:false,child:ListView(scrollDirection:Axis.horizontal,children:[
      if(widget.onReconnect!=null)IconButton(tooltip:'Reconnect',onPressed:widget.onReconnect,icon:const Icon(Icons.refresh)),
      IconButton(tooltip:'Select text',onPressed:selectText,icon:const Icon(Icons.text_fields)),
      IconButton(tooltip:'Select all',onPressed:selectAll,icon:const Icon(Icons.select_all)),
      IconButton(tooltip:'Copy selection',onPressed:controller.selection==null?null:copy,icon:const Icon(Icons.copy)),
      IconButton(tooltip:'Paste',onPressed:paste,icon:const Icon(Icons.content_paste)),
      IconButton(tooltip:'Saved scripts',onPressed:widget.library==null?null:scripts,icon:const Icon(Icons.code)),
      IconButton(tooltip:'Scroll to bottom',onPressed:bottom,icon:const Icon(Icons.vertical_align_bottom)),
      IconButton(tooltip:'Smaller font',onPressed:()=>setState(()=>font=(font-1).clamp(9.0,24.0).toDouble()),icon:const Icon(Icons.text_decrease)),
      IconButton(tooltip:'Larger font',onPressed:()=>setState(()=>font=(font+1).clamp(9.0,24.0).toDouble()),icon:const Icon(Icons.text_increase)),
      IconButton(tooltip:'Show keyboard',onPressed:showKeyboard,icon:const Icon(Icons.keyboard)),
      IconButton(tooltip:'Hide keyboard',onPressed:hideKeyboard,icon:const Icon(Icons.keyboard_hide)),
    ]))),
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
