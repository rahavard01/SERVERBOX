import 'dart:async';
import 'dart:ui' show FlutterView;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';
import 'scripts.dart';
import 'terminal_selection.dart';
import 'terminal_surface.dart';
import 'readline_paste_guard.dart';
import 'readline_paste_style.dart';

enum TerminalUserInputKind { key, text, paste }

typedef TerminalUserInputListener = void Function(TerminalUserInputKind kind);

/// One-shot modifiers apply to hardware input and Android IME input.
class MobileInputTerminal extends SelectionSafeTerminal {
  MobileInputTerminal({super.maxLines});
  bool control=false, alternate=false;
  VoidCallback? modifiersChanged;
  final _userInputListeners = <TerminalUserInputListener>{};
  bool _pasting = false;
  late final _pasteGuard = ReadlinePasteGuard(this, _writeRaw);
  late final _pasteStyle = ReadlinePasteStyle(this);
  void _writeRaw(String data) => super.write(data);
  @override
  void write(String data) {
    _pasteStyle.observe(data);
    _pasteGuard.write(data);
  }
  @override
  void setBracketedPasteMode(bool enabled) {
    if (!enabled) _pasteStyle.modeOff();
    super.setBracketedPasteMode(enabled);
  }
  void cancelPendingPaste() {
    _pasteGuard.cancel();
    _pasteStyle.cancel();
  }
  @override
  void resize(int width, int height, [int? pixelWidth, int? pixelHeight]) {
    if (width != viewWidth || height != viewHeight) cancelPendingPaste();
    super.resize(width, height, pixelWidth, pixelHeight);
  }
  void addUserInputListener(TerminalUserInputListener listener) => _userInputListeners.add(listener);
  void removeUserInputListener(TerminalUserInputListener listener) => _userInputListeners.remove(listener);
  void _userInput(TerminalUserInputKind kind) {
    for (final listener in List<TerminalUserInputListener>.of(_userInputListeners)) {
      listener(kind);
    }
  }
  void clearModifiers(){
    if(!control&&!alternate)return;
    control=false;alternate=false;modifiersChanged?.call();
  }
  @override
  bool keyInput(TerminalKey key,{bool shift=false,bool alt=false,bool ctrl=false}){
    final c=control||ctrl,a=alternate||alt;
    if ((key == TerminalKey.enter || key == TerminalKey.numpadEnter) && !c && !a && !shift) {
      _pasteStyle.accept();
      _pasteGuard.accept();
    } else {
      cancelPendingPaste();
    }
    final handled=super.keyInput(key,shift:shift,alt:a,ctrl:c);
    if (!handled) cancelPendingPaste();
    if(handled){clearModifiers();_userInput(TerminalUserInputKind.key);}
    return handled;
  }
  @override
  bool charInput(int charCode,{bool alt=false,bool ctrl=false}) {
    if (!_pasting) cancelPendingPaste();
    final handled=super.charInput(charCode,alt:alt,ctrl:ctrl);
    if(handled&&!_pasting)_userInput(TerminalUserInputKind.key);
    return handled;
  }
  @override
  void textInput(String text){
    if(text.isEmpty)return;
    if(!_pasting){cancelPendingPaste();_userInput(TerminalUserInputKind.text);}
    final c=control,a=alternate;
    clearModifiers();
    if((a||c)&&text.runes.length==1){
      if(super.charInput(text.toLowerCase().runes.first,alt:a,ctrl:c))return;
    }
    super.textInput(text);
  }
  @override
  void paste(String text){
    if(text.isEmpty)return;
    clearModifiers();
    _userInput(TerminalUserInputKind.paste);
    final normalized = normalizeTerminalPaste(text);
    _pasteGuard.begin(normalized);
    _pasteStyle.begin(normalized);
    _pasting=true;
    try{super.paste(normalized);}finally{_pasting=false;}
  }
}

