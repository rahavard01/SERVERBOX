import 'dart:async';
import 'terminal_session.dart';
import 'connection_panel.dart';
import 'terminal_surface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:xterm/xterm.dart';
import 'server.dart';
import 'server_selection_tile.dart';
import 'scripts.dart';
import 'mobile_terminal.dart';
import 'terminal_selection.dart';

export 'terminal_session.dart';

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
  final focus = FocusNode(debugLabel:'SSH keyboard');
  final strip = ScrollController();
  final currentChip = GlobalKey();
  int? focusedId;

  @override
  void initState() {
    super.initState();
    widget.hub.addListener(changed);
    activatePage();
  }

  @override
  void didUpdateWidget(covariant TerminalWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hub != widget.hub) {
      oldWidget.hub.removeListener(changed);
      widget.hub.addListener(changed);
    }
    if ((!oldWidget.active && widget.active) || oldWidget.server != widget.server || oldWidget.hub != widget.hub) activatePage();
    if (!widget.active) focus.unfocus();
  }

  void activatePage() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.active) return;
      final tabs = widget.hub.forServer(widget.server);
      if (tabs.isEmpty && widget.server != null) {
        add(widget.server!);
      } else if (tabs.isNotEmpty) {
        select(tabs.contains(selected) ? selected! : tabs.last);
      }
    });
  }

  void changed() {
    if (!mounted) return;
    setState(() {});
  }

  void select(ShellTab tab) {
    setState(() => selected = tab);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || selected != tab || !widget.active) return;
      final chip = currentChip.currentContext;
      if (chip != null) Scrollable.ensureVisible(chip, alignment: .5);
      if (!tab.ended) focus.requestFocus();
    });
  }

  void add(Server server) {
    final tab = widget.hub.start(server);
    if (tab != null) select(tab);
  }

  void remove(ShellTab tab) {
    final tabs = widget.hub.forServer(widget.server);
    final i = tabs.indexOf(tab);
    if (i < 0) return;
    if ((tabs.contains(selected) ? selected : tabs.last) == tab) {
      if (tabs.length == 1) {
        selected = null;
      } else {
        select(i+1 < tabs.length ? tabs[i+1] : tabs[i-1]);
      }
    }
    widget.hub.remove(tab);
  }

  Future<void> choose() async {
    final s = widget.server ?? await showDialog<Server>(context: context, builder: (ctx) {
      final scheme=Theme.of(ctx).colorScheme;
      return Dialog(insetPadding:const EdgeInsets.symmetric(horizontal:16,vertical:12),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(20)),child:SizedBox(width:440,child:Padding(padding:const EdgeInsets.all(16),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[Icon(Icons.terminal,color:scheme.primary),const SizedBox(width:12),const Expanded(child:Text('Open SSH session',style:TextStyle(fontSize:19,fontWeight:FontWeight.w700))),IconButton(onPressed:()=>Navigator.pop(ctx),icon:const Icon(Icons.close))]),
        Divider(color:scheme.outlineVariant),const SizedBox(height:8),
        if(widget.servers.isEmpty)const Padding(padding:EdgeInsets.all(16),child:Text('Add a server in Overview first.')),
        Flexible(child:ConstrainedBox(constraints:const BoxConstraints(maxHeight:340),child:ListView.separated(shrinkWrap:true,itemCount:widget.servers.length,separatorBuilder:(_,_)=>const SizedBox(height:8),itemBuilder:(_,i){
          final server=widget.servers[i];
          return ServerSelectionTile(server:server,onTap:server.removed?null:()=>Navigator.pop(ctx,server));
        }))),
      ]))));
    });
    if (s != null && mounted) add(s);
  }

  void wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !strip.hasClients || event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (mounted && strip.hasClients) strip.position.pointerScroll(event.scrollDelta.dy);
    });
  }

  Widget tabBar(List<ShellTab> tabs, ShellTab tab) {
    final labels = <ShellTab,String>{};
    final used = <String>{};
    for (final item in widget.hub.sessions) {
      final name = item.server.name;
      var label = name;
      var i = 0;
      while (!used.add(label)) { label = '$name (${++i})'; }
      labels[item] = label;
    }
    return SizedBox(height:widget.mobile?46:40,child:Row(children:[
      Flexible(child:Listener(onPointerSignal:wheel,child:ScrollConfiguration(
        behavior:ScrollConfiguration.of(context).copyWith(
          dragDevices:{...ScrollConfiguration.of(context).dragDevices,PointerDeviceKind.mouse},scrollbars:false),
        child:Scrollbar(controller:strip,thumbVisibility:true,thickness:3,child:SingleChildScrollView(
          controller:strip,scrollDirection:Axis.horizontal,
          child:Row(children:[for(final item in tabs)
            Padding(key:ValueKey(item.id),padding:const EdgeInsets.only(right:6,bottom:4),child:SessionTabChip(
              key:item==tab?currentChip:null,label:labels[item]!,selected:tab==item,
              disconnected:item.state==SessionState.failed || item.state==SessionState.reconnecting,
              onSelect:()=>select(item),onClose:()=>remove(item),
            )),
          ]),
        )),
      ))),
      Padding(padding:const EdgeInsets.only(bottom:4),child:IconButton.filled(
        tooltip:'New session',onPressed:choose,icon:const Icon(Icons.add,size:20),
        style:IconButton.styleFrom(
          fixedSize:const Size(33,32),minimumSize:Size.zero,padding:EdgeInsets.zero,
          tapTargetSize:widget.mobile?MaterialTapTargetSize.padded:MaterialTapTargetSize.shrinkWrap,
          shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(9)),
        ))),
    ]));
  }

  Widget terminalPane(ShellTab tab) {
    final panel = ConnectionPanel(tab: tab, onClose: () => remove(tab));
    final hub = widget.hub;
    if (widget.mobile) {
      return MobileTerminalView(
        tab.terminal, key: ValueKey(tab.id), focusNode: focus,
        fontSize: hub.fontSize, colored: hub.darkTerminal, library: widget.library,
        ready: !tab.ended, status: panel,
      );
    }
    return TerminalSurface(
      key: ValueKey(tab.id), ready: !tab.ended, colored: hub.darkTerminal, status: panel,
      child: DesktopTerminalView(
        tab.terminal, focusNode: focus, autofocus: widget.active,
        fontSize: hub.fontSize, colored: hub.darkTerminal,
      ),
    );
  }

  @override
  void dispose() { widget.hub.removeListener(changed); strip.dispose(); focus.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final tabs = widget.hub.forServer(widget.server);
    final tab = tabs.contains(selected) ? selected : tabs.lastOrNull;
    final liveId = tab != null && !tab.ended && widget.active ? tab.id : null;
    if (focusedId != liveId) {
      focusedId = liveId;
      if (liveId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && focusedId == liveId && ModalRoute.of(context)?.isCurrent != false) focus.requestFocus();
        });
      }
    }
    return LayoutBuilder(builder:(context,constraints){
      final compact=widget.mobile && tab!=null && constraints.maxHeight<280;
      return Column(children: [
        if(!compact) Row(children:[
          if(widget.onBack!=null)IconButton(tooltip:'Back',onPressed:widget.onBack,icon:const Icon(Icons.arrow_back))else const Icon(Icons.terminal),
          const SizedBox(width:6),
          Expanded(child:Text(widget.server==null?'Terminals':'SSH terminal',style:const TextStyle(fontSize:22,fontWeight:FontWeight.w700))),
          if(!widget.mobile) Text('${tabs.where((s)=>!s.ended).length} active',style:const TextStyle(color:Colors.grey)),
        ]),
        if(!compact)const SizedBox(height:12),
        if(tab==null) Expanded(child:Center(child:FilledButton.icon(onPressed:choose,icon:const Icon(Icons.add),label:const Text('New session'))))
        else ...[
          tabBar(tabs,tab),
          if(!compact)const SizedBox(height:6),
          Expanded(key:const ValueKey('terminal-viewport'),child:terminalPane(tab)),
        ]
      ]);
    });
  }
}

