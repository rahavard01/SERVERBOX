import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:xterm/xterm.dart';
import 'server.dart';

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
  const TerminalWorkspace({super.key, required this.hub, this.server, required this.servers, this.active = true});
  final TerminalHub hub;
  final Server? server;
  final List<Server> servers;
  final bool active;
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
    return Column(children: [
      Row(children: [
        const Icon(Icons.terminal), const SizedBox(width: 10),
        Expanded(child: Text(widget.server == null ? 'Terminals' : 'SSH terminal', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
        Text('${tabs.where((s) => !s.ended).length} active', style: const TextStyle(color: Colors.grey)),
        const SizedBox(width: 12),
        FilledButton.icon(onPressed: opening || (widget.server != null && widget.server!.sample == null) ? null : choose,
          icon: const Icon(Icons.add), label: Text(opening ? 'Connecting…' : 'New session')),
      ]),
      if (error != null) Padding(padding: const EdgeInsets.all(8), child: Text(error, style: const TextStyle(color: Colors.orangeAccent))),
      const SizedBox(height: 12),
      if (tab != null) ...[
        SizedBox(height: 44, child: ListView.separated(scrollDirection: Axis.horizontal,
          itemCount: tabs.length, separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (_, i) => Row(mainAxisSize: MainAxisSize.min, children: [
            ChoiceChip(selected: tab == tabs[i], label: Text('${widget.server == null ? '${tabs[i].server.name} · ' : ''}Shell ${tabs[i].id}${tabs[i].ended ? ' • closed' : ''}'),
              onSelected: (_) { setState(() => selected = tabs[i]); WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) focus.requestFocus(); }); }),
            IconButton(tooltip: 'Close session', icon: const Icon(Icons.close, size: 17), onPressed: () => widget.hub.remove(tabs[i])),
          ]))),
        const SizedBox(height: 8),
        Expanded(child: DesktopTerminalView(tab.terminal, key: ValueKey(tab.id), focusNode: focus, autofocus: widget.active,
            fontSize: widget.hub.fontSize, colored: widget.hub.darkTerminal)),
      ] else Expanded(child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.terminal, size: 56), const SizedBox(height: 16),
        Text(opening ? 'Opening terminal…' : 'Open a terminal session', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8), const Text('Interactive shell • multiple servers • ANSI colors'),
      ]))),
    ]);
  }
}

class ShellTab {
  ShellTab(this.id, this.server, this.shell, this.changed, int maxLines) : terminal = Terminal(maxLines: maxLines) {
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
  final Terminal terminal;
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
class _DesktopTerminalViewState extends State<DesktopTerminalView> {
  final controller=TerminalController();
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
  // The xterm drag recognizer recomputes its starting screen coordinate after
  // scrolling; reapply our anchored selection after its gesture callbacks.
  void pointerDown(PointerDownEvent event) {
    if(event.kind!=PointerDeviceKind.mouse||(event.buttons&kPrimaryMouseButton)==0||selectionPointer!=null)return;
    final view=viewKey.currentState;
    if(view==null)return;
    cancelDrag();
    final render=view.renderTerminal;
    final buffer=widget.terminal.buffer;
    if(buffer.lines.length==0)return;
    selectionPointer=event.pointer;
    dragBuffer=buffer;
    downPosition=pointerPosition=event.position;
    dragAnchor=buffer.createAnchorFromOffset(render.getCellOffset(render.globalToLocal(event.position)));
    widget.focusNode.requestFocus();
  }

  void pointerMove(PointerMoveEvent event) {
    if(event.pointer!=selectionPointer)return;
    if((event.buttons&kPrimaryMouseButton)==0){cancelDrag();return;}
    pointerPosition=event.position;
    if(!dragging&&(event.position-downPosition!).distance<4)return;
    dragging=true;
    final generation=dragGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(mounted&&generation==dragGeneration&&dragging)extendSelection();
    });
    WidgetsBinding.instance.scheduleFrame();
    updateEdgeTimer();
  }

  double edgeDelta() {
    final view=viewKey.currentState;
    final point=pointerPosition;
    if(view==null||point==null)return 0;
    final render=view.renderTerminal;
    if(!render.attached||!render.hasSize)return 0;
    final y=render.globalToLocal(point).dy;
    // Start close to either edge, including the terminal's outer padding.
    const edge=24.0;
    if(y<edge)return -((edge-y)/edge).clamp(.5,5.0).toDouble()*render.lineHeight;
    if(y>render.size.height-edge)return ((y-render.size.height+edge)/edge).clamp(.5,5.0).toDouble()*render.lineHeight;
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

  void extendSelection() {
    final view=viewKey.currentState;
    final anchor=dragAnchor;
    final buffer=dragBuffer;
    final point=pointerPosition;
    if(view==null||anchor==null||!anchor.attached||buffer==null||buffer!=widget.terminal.buffer||point==null)return;
    final render=view.renderTerminal;
    if(!render.attached||!render.hasSize)return;
    final local=render.globalToLocal(point);
    final bounded=Offset(local.dx.clamp(0.0,render.size.width).toDouble(),local.dy.clamp(0.0,(render.size.height-.01).clamp(0.0,render.size.height)).toDouble());
    final from=anchor.offset;
    final to=render.getCellOffset(bounded);
    final forward=from.y<to.y||(from.y==to.y&&from.x<=to.x);
    // The end of a line selection is exclusive; include both endpoint cells.
    final start=forward?from:to;
    final end=forward?to:from;
    controller.setSelection(buffer.createAnchorFromOffset(start),buffer.createAnchor(end.x+1,end.y),mode:SelectionMode.line);
  }

  void pointerUp(PointerUpEvent event) {
    if(event.pointer!=selectionPointer)return;
    selectionPointer=null;
    edgeTimer?.cancel();edgeTimer=null;
    pointerPosition=event.position;
    final generation=dragGeneration;
    // Wait for the native recognizer to finish (including double-click word
    // selection), then copy the final range exactly once.
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||generation!=dragGeneration)return;
      if(dragging)extendSelection();
      cancelDrag();
      unawaited(copySelection());
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void cancelDrag() {
    dragGeneration++;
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
  Widget build(BuildContext context)=>Listener(
    onPointerDown:pointerDown,
    onPointerMove:pointerMove,
    onPointerCancel:(e){if(e.pointer==selectionPointer)cancelDrag();},
    onPointerUp:pointerUp,
    child:TerminalView(widget.terminal,key:viewKey,scrollController:scrollController,controller:controller,focusNode:widget.focusNode,autofocus:widget.autofocus,
      hardwareKeyboardOnly:true,alwaysShowCursor:true,textStyle:TerminalStyle(fontSize:widget.fontSize),
      padding:const EdgeInsets.fromLTRB(12,10,12,10),onKeyEvent:key,
      onSecondaryTapUp:(_,__)=>unawaited(paste()),
      theme:widget.colored?TerminalThemes.defaultTheme:TerminalThemes.whiteOnBlack),
  );
}
