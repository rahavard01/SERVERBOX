import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:xterm/xterm.dart';
import 'server.dart';
import 'scripts.dart';
import 'mobile_terminal.dart';

class TerminalHub extends ChangeNotifier {
  final sessions = <ShellTab>[];
  final opening = <String>{};
  final errors = <String, String>{};
  int serial = 0;
  bool disposed = false;
  int maxLines = 10000;
  double fontSize = 14;
  bool darkTerminal = true;
  void changed() { if (!disposed) notifyListeners(); }
  List<ShellTab> forServer(Server? server) => sessions.where((s) => server == null || s.server.id == server.id).toList();
  Future<ShellTab?> add(Server server) async {
    if (disposed || opening.contains(server.id)) return null;
    opening.add(server.id); errors.remove(server.id); changed();
    try {
      final shell = await server.openShell();
      if (disposed || server.removed) { shell.close(); return null; }
      final tab = ShellTab(++serial, server, shell, changed, maxLines);
      sessions.add(tab); return tab;
    } catch (e) { errors[server.id] = 'Cannot open terminal: $e'; return null; }
    finally { opening.remove(server.id); changed(); }
  }
  void remove(ShellTab tab) { sessions.remove(tab); tab.close(); changed(); }
  void removeServer(Server server) {
    for (final tab in forServer(server)) { sessions.remove(tab); tab.close(); }
    changed();
  }
  @override
  void dispose() { disposed = true; for (final tab in sessions) { tab.close(); } sessions.clear(); super.dispose(); }
}