class MobileTerminalView extends StatefulWidget {
  const MobileTerminalView(this.terminal,{super.key,required this.focusNode,required this.fontSize,required this.colored,this.library,this.ready=true,this.status});
  final MobileInputTerminal terminal;
  final FocusNode focusNode;
  final double fontSize;
  final bool colored,ready;
  final Widget? status;
  final ScriptLibrary? library;
  @override
  State<MobileTerminalView> createState()=>_MobileTerminalViewState();
}
class _MobileTerminalViewState extends State<MobileTerminalView> with WidgetsBindingObserver{
  final controller=AnchoredSelectionController();
  final scroll=ScrollController();
  final view=GlobalKey<TerminalViewState>();
  late final drag=TerminalSelectionDrag(controller:controller,scroll:scroll,
    view:()=>view.currentState,terminal:()=>t,isMounted:()=>mounted);
  bool touchMoved=false;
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
  Offset? tapOrigin;
  Duration? tapTime;
  int? tapPointer;
  bool tapCanOpen=false;
  MobileInputTerminal get t=>widget.terminal;
  void changed(){if(mounted)setState((){});}
  @override
  void initState(){super.initState();WidgetsBinding.instance.addObserver(this);t.modifiersChanged=changed;t.addUserInputListener(onTerminalInput);t.addResetListener(clearInputSelection);controller.nativeSelection=nativeSelection;controller.addListener(changed);scroll.addListener(scrollChanged);widget.focusNode.addListener(focusChanged);}
  @override
  void didUpdateWidget(covariant MobileTerminalView oldWidget){
    super.didUpdateWidget(oldWidget);
    if(oldWidget.ready && !widget.ready){
      resizeTimer?.cancel();
      pendingViewport=null;
      sized=false;
      keyboardEnabled=false;
      resetGestures();
      controller.clearSelection();
      t.clearModifiers();
    }
    if(oldWidget.terminal!=t){
      resetGestures();controller.clearSelection();
      oldWidget.terminal.removeUserInputListener(onTerminalInput);oldWidget.terminal.removeResetListener(clearInputSelection);oldWidget.terminal.modifiersChanged=null;
      t.modifiersChanged=changed;t.addUserInputListener(onTerminalInput);t.addResetListener(clearInputSelection);
    }
    if(oldWidget.focusNode!=widget.focusNode){
      resetGestures();oldWidget.focusNode.removeListener(focusChanged);widget.focusNode.addListener(focusChanged);
    }
  }
  void resetGestures(){
    drag.cancel();stopHandle();tapPointer=null;tapOrigin=null;tapTime=null;tapCanOpen=false;touchMoved=false;
    fingers.clear();pinchDistance=null;pinchFont=null;
  }
  void focusChanged(){if(!widget.focusNode.hasFocus)resetGestures();}
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){if(state!=AppLifecycleState.resumed)resetGestures();}
  void nativeSelection(){
    final pointer=tapPointer,origin=tapOrigin,range=controller.selection;
    // A native long press/double tap establishes the initial word. Ordinary
    // finger scrolling never activates our selection drag.
    if(pointer==null||origin==null||touchMoved||fingers.length!=1||drag.active||range==null||range.isCollapsed)return;
    stopHandle();drag.wordDown(pointer,origin,range);
  }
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
  void dispose(){WidgetsBinding.instance.removeObserver(this);widget.focusNode.removeListener(focusChanged);resizeTimer?.cancel();resetGestures();drag.dispose();t.removeUserInputListener(onTerminalInput);t.removeResetListener(clearInputSelection);t.modifiersChanged=null;t.clearModifiers();controller.nativeSelection=null;controller.removeListener(changed);scroll.removeListener(scrollChanged);controller.dispose();scroll.dispose();super.dispose();}
  void clearInputSelection(){
    drag.cancel();stopHandle();tapCanOpen=false;touchMoved=true;
    if(controller.selection!=null)controller.clearSelection();
  }
  void onTerminalInput(TerminalUserInputKind kind){
    clearInputSelection();
    if(kind==TerminalUserInputKind.paste)scrollTerminalToLive(scroll);
  }
  void bottom(){clearInputSelection();scrollTerminalToLive(scroll);}
  void send(TerminalKey key,{bool shift=false}){
    if(t.keyInput(key,shift:shift))scrollTerminalToLive(scroll);
  }
  void sendText(String text){
    if(text.isEmpty)return;
    t.textInput(text);scrollTerminalToLive(scroll);
  }
  Future<void> copy()async{
    final selected=controller.selection;
    if(selected!=null&&!selected.isCollapsed)await Clipboard.setData(ClipboardData(text:t.buffer.getText(selected)));
  }
  void terminalDown(PointerDownEvent e){
    if(e.kind==PointerDeviceKind.mouse){
      if((e.buttons&kPrimaryMouseButton)!=0){stopHandle();drag.mouseDown(e);}
      return;
    }
    if(e.kind!=PointerDeviceKind.touch)return;
    if(tapPointer!=null){tapCanOpen=false;touchMoved=true;drag.cancel();return;}
    drag.cancel();stopHandle();
    tapPointer=e.pointer;tapOrigin=e.position;tapTime=e.timeStamp;touchMoved=false;
    tapCanOpen=!keyboardEnabled&&controller.selection==null;
  }
  void terminalMove(PointerMoveEvent e){
    if(e.pointer==tapPointer&&tapOrigin!=null&&(e.position-tapOrigin!).distance>12){tapCanOpen=false;touchMoved=true;}
    drag.move(e);
  }
  void terminalEnd(PointerEvent e){
    drag.end(e,onComplete:changed);
    if(e is PointerCancelEvent)changed();
    if(e.pointer!=tapPointer)return;
    final open=e is PointerUpEvent&&tapCanOpen&&tapTime!=null&&e.timeStamp-tapTime!<const Duration(milliseconds:350)&&controller.selection==null;
    tapPointer=null;tapOrigin=null;tapTime=null;tapCanOpen=false;touchMoved=false;
    if(open)showKeyboard();
  }
  Future<void> paste()async{
    final data=await Clipboard.getData(Clipboard.kTextPlain);
    if(!mounted||!widget.ready||data?.text==null)return;
    t.paste(data!.text!);
  }
  Future<void> scripts()async{
    final library=widget.library;
    if(library==null)return;
    final script=await showModalBottomSheet<SavedScript>(context:context,builder:(ctx)=>SafeArea(child:ListView(shrinkWrap:true,children:[
      const ListTile(title:Text('Saved scripts'),subtitle:Text('Insert a command into the terminal.')),
      for(final s in library.scripts)ListTile(title:Text(s.name),subtitle:Text(s.command,maxLines:2,overflow:TextOverflow.ellipsis),onTap:()=>Navigator.pop(ctx,s)),
      if(library.scripts.isEmpty)const ListTile(title:Text('No saved scripts')),
    ])));
    if(!mounted||!widget.ready||script==null)return;
    t.paste(script.command);
  }
  void touchDown(PointerDownEvent e){
    if(e.kind!=PointerDeviceKind.touch)return;
    fingers[e.pointer]=e.position;
    if(fingers.length==2){
      final points=fingers.values.toList();
      pinchDistance=(points.first-points.last).distance;
      pinchFont=font;
      drag.cancel();controller.clearSelection();stopHandle();tapCanOpen=false;touchMoved=true;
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
    drag.cancel();stopHandle();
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
    if(!terminalViewportReady(view.currentState,t)||render==null||fixedAnchor?.attached!=true){stopHandle();return;}
    final y=render.globalToLocal(point).dy;
    if(y>=12&&y<=render.size.height-12){handleTimer?.cancel();handleTimer=null;return;}
    handleTimer??=Timer.periodic(const Duration(milliseconds:50),(_){
      final current=handlePoint,r=view.currentState?.renderTerminal;
      if(!mounted||current==null||r==null||!terminalViewportReady(view.currentState,t)||!scroll.hasClients||fixedAnchor?.attached!=true||fixedBuffer!=t.buffer){stopHandle();return;}
      if(!scroll.position.hasContentDimensions)return;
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
    if(anchor==null||!anchor.attached||point==null||r==null||fixedBuffer!=t.buffer||!terminalViewportReady(view.currentState,t))return;
    var endpoint=terminalSelectionBoundary(view.currentState!,t,point-handleDelta);
    final fixed=anchor.offset;
    if(movingStart&&endpoint.isAfter(fixed)||!movingStart&&endpoint.isBefore(fixed))endpoint=fixed;
    final start=movingStart?endpoint:fixed,end=movingStart?fixed:endpoint;
    controller.setRange(t.buffer,start,end);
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
      if((pos.dy<0||pos.dy>box.size.height+1)&&!(fixedAnchor!=null&&start==movingStart))continue;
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
  Widget build(BuildContext context)=>LayoutBuilder(builder:(context,limits)=>Column(children:[
    Expanded(child:ClipRRect(borderRadius:BorderRadius.circular(10),child:TerminalSurface(
      ready:widget.ready,colored:widget.colored,status:widget.status,child:Listener(
      onPointerDown:touchDown,onPointerMove:touchMove,onPointerUp:touchEnd,onPointerCancel:touchEnd,
      child:Stack(key:surface,fit:StackFit.expand,children:[
        Listener(onPointerDown:terminalDown,onPointerMove:terminalMove,onPointerUp:terminalEnd,onPointerCancel:terminalEnd,child:LayoutBuilder(builder:(context,limits){
          scheduleViewport(limits.biggest,MediaQuery.textScalerOf(context));
          return ScrollConfiguration(behavior:ScrollConfiguration.of(context).copyWith(dragDevices:{...ScrollConfiguration.of(context).dragDevices}..remove(PointerDeviceKind.mouse)),child:MediaQuery.removePadding(context:context,removeTop:true,removeBottom:true,removeLeft:true,removeRight:true,child:
            TerminalView(t,key:view,controller:controller,scrollController:scroll,focusNode:widget.focusNode,
              autofocus:false,autoResize:false,readOnly:!keyboardEnabled,hardwareKeyboardOnly:false,deleteDetection:true,alwaysShowCursor:true,textStyle:TerminalStyle(fontSize:font),
              theme:widget.colored?TerminalThemes.defaultTheme:TerminalThemes.whiteOnBlack,
              keyboardType:TextInputType.visiblePassword,padding:const EdgeInsets.all(5))));
        })),
        if(!drag.dragging)...selectionHandles(),
      ]))))),
    // Keep room for the terminal and Retry during landscape IME transitions.
    if(limits.maxHeight>=144) ExcludeFocus(excluding:!widget.ready,child:IgnorePointer(ignoring:!widget.ready,child:
      Column(mainAxisSize:MainAxisSize.min,children:[
    SizedBox(height:42,child:Focus(canRequestFocus:false,descendantsAreFocusable:false,child:ListView(scrollDirection:Axis.horizontal,children:[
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
      for(final char in ['/','-','|','~','_',';',':'])button(char,()=>sendText(char)),
    ])),
    ]))),
  ]));
}