class SessionTabChip extends StatelessWidget {
  const SessionTabChip({
    super.key,
    required this.label,
    required this.selected,
    this.disconnected = false,
    required this.onSelect,
    required this.onClose,
  });
  final String label;
  final bool selected, disconnected;
  final VoidCallback onSelect, onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final warning = scheme.brightness == Brightness.dark
        ? const Color(0xffff6666)
        : Colors.red.shade800;
    final (background, foreground, borderColor) = switch ((selected, disconnected)) {
      (false, _) => (scheme.surfaceContainerLow, scheme.onSurface, scheme.outlineVariant),
      (true, true) => (
        Color.alphaBlend(warning.withAlpha(40), scheme.surfaceContainerLow),
        scheme.onErrorContainer,
        warning,
      ),
      (true, false) => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
        scheme.primary,
      ),
    };
    return Center(
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
            side: BorderSide(color: selected ? borderColor.withAlpha(110) : borderColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onSelect,
            child: SizedBox(
              height: 32,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(width: 9),
                  if (disconnected) ...[
                    Icon(Icons.error, size: 16, color: warning, semanticLabel: 'Disconnected'),
                    const SizedBox(width: 5),
                  ],
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 240),
                    // Segoe UI's visible glyphs sit below the line box center.
                    // Shift only the label, preserving the icon and hit target geometry.
                    child: Transform.translate(
                      offset: Theme.of(context).platform == TargetPlatform.windows
                          ? const Offset(0, -1.5)
                          : Offset.zero,
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: foreground,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: IconButton(
                      tooltip: 'Close session',
                      onPressed: onClose,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                      icon: Icon(Icons.close, size: 14, color: scheme.onSurfaceVariant),
                    ),
                  ),
                  const SizedBox(width: 1),
                ],
              ),
            ),
          ),
        ),
      ),
    );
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
      terminal.addResetListener(clearInputSelection);
    } else {
      final observer = ObservedKeyInput(terminal.inputHandler, clearInputSelection);
      keyObserver = observer;
      terminal.inputHandler = observer;
    }
  }

  void detachInput(Terminal terminal) {
    if (terminal is MobileInputTerminal) {
      terminal.removeUserInputListener(onTerminalInput);
      terminal.removeResetListener(clearInputSelection);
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