class TerminalWorkspace extends StatefulWidget {
  const TerminalWorkspace({super.key, required this.hub, this.server, required this.servers, this.active = true,this.mobile=false,this.library,this.onBack});
  final TerminalHub hub;
  final Server? server;
  final List<Server> servers;
  final bool active,mobile;
  final ScriptLibrary? library;
  final VoidCallback? onBack;
  @override
  State<TerminalWorkspace> createState() => _TerminalWorkspaceState();
}
class _TerminalWorkspaceState extends State<TerminalWorkspace> {
  ShellTab? selected;
  final focus = FocusNode(debugLabel: 'SSH keyboard');
  bool attempted = false;
  @override
  void initState() { super.initState(); widget.hub.addListener(changed); activatePage(); }
  @override
  void didUpdateWidget(covariant TerminalWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) activatePage();
    if (oldWidget.active && !widget.active) focus.unfocus();
    if (widget.active && widget.server != null && !attempted && widget.hub.forServer(widget.server).isEmpty) activatePage();
  }
  void changed() { if (mounted) setState(() {}); }
  void activatePage() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !widget.active) return;
      final server = widget.server;
      final tabs = widget.hub.forServer(server);
      if (tabs.isEmpty && server != null && !attempted && server.sample != null) {
        attempted = true; await add(server);
      } else if (tabs.isNotEmpty) {
        attempted = true;
        if (!tabs.contains(selected)) setState(() => selected = tabs.last);
        focus.requestFocus();
      }
    });
  }
  Future<void> add(Server s) async {
    final tab = await widget.hub.add(s);
    if (!mounted || tab == null) return;
    setState(() => selected = tab);
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && widget.active) focus.requestFocus(); });
  }
  Future<void> choose() async {
    final s = widget.server ?? await showDialog<Server>(context: context, builder: (ctx) {
      final scheme=Theme.of(ctx).colorScheme;
      return Dialog(shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(20)),child:SizedBox(width:440,child:Padding(padding:const EdgeInsets.all(20),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[Icon(Icons.terminal,color:scheme.primary),const SizedBox(width:12),const Expanded(child:Text('Open SSH session',style:TextStyle(fontSize:21,fontWeight:FontWeight.w700))),IconButton(onPressed:()=>Navigator.pop(ctx),icon:const Icon(Icons.close))]),
        const SizedBox(height:8),Divider(color:scheme.outlineVariant),const SizedBox(height:8),
        if(widget.servers.isEmpty)const Padding(padding:EdgeInsets.all(16),child:Text('Add a server in Overview first.')),
        ConstrainedBox(constraints:const BoxConstraints(maxHeight:340),child:ListView.separated(shrinkWrap:true,itemCount:widget.servers.length,separatorBuilder:(_,_)=>const SizedBox(height:8),itemBuilder:(_,i){
          final server=widget.servers[i],online=server.sample!=null;
          return Material(color:scheme.surfaceContainerLow,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(13),side:BorderSide(color:scheme.outlineVariant)),clipBehavior:Clip.antiAlias,
            child:ListTile(enabled:online,onTap:online?()=>Navigator.pop(ctx,server):null,leading:Icon(Icons.dns_outlined,color:online?Colors.teal:Colors.grey),
              title:Text(server.name,style:const TextStyle(fontWeight:FontWeight.w600)),subtitle:Text(server.host),trailing:Icon(online?Icons.chevron_right:Icons.cloud_off,size:18)));
        })),
      ]))));
    });
    if (s != null && mounted) await add(s);
  }
  @override
  void dispose() { widget.hub.removeListener(changed); focus.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final tabs = widget.hub.forServer(widget.server);
    final tab = tabs.contains(selected) ? selected : tabs.lastOrNull;
    final error = widget.server == null ? widget.hub.errors.values.lastOrNull : widget.hub.errors[widget.server!.id];
    final opening = widget.server == null ? widget.hub.opening.isNotEmpty : widget.hub.opening.contains(widget.server!.id);
    return LayoutBuilder(builder:(context,constraints){
    final compactHeight=widget.mobile&&tab!=null&&constraints.maxHeight<280;
    return Column(children: [
      Visibility(visible:!compactHeight,maintainState:true,child:Row(children: [
        if(widget.onBack!=null)IconButton(tooltip:'Back',onPressed:widget.onBack,icon:const Icon(Icons.arrow_back))else const Icon(Icons.terminal), const SizedBox(width: 6),
        Expanded(child: Text(widget.server == null ? 'Terminals' : 'SSH terminal', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
        if(!widget.mobile)Text('${tabs.where((s) => !s.ended).length} active', style: const TextStyle(color: Colors.grey)),
        const SizedBox(width: 12),
        FilledButton.icon(onPressed: opening || (widget.server != null && widget.server!.sample == null) ? null : choose,
          icon: const Icon(Icons.add), label: Text(opening ? 'Connecting…' : 'New session')),
      ])),
      if (error != null&&!compactHeight) Padding(padding: const EdgeInsets.all(8), child: Text(error, style: const TextStyle(color: Colors.orangeAccent))),
      SizedBox(height:compactHeight?0:12),
      if (tab != null) ...[
        SizedBox(height: 44, child: ListView.separated(scrollDirection: Axis.horizontal,
          itemCount: tabs.length, separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (_, i) {
            final item=tabs[i];
            return SessionTabChip(
              key:ValueKey(item.id),
              label:'${widget.server == null ? '${item.server.name} · ' : ''}Shell ${item.id}${item.ended ? ' • closed' : ''}',
              selected:tab==item,
              onSelect:(){
                setState(()=>selected=item);
                WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)focus.requestFocus();});
              },
              onClose:(){
                if(tab==item){
                  final next=i+1<tabs.length?tabs[i+1]:i>0?tabs[i-1]:null;
                  setState(()=>selected=next);
                }
                widget.hub.remove(item);
                WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted&&widget.active)focus.requestFocus();});
              },
            );
          })),
        const SizedBox(height: 8),
        Expanded(key:const ValueKey('terminal-viewport'),child: widget.mobile?MobileTerminalView(tab.terminal,key:ValueKey(tab.id),focusNode:focus,fontSize:widget.hub.fontSize,colored:widget.hub.darkTerminal,library:widget.library,onReconnect:tab.ended?()=>add(tab.server):null):DesktopTerminalView(tab.terminal, key: ValueKey(tab.id), focusNode: focus, autofocus: widget.active,
            fontSize: widget.hub.fontSize, colored: widget.hub.darkTerminal)),
      ] else Expanded(child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.terminal, size: 56), const SizedBox(height: 16),
        Text(opening ? 'Opening terminal…' : 'Open a terminal session', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8), const Text('Interactive shell • multiple servers • ANSI colors'),
      ]))),
    ]);
    });
  }
}

class SessionTabChip extends StatelessWidget {
  const SessionTabChip({super.key,required this.label,required this.selected,required this.onSelect,required this.onClose});
  final String label;
  final bool selected;
  final VoidCallback onSelect,onClose;

