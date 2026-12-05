import 'dart:convert';
import 'dart:async';
import 'processes.dart';
import 'package:flutter/material.dart';
import 'server.dart';

enum ManagementKind { processes, services, docker }

String shellQuote(String text) => "'${text.replaceAll("'", "'\"'\"'")}'";

class ManagedItem {
  const ManagedItem(this.id, this.name, this.status, this.detail);
  final String id, name, status, detail;
}
List<ManagedItem> parseManaged(ManagementKind kind, String text) {
  final items = <ManagedItem>[];
  for (final row in const LineSplitter().convert(text)) {
    final parts = row.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) continue;
    switch (kind) {
      case ManagementKind.processes:
        if (parts.length >= 5 && int.tryParse(parts[0]) != null) {
          items.add(ManagedItem(parts[0], parts.sublist(4).join(' '), 'CPU ${parts[2]}%', 'PID ${parts[0]} • ${parts[1]} • RAM ${parts[3]}%'));
        }
      case ManagementKind.services:
        if (parts.length >= 4 && parts[0].endsWith('.service')) {
          items.add(ManagedItem(parts[0], parts[0], parts[2], parts.sublist(3).join(' ')));
        }
      case ManagementKind.docker:
        final cols = row.split('\t');
        if (cols.length >= 4 && RegExp(r'^[a-f0-9]{12,64}$').hasMatch(cols[0])) {
          items.add(ManagedItem(cols[0], cols[1], cols[2], cols[3]));
        }
    }
  }
  return items;
}

class ManagementWorkspace extends StatefulWidget {
  const ManagementWorkspace({super.key, required this.server, required this.kind, this.active = true});
  final bool active;
  final Server server;
  final ManagementKind kind;
  @override
  State<ManagementWorkspace> createState() => _ManagementWorkspaceState();
}
class _ManagementWorkspaceState extends State<ManagementWorkspace> {
  List<ManagedItem> items = [];
  bool busy = false;
  String message = 'Load the current list from the server.';
  String query = '';
  bool attempted = false;
  @override
  void initState() { super.initState(); activatePage(); }
  @override
  void didUpdateWidget(covariant ManagementWorkspace oldWidget) { super.didUpdateWidget(oldWidget); if (widget.active && !oldWidget.active) attempted = false; activatePage(); }
  void activatePage() {
    if (widget.kind == ManagementKind.processes || !widget.active || attempted || widget.server.sample == null) return;
    attempted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && widget.active) unawaited(load()); else attempted = false; });
  }
  String get title => switch(widget.kind) {
    ManagementKind.processes => 'Processes', ManagementKind.services => 'System services', ManagementKind.docker => 'Docker containers',
  };
  String get listCommand => switch(widget.kind) {
    ManagementKind.processes => 'ps -eo pid,user,pcpu,pmem,comm --sort=-pcpu | head -n 101',
    ManagementKind.services => 'SYSTEMD_COLORS=0 systemctl list-units --type=service --all --no-pager --plain --no-legend --full',
    ManagementKind.docker => "command -v docker >/dev/null 2>&1 || { echo Docker-not-installed >&2; exit 127; }; docker ps -a --no-trunc --format '{{.ID}}\t{{.Names}}\t{{.Status}}\t{{.Image}}'",
  };
  Future<void> load() async {
    if (busy || widget.server.sample == null) return;
    setState(() { busy = true; message = ''; });
    try {
      final result = await widget.server.execute(listCommand);
      if (!mounted) return;
      if (result.exitCode != 0) { setState(() { items = []; message = result.exitCode == 127 && widget.kind == ManagementKind.docker ? 'Docker is not installed on this server.' : result.stderr.isEmpty ? 'Listing failed.' : result.stderr; }); return; }
      setState(() { items = parseManaged(widget.kind, result.stdout); message = '${items.length} items'; });
    } catch(e) { if (mounted) setState(() => message = 'Failed: $e'); }
    finally { if (mounted) setState(() => busy = false); }
  }

  Future<void> action(ManagedItem item, String verb) async {
    final id = shellQuote(item.id);
    String? command;
    final readOnly = verb == 'logs' || verb == 'inspect';
    switch (widget.kind) {
      case ManagementKind.processes:
        if (verb == 'terminate' && int.tryParse(item.id) != null && int.parse(item.id) > 1) command = 'kill -TERM -- $id';
      case ManagementKind.services:
        if (['start','stop','restart'].contains(verb)) command = 'systemctl $verb -- $id';
        if (verb == 'logs') command = 'journalctl -u $id -n 200 --no-pager';
      case ManagementKind.docker:
        if (['start','stop','restart'].contains(verb)) command = 'docker $verb $id';
        if (verb == 'logs') command = 'docker logs --tail 200 $id';
        if (verb == 'inspect') command = 'docker inspect $id';
    }
    if (command == null || busy) return;
    if (!readOnly) {
      final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: Text('$verb ${item.name}?'), content: Text('This changes the remote server. Confirm the selected target.'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm'))]));
      if (!mounted || accepted != true) return;
    }
    setState(() => busy = true);
    try {
      final result = await widget.server.execute(command);
      if (!mounted) return;
      if (readOnly || result.exitCode != 0) {
        final output = '${result.stdout}\n${result.stderr}';
        await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
          title: Text('$verb • ${item.name}'),
          content: SizedBox(width: 680, height: 400, child: SingleChildScrollView(child: SelectableText(output.length > 100000 ? output.substring(0,100000) : output))),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))]));
      } else { setState(() => message = '$verb completed for ${item.name}'); }
    } catch (e) { if (mounted) setState(() => message = 'Action failed: $e'); }
    finally { if (mounted) setState(() => busy = false); }
    if (mounted && !readOnly) await load();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.kind == ManagementKind.processes) return ProcessWorkspace(server:widget.server,active:widget.active);
    final visible = items.where((e) => '${e.name} ${e.id} ${e.status}'.toLowerCase().contains(query.toLowerCase())).toList();
    final enabled = !busy && widget.server.sample != null;
    final verbs = switch(widget.kind) {
      ManagementKind.processes => ['terminate'], ManagementKind.services => ['start','stop','restart','logs'], ManagementKind.docker => ['start','stop','restart','logs','inspect'],
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Expanded(child: Text(title, style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w700))),
        FilledButton.icon(onPressed: enabled ? load : null, icon: const Icon(Icons.refresh), label: const Text('Refresh'))]),
      const SizedBox(height: 12),
      TextField(onChanged: (v) => setState(() => query = v), decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: 'Filter items', border: OutlineInputBorder(borderRadius: BorderRadius.circular(18)))),
      const SizedBox(height: 12), if (busy) const LinearProgressIndicator(), Text(message), const SizedBox(height: 12),
      Expanded(child: Card(elevation: 0, child: ListView.separated(itemCount: visible.length, separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (_, i) {
          final item = visible[i];
          return ListTile(title: Text(item.name), subtitle: Text(item.detail, maxLines: 1, overflow: TextOverflow.ellipsis),
            leading: Icon(widget.kind == ManagementKind.docker ? Icons.inventory_2_outlined : Icons.settings_outlined),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(item.status), const SizedBox(width: 8),
              PopupMenuButton<String>(enabled: enabled, onSelected: (v) => action(item,v),
                itemBuilder: (_) => [for (final v in verbs) PopupMenuItem(value: v, child: Text(v))]),
            ]));
        }))),
    ]);
  }
}
