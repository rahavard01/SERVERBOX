import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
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
    final s = widget.server ?? await showDialog<Server>(context: context, builder: (ctx) => SimpleDialog(
      title: const Text('Open SSH session'), children: [
        if (widget.servers.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Add a server in Overview first.')),
        for (final server in widget.servers) SimpleDialogOption(onPressed: server.sample == null ? null : () => Navigator.pop(ctx, server),
          child: ListTile(leading: Icon(Icons.dns, color: server.sample == null ? Colors.grey : Colors.teal), title: Text(server.name), subtitle: Text(server.host))),
      ]));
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
        Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(12),
          child: DesktopTerminalView(tab.terminal, key: ValueKey(tab.id), focusNode: focus, autofocus: widget.active,
            fontSize: widget.hub.fontSize, colored: widget.hub.darkTerminal))),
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

class DesktopTerminalView extends StatelessWidget {
  const DesktopTerminalView(this.terminal,{super.key,required this.focusNode,this.autofocus=true,this.fontSize=14,this.colored=true});
  final Terminal terminal;
  final FocusNode focusNode;
  final bool autofocus,colored;
  final double fontSize;
  @override
  Widget build(BuildContext context)=>TerminalView(terminal,focusNode:focusNode,autofocus:autofocus,
    hardwareKeyboardOnly:true,alwaysShowCursor:true,textStyle:TerminalStyle(fontSize:fontSize),
    theme:colored?TerminalThemes.defaultTheme:TerminalThemes.whiteOnBlack);
}