  @override
  Widget build(BuildContext context) {
    final scheme=Theme.of(context).colorScheme;
    final foreground=selected?scheme.onSecondaryContainer:scheme.onSurface;
    return Center(child:Semantics(selected:selected,button:true,child:Material(
      color:selected?scheme.secondaryContainer:scheme.surfaceContainerLow,
      shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(12),side:BorderSide(color:selected?scheme.primary.withAlpha(110):scheme.outlineVariant)),
      clipBehavior:Clip.antiAlias,
      child:InkWell(onTap:onSelect,child:SizedBox(height:38,child:Row(mainAxisSize:MainAxisSize.min,children:[
        const SizedBox(width:12),
        ConstrainedBox(constraints:const BoxConstraints(maxWidth:240),child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:foreground,fontWeight:selected?FontWeight.w600:FontWeight.w500,fontSize:13))),
        const SizedBox(width:6),
        SizedBox(width:30,height:30,child:IconButton(
          tooltip:'Close session',
          onPressed:onClose,
          padding:EdgeInsets.zero,
          constraints:const BoxConstraints.tightFor(width:30,height:30),
          icon:Icon(Icons.close,size:16,color:foreground),
        )),
        const SizedBox(width:4),
      ])))),
    ));
  }
}

class ShellTab {
  ShellTab(this.id, this.server, this.shell, this.changed, int maxLines) : terminal = MobileInputTerminal(maxLines: maxLines) {
    terminal.onOutput = (value) {
      if (!ended) shell.write(Uint8List.fromList(utf8.encode(value)));
    };
    terminal.onResize = (w, h, pw, ph) {
      if (!ended && w > 0 && h > 0) shell.resizeTerminal(w, h, pw, ph);
    };
    stdout = const Utf8Decoder(allowMalformed: true).bind(shell.stdout).listen(terminal.write, onError: (Object e) => finish());
    stderr = const Utf8Decoder(allowMalformed: true).bind(shell.stderr).listen(terminal.write, onError: (Object e) => finish());
    unawaited(shell.done.then((_) => finish(), onError: (Object e) => finish()));
  }
  final int id;
  final Server server;
  final SSHSession shell;
  final VoidCallback changed;
  final MobileInputTerminal terminal;
  late final StreamSubscription<String> stdout, stderr;
  bool ended = false, disposed = false;
  void finish() {
    if (ended || disposed) return;
    ended = true; terminal.write('\r\n[Session closed]\r\n'); changed();
  }
  void close() {
    if (disposed) return;
    disposed = true; ended = true; terminal.onOutput = null; terminal.onResize = null;
    unawaited(stdout.cancel()); unawaited(stderr.cancel()); shell.close();
  }
}

class DesktopTerminalView extends StatefulWidget {
  const DesktopTerminalView(this.terminal,{super.key,required this.focusNode,this.autofocus=true,this.fontSize=14,this.colored=true});
  final Terminal terminal;
  final FocusNode focusNode;
  final bool autofocus,colored;
  final double fontSize;
  @override
  State<DesktopTerminalView> createState()=>_DesktopTerminalViewState();
}
// xterm's native mouse pan recognizer selects using viewport coordinates.
// During our desktop drag, only the scrollback-anchored selection may write
// to the controller. Native tap, word selection and touch still work.
class DesktopSelectionController extends TerminalController {
  bool desktopDrag=false;

  @override
  void setSelection(CellAnchor base,CellAnchor extent,{SelectionMode? mode}) {
    if(desktopDrag){
      base.dispose();extent.dispose();
      return;
    }
    super.setSelection(base,extent,mode:mode);
  }

  @override
  void clearSelection(){
    if(!desktopDrag)super.clearSelection();
  }

  void setDesktopRange(Buffer buffer,CellOffset start,CellOffset end){
    final current=selection;
    if(current!=null&&selectionMode==SelectionMode.line&&current.begin==start&&current.end==end)return;
    super.setSelection(buffer.createAnchorFromOffset(start),buffer.createAnchorFromOffset(end),mode:SelectionMode.line);
  }
}

class _DesktopTerminalViewState extends State<DesktopTerminalView> {
  final controller=DesktopSelectionController();
  final scrollController=ScrollController();
  final viewKey=GlobalKey<TerminalViewState>();
  int? selectionPointer;
  CellAnchor? dragAnchor;
  Buffer? dragBuffer;
  Offset? downPosition, pointerPosition;
  bool dragging=false;
  Timer? edgeTimer;
  int dragGeneration=0;

  // Keep the initial cell anchored in scrollback, not at a screen coordinate.
  // A single controller owns selection while dragging, including edge scroll.
  void pointerDown(PointerDownEvent event) {
    if(event.kind!=PointerDeviceKind.mouse||(event.buttons&kPrimaryMouseButton)==0||selectionPointer!=null)return;
    final view=viewKey.currentState;
    if(view==null)return;
    cancelDrag();
    final buffer=widget.terminal.buffer;
    if(buffer.lines.length==0)return;
    selectionPointer=event.pointer;
    dragBuffer=buffer;
    downPosition=pointerPosition=event.position;
    dragAnchor=buffer.createAnchorFromOffset(selectionBoundary(event.position));
    widget.focusNode.requestFocus();
  }

