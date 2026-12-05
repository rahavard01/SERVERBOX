import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';
import 'package:xterm/flutter.dart' show TerminalView;
import 'server.dart';

class TerminalWorkspace extends StatefulWidget {
  const TerminalWorkspace({super.key, required this.server});
  final Server server;
  @override
  State<TerminalWorkspace> createState() => _TerminalWorkspaceState();
}
class _TerminalWorkspaceState extends State<TerminalWorkspace> {
  final tabs = <_Session>[];
  int selected = 0, serial = 0;
  bool opening = false;

  Future<void> add() async {
    if (opening) return;
    setState(() => opening = true);
    try {
      final shell = await widget.server.openShell();
      if (!mounted) { shell.close(); return; }
      final tab = _Session(++serial, shell, () { if (mounted) setState(() {}); });
      setState(() { tabs.add(tab); selected = tabs.length - 1; });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cannot open terminal: $e')));
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }
  void remove(int i) {
    final tab = tabs.removeAt(i);
    tab.close();
    setState(() {
      if (selected > i) selected--;
      if (selected >= tabs.length) selected = tabs.isEmpty ? 0 : tabs.length - 1;
    });
  }
  @override
  void dispose() {
    for (final tab in tabs) { tab.close(); }
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => Column(children: [
    Row(children: [
      const Icon(Icons.terminal), const SizedBox(width: 10),
      const Expanded(child: Text('SSH terminal', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
      FilledButton.icon(onPressed: opening || widget.server.sample == null ? null : add,
        icon: const Icon(Icons.add), label: Text(opening ? 'Connecting…' : 'New session')),
    ]),
    const SizedBox(height: 12),
    if (tabs.isNotEmpty) ...[
      SizedBox(height: 42, child: ListView.separated(scrollDirection: Axis.horizontal,
        itemCount: tabs.length, separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (_, i) => Row(mainAxisSize: MainAxisSize.min, children: [
          ChoiceChip(selected: selected == i, label: Text('Shell ${tabs[i].id}${tabs[i].ended ? ' • closed' : ''}'),
            onSelected: (_) => setState(() => selected = i)),
          IconButton(tooltip: 'Close session', icon: const Icon(Icons.close, size: 17), onPressed: () => remove(i)),
        ]))),
      const SizedBox(height: 8),
      Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(12),
        child: IndexedStack(index: selected, children: [
          for (final tab in tabs) TerminalView(tab.terminal, key: ValueKey(tab.id)),
        ]))),
    ] else const Expanded(child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.terminal, size: 56), SizedBox(height: 16),
      Text('Open a terminal session', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
      SizedBox(height: 8), Text('Interactive shell • multiple tabs • ANSI colors'),
    ]))),
  ]);
}

class _Session {
  _Session(this.id, this.shell, this.changed) {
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
  final SSHSession shell;
  final VoidCallback changed;
  final terminal = Terminal(maxLines: 10000);
  late final StreamSubscription<String> stdout, stderr;
  bool ended = false, disposed = false;
  void finish() {
    if (ended || disposed) return;
    ended = true;
    terminal.write('\r\n[Session closed]\r\n');
    changed();
  }
  void close() {
    if (disposed) return;
    disposed = true;
    ended = true;
    terminal.onOutput = null;
    terminal.onResize = null;
    unawaited(stdout.cancel());
    unawaited(stderr.cancel());
    shell.close();
  }
}
