import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:xterm/xterm.dart';
import 'server.dart';
import 'server_selection_tile.dart';
import 'scripts.dart';
import 'mobile_terminal.dart';
import 'terminal_selection.dart';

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
          return ServerSelectionTile(server:server,onTap:online?()=>Navigator.pop(ctx,server):null);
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
    ended = true; terminal.cancelPendingPaste(); terminal.write('\r\n[Session closed]\r\n'); changed();
  }
  void close() {
    if (disposed) return;
    disposed = true; ended = true; terminal.cancelPendingPaste(); terminal.onOutput = null; terminal.onResize = null;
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
class _DesktopTerminalViewState extends State<DesktopTerminalView> with WidgetsBindingObserver {
  final controller = AnchoredSelectionController();
  final scrollController = ScrollController();
  final viewKey = GlobalKey<TerminalViewState>();
  late final drag = TerminalSelectionDrag(
    controller: controller, scroll: scrollController,
    view: () => viewKey.currentState, terminal: () => widget.terminal,
    isMounted: () => mounted,
  );
  ObservedKeyInput? keyObserver;
  int? secondaryPointer;
  Offset? secondaryOrigin;

  void attachInput(Terminal terminal) {
    if (terminal is MobileInputTerminal) {
      terminal.addUserInputListener(onTerminalInput);
    } else {
      final observer = ObservedKeyInput(terminal.inputHandler, clearInputSelection);
      keyObserver = observer;
      terminal.inputHandler = observer;
    }
  }

  void detachInput(Terminal terminal) {
    if (terminal is MobileInputTerminal) {
      terminal.removeUserInputListener(onTerminalInput);
    } else {
      final observer = keyObserver;
      if (observer != null && identical(terminal.inputHandler, observer)) {
        terminal.inputHandler = observer.delegate;
      }
      keyObserver = null;
    }
  }

  void pointerDown(PointerDownEvent event) {
    // xterm maps its tertiary tap callback to secondary tap. Keep paste
    // under our explicit physical right-button route, never the wheel.
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons == kSecondaryMouseButton && !drag.active) {
      secondaryPointer = event.pointer;
      secondaryOrigin = event.position;
      return;
    }
    secondaryPointer = null; secondaryOrigin = null;
    drag.mouseDown(event);
    if (drag.pointer == event.pointer) widget.focusNode.requestFocus();
  }

  void pointerMove(PointerMoveEvent event) {
    if (event.pointer == secondaryPointer &&
        (event.position - secondaryOrigin!).distance > kTouchSlop) {
      secondaryPointer = null; secondaryOrigin = null;
    }
    drag.move(event);
  }

  void pointerUp(PointerUpEvent event) {
    if (event.pointer == secondaryPointer) {
      final origin = secondaryOrigin;
      secondaryPointer = null; secondaryOrigin = null;
      if (origin != null && (event.position - origin).distance <= kTouchSlop &&
          !drag.active && widget.terminal.mouseMode == MouseMode.none) {
        unawaited(paste());
      }
      return;
    }
    drag.end(event, onComplete: () => unawaited(copySelection()));
  }

  void pointerCancel(PointerCancelEvent event) {
    if (event.pointer == secondaryPointer) {
      secondaryPointer = null; secondaryOrigin = null;
    }
    drag.end(event);
  }

  void focusChanged() {
    if (!widget.focusNode.hasFocus) {
      secondaryPointer = null; secondaryOrigin = null;
      drag.cancel();
    }
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) drag.cancel();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.focusNode.addListener(focusChanged);
    attachInput(widget.terminal);
  }

  @override
  void didUpdateWidget(covariant DesktopTerminalView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.terminal != widget.terminal || oldWidget.focusNode != widget.focusNode) {
      drag.cancel();
      controller.clearSelection();
    }
    if (oldWidget.terminal != widget.terminal) {
      detachInput(oldWidget.terminal);
      attachInput(widget.terminal);
    }
    if (oldWidget.focusNode != widget.focusNode) {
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
  // Selection cleanup must not also move the viewport on native key
  // events. TerminalView owns that scroll, including Enter and Backspace.
  void clearInputSelection() {
    drag.cancel();
    if (controller.selection != null) controller.clearSelection();
  }

  void onTerminalInput(TerminalUserInputKind kind) {
    clearInputSelection();
    if (kind == TerminalUserInputKind.paste) {
      scrollTerminalToLive(scrollController);
    }
  }

  void directTextInput(String text) {
    if (widget.terminal is! MobileInputTerminal) clearInputSelection();
    scrollTerminalToLive(scrollController);
    widget.terminal.textInput(text);
  }
  Future<void> paste() async {
    widget.focusNode.requestFocus();
    final data=await Clipboard.getData(Clipboard.kTextPlain);
    if(!mounted||data?.text==null||data!.text!.isEmpty)return;
    final terminal = widget.terminal;
    if (terminal is MobileInputTerminal) {
      terminal.paste(data.text!);
    } else {
      clearInputSelection();
      scrollTerminalToLive(scrollController);
      terminal.paste(normalizeTerminalPaste(data.text!));
    }
  }
  KeyEventResult key(FocusNode node,KeyEvent event) {
    if(event is! KeyDownEvent&&event is! KeyRepeatEvent)return KeyEventResult.ignored;
    final keyboard=HardwareKeyboard.instance;
    final logical=event.logicalKey;
    if(keyboard.isControlPressed&&keyboard.isShiftPressed){
      if(logical==LogicalKeyboardKey.keyC){unawaited(copySelection());return KeyEventResult.handled;}
      if(logical==LogicalKeyboardKey.keyV){unawaited(paste());return KeyEventResult.handled;}
    }
    if(keyboard.isControlPressed&&!keyboard.isAltPressed&&!keyboard.isMetaPressed&&logical==LogicalKeyboardKey.keyV){unawaited(paste());return KeyEventResult.handled;}
    if(keyboard.isShiftPressed&&logical==LogicalKeyboardKey.insert){unawaited(paste());return KeyEventResult.handled;}
    if(keyboard.isControlPressed&&logical==LogicalKeyboardKey.insert){unawaited(copySelection());return KeyEventResult.handled;}
    if(keyboard.isControlPressed&&logical==LogicalKeyboardKey.keyC&&controller.selection!=null){unawaited(copySelection());drag.cancel();controller.clearSelection();return KeyEventResult.handled;}
    // Printable keys in hardware-only mode must reach the PTY; leave control,
    // arrows, escape and function keys to xterm's terminal key encoder.
    final ch=event.character;
    if(!keyboard.isControlPressed&&!keyboard.isAltPressed&&!keyboard.isMetaPressed&&ch!=null&&ch.isNotEmpty&&ch.runes.every((r)=>r>=32&&r!=127)){
      directTextInput(ch);return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  @override
  void dispose(){WidgetsBinding.instance.removeObserver(this);widget.focusNode.removeListener(focusChanged);detachInput(widget.terminal);drag.dispose();scrollController.dispose();controller.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>ScrollConfiguration(
    // A mouse drag selects text, never pans the scrollable. Mouse wheel
    // and trackpad scrolling continue to use xterm's existing handlers.
    behavior:ScrollConfiguration.of(context).copyWith(dragDevices:{...ScrollConfiguration.of(context).dragDevices}..remove(PointerDeviceKind.mouse)),
    child:Listener(
    onPointerDown:pointerDown,
    onPointerMove:pointerMove,
    onPointerCancel:pointerCancel,
    onPointerUp:pointerUp,
    child:ClipRect(child:TerminalView(widget.terminal,key:viewKey,scrollController:scrollController,controller:controller,focusNode:widget.focusNode,autofocus:widget.autofocus,
      hardwareKeyboardOnly:true,alwaysShowCursor:true,textStyle:TerminalStyle(fontSize:widget.fontSize),
      padding:const EdgeInsets.fromLTRB(12,10,12,10),onKeyEvent:key,
      theme:widget.colored?TerminalThemes.defaultTheme:TerminalThemes.whiteOnBlack)),
  ));
}