  void pointerMove(PointerMoveEvent event) {
    if(event.pointer!=selectionPointer)return;
    if((event.buttons&kPrimaryMouseButton)==0){cancelDrag();return;}
    pointerPosition=event.position;
    if(!dragging&&(event.position-downPosition!).distance<4)return;
    dragging=true;
    controller.desktopDrag=true;
    // Apply the range before paint, not in a competing post-frame callback.
    extendSelection();
    updateEdgeTimer();
  }

  double edgeDelta() {
    final view=viewKey.currentState;
    final point=pointerPosition;
    if(view==null||point==null)return 0;
    final render=view.renderTerminal;
    if(!render.attached||!render.hasSize)return 0;
    final y=render.globalToLocal(point).dy;
    // All visible rows remain selectable without scrolling. Only start
    // scrolling once the pointer enters the padding beyond the text area.
    if(y<0)return -(1+(-y/24)).clamp(1.0,5.0).toDouble()*render.lineHeight;
    if(y>=render.size.height)return (1+(y-render.size.height)/24).clamp(1.0,5.0).toDouble()*render.lineHeight;
    return 0;
  }

  void updateEdgeTimer() {
    if(!dragging||edgeDelta()==0){edgeTimer?.cancel();edgeTimer=null;return;}
    edgeTimer??=Timer.periodic(const Duration(milliseconds:40),(_){
      if(!mounted||!dragging||!scrollController.hasClients||dragBuffer!=widget.terminal.buffer||dragAnchor?.attached!=true){
        cancelDrag();return;
      }
      final delta=edgeDelta();
      if(delta==0){edgeTimer?.cancel();edgeTimer=null;return;}
      final position=scrollController.position;
      if(!position.hasContentDimensions)return;
      final next=(position.pixels+delta).clamp(position.minScrollExtent,position.maxScrollExtent).toDouble();
      if(next!=position.pixels)position.jumpTo(next);
      extendSelection();
      if(next==position.minScrollExtent&&delta<0||next==position.maxScrollExtent&&delta>0){
        edgeTimer?.cancel();edgeTimer=null;
      }
    });
  }

  CellOffset selectionBoundary(Offset point) {
    final render=viewKey.currentState!.renderTerminal;
    final local=render.globalToLocal(point);
    final bounded=Offset(local.dx.clamp(0.0,render.size.width).toDouble(),local.dy.clamp(0.0,(render.size.height-.01).clamp(0.0,render.size.height)).toDouble());
    final cell=render.getCellOffset(bounded);
    final origin=render.getOffset(cell);
    // Selection endpoints are cell boundaries, not inclusive characters.
    // Rounding to the nearest boundary makes left/right drags symmetric.
    final line=widget.terminal.buffer.lines[cell.y];
    var x=cell.x;
    if(x>0&&line.getWidth(x-1)==2){
      final previous=render.getOffset(CellOffset(x-1,cell.y));
      x=bounded.dx<previous.dx+render.cellSize.width?x-1:x+1;
    }else{
      final width=line.getWidth(x)==2?2:1;
      if(bounded.dx>=origin.dx+render.cellSize.width*width/2)x+=width;
    }
    return CellOffset(x.clamp(0,widget.terminal.viewWidth),cell.y);
  }

  void extendSelection() {
    final view=viewKey.currentState;
    final anchor=dragAnchor;
    final buffer=dragBuffer;
    final point=pointerPosition;
    if(view==null||anchor==null||!anchor.attached||buffer==null||buffer!=widget.terminal.buffer||point==null)return;
    final render=view.renderTerminal;
    if(!render.attached||!render.hasSize)return;
    final from=anchor.offset;
    final to=selectionBoundary(point);
    final forward=from.y<to.y||(from.y==to.y&&from.x<=to.x);
    final start=forward?from:to;
    final end=forward?to:from;
    controller.setDesktopRange(buffer,start,end);
  }

  void pointerUp(PointerUpEvent event) {
    if(event.pointer!=selectionPointer)return;
    selectionPointer=null;
    edgeTimer?.cancel();edgeTimer=null;
    pointerPosition=event.position;
    if(dragging)extendSelection();
    final generation=dragGeneration;
    // Native tap/double-click selection can finish normally; a drag's final
    // range is already set and stays locked until the event is complete.
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||generation!=dragGeneration)return;
      cancelDrag();
      unawaited(copySelection());
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void cancelDrag() {
    dragGeneration++;
    controller.desktopDrag=false;
    edgeTimer?.cancel();edgeTimer=null;
    dragAnchor?.dispose();dragAnchor=null;
    dragBuffer=null;selectionPointer=null;downPosition=null;pointerPosition=null;dragging=false;
  }

  void focusChanged(){if(!widget.focusNode.hasFocus)cancelDrag();}
  @override
  void initState(){super.initState();widget.focusNode.addListener(focusChanged);}
  @override
  void didUpdateWidget(covariant DesktopTerminalView oldWidget){
    super.didUpdateWidget(oldWidget);
    if(oldWidget.terminal!=widget.terminal||oldWidget.focusNode!=widget.focusNode)cancelDrag();
    if(oldWidget.focusNode!=widget.focusNode){
      oldWidget.focusNode.removeListener(focusChanged);
      widget.focusNode.addListener(focusChanged);
    }
  }
  Future<bool> copySelection() async {
    final selection=controller.selection;
    if(selection==null)return false;
    final text=widget.terminal.buffer.getText(selection);
    if(text.isEmpty)return false;
    await Clipboard.setData(ClipboardData(text:text));
    return true;
  }
  // Typing and pasting are live terminal input, not scrollback navigation.
  // The xterm key encoder already follows the bottom for handled special
  // keys; our direct text and clipboard paths must do the same explicitly.
  void followLiveInput() {
    cancelDrag();
    controller.clearSelection();
    if(!scrollController.hasClients)return;
    final position=scrollController.position;
    if(position.hasContentDimensions&&position.pixels!=position.maxScrollExtent){
      position.jumpTo(position.maxScrollExtent);
    }
  }
  Future<void> paste() async {
    widget.focusNode.requestFocus();
    final data=await Clipboard.getData(Clipboard.kTextPlain);
    if(!mounted||data?.text==null||data!.text!.isEmpty)return;
    followLiveInput();
    widget.terminal.paste(data.text!);
  }
  KeyEventResult key(FocusNode node,KeyEvent event) {
    if(event is! KeyDownEvent&&event is! KeyRepeatEvent)return KeyEventResult.ignored;
    final keyboard=HardwareKeyboard.instance;
    final logical=event.logicalKey;
    if(keyboard.isControlPressed&&keyboard.isShiftPressed){
      if(logical==LogicalKeyboardKey.keyC){unawaited(copySelection());return KeyEventResult.handled;}
      if(logical==LogicalKeyboardKey.keyV){unawaited(paste());return KeyEventResult.handled;}
    }
    if(keyboard.isShiftPressed&&logical==LogicalKeyboardKey.insert){unawaited(paste());return KeyEventResult.handled;}
    if(keyboard.isControlPressed&&logical==LogicalKeyboardKey.insert){unawaited(copySelection());return KeyEventResult.handled;}
    if(keyboard.isControlPressed&&logical==LogicalKeyboardKey.keyC&&controller.selection!=null){unawaited(copySelection());controller.clearSelection();return KeyEventResult.handled;}
    // Printable keys in hardware-only mode must reach the PTY; leave control,
    // arrows, escape and function keys to xterm's terminal key encoder.
    final ch=event.character;
    if(!keyboard.isControlPressed&&!keyboard.isAltPressed&&!keyboard.isMetaPressed&&ch!=null&&ch.isNotEmpty&&ch.runes.every((r)=>r>=32&&r!=127)){
      followLiveInput();
      widget.terminal.textInput(ch);return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  @override
  void dispose(){widget.focusNode.removeListener(focusChanged);cancelDrag();scrollController.dispose();controller.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>ScrollConfiguration(
    // A mouse drag selects text, never pans the scrollable. Mouse wheel
    // and trackpad scrolling continue to use xterm's existing handlers.
    behavior:ScrollConfiguration.of(context).copyWith(dragDevices:{...ScrollConfiguration.of(context).dragDevices}..remove(PointerDeviceKind.mouse)),
    child:Listener(
    onPointerDown:pointerDown,
    onPointerMove:pointerMove,
    onPointerCancel:(e){if(e.pointer==selectionPointer)cancelDrag();},
    onPointerUp:pointerUp,
    child:TerminalView(widget.terminal,key:viewKey,scrollController:scrollController,controller:controller,focusNode:widget.focusNode,autofocus:widget.autofocus,
      hardwareKeyboardOnly:true,alwaysShowCursor:true,textStyle:TerminalStyle(fontSize:widget.fontSize),
      padding:const EdgeInsets.fromLTRB(12,10,12,10),onKeyEvent:key,
      onSecondaryTapUp:(_,__)=>unawaited(paste()),
      theme:widget.colored?TerminalThemes.defaultTheme:TerminalThemes.whiteOnBlack),
  ));
}
