import 'dart:async';
import 'dart:io';
import 'package:window_manager/window_manager.dart';
import 'package:flutter/material.dart';
import 'server.dart';
import 'details.dart';
import 'batch.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    const options = WindowOptions(size: Size(1320, 860), minimumSize: Size(1000, 680),
      center: true, title: 'SERVERBOX', titleBarStyle: TitleBarStyle.hidden);
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }
  runApp(const ServerBox());
}

class WindowChrome extends StatelessWidget {
  const WindowChrome({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: Column(children: [
      SizedBox(height: 42, child: Row(children: [
        Expanded(child: DragToMoveArea(child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(children: [
            const Icon(Icons.dns_rounded, size: 18, color: accent),
            const SizedBox(width: 9),
            const Text('SERVERBOX', style: TextStyle(fontSize: 11, letterSpacing: 1.6, fontWeight: FontWeight.w700)),
            const SizedBox(width: 12),
            Text('Infrastructure workspace', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 11)),
          ]),
        ))),
        IconButton( onPressed: () => unawaited(windowManager.minimize()), icon: const Icon(Icons.remove, size: 17)),
        IconButton( onPressed: () async { if (await windowManager.isMaximized()) { await windowManager.unmaximize(); } else { await windowManager.maximize(); } }, icon: const Icon(Icons.crop_square, size: 16)),
        IconButton( onPressed: () => unawaited(windowManager.close()), icon: const Icon(Icons.close, size: 18)),
        const SizedBox(width: 6),
      ])),
      Expanded(child: child),
    ]),
  );
}

const appVersion = String.fromEnvironment('SERVERBOX_VERSION', defaultValue: '0.2.1');
bool _healthAcknowledged = false;
Future<void> acknowledgeHealthyStartup() async {
  if (_healthAcknowledged || !Platform.isWindows ||
      Platform.environment['SERVERBOX_LAUNCHER'] != '1') return;
  final marker = Platform.environment['SERVERBOX_HEALTH_FILE'];
  if (marker == null || marker.isEmpty) return;
  try {
    await File(marker).writeAsString(appVersion, flush: true);
    _healthAcknowledged = true;
  } catch (_) {
    // No acknowledgement means the launcher keeps its previous known-good version.
  }
}

const accent = Color(0xff54b9ff);
const green = Color(0xff38d4a5);
class ServerBox extends StatefulWidget {
  const ServerBox({super.key});
  @override
  State<ServerBox> createState() => _ServerBoxState();
}
class _ServerBoxState extends State<ServerBox> {
  bool dark = true;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SERVERBOX', debugShowCheckedModeBanner: false,
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xff1677b9), scaffoldBackgroundColor: const Color(0xfff4f7fb), fontFamily: 'Segoe UI', cardTheme: CardThemeData(color: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)))),
    darkTheme: ThemeData(useMaterial3: true, brightness: Brightness.dark,
      colorSchemeSeed: accent, scaffoldBackgroundColor: const Color(0xff10151f), fontFamily: 'Segoe UI', cardTheme: CardThemeData(color: const Color(0xff182230), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)))),
    builder: (context, child) => Platform.isWindows ? WindowChrome(child: child!) : child!,
    home: Dashboard(dark: dark, toggleTheme: () => setState(() => dark = !dark)),
  );
}

class Dashboard extends StatefulWidget {
  const Dashboard({super.key, required this.dark, required this.toggleTheme});
  final bool dark;
  final VoidCallback toggleTheme;
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  List<Server> servers = [];
  Timer? timer;
  bool loading = true, refreshing = false;
  String? error;
  String search = '';
  bool onlineOnly = false;
  String group = '';

  @override
  void initState() {
    super.initState();
    unawaited(load());
    timer = Timer.periodic(const Duration(seconds: 8), (_) => unawaited(refresh()));
  }
  Future<void> load() async {
    try { servers = await Vault.load(); } catch (_) { error = 'Could not read the local credential store.'; }
    if (!mounted) return;
    setState(() => loading = false);
    if (error == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(acknowledgeHealthyStartup());
      });
    }
    await refresh();
  }
  @override
  void dispose() {
    timer?.cancel();
    for (final server in servers) { server.dispose(); }
    super.dispose();
  }
  Future<bool> verify(Server s, String key) async {
    final saved = await Vault.pin(s);
    if (saved != null) {
      if (saved != key && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('SSH host key changed for ${s.name}. Connection rejected.')));
      }
      return saved == key;
    }
    if (!mounted) return false;
    final accepted = await showDialog<bool>(context: context, barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Verify SSH host key'),
        content: SelectableText('Server: ${s.host}:${s.port}\n\n$key\n\nCompare this fingerprint with a trusted source before accepting.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Reject')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Trust this key')),
        ],
      ));
    if (accepted == true) { await Vault.setPin(s, key); return true; }
    return false;
  }
  Future<void> refresh() async {
    if (refreshing || loading || !mounted) return;
    setState(() => refreshing = true);
    try {
      final snapshot = List<Server>.of(servers);
      // Established connections can refresh in bounded parallel batches.
      final connected = snapshot.where((s) => s.sample != null).toList();
      for (var i = 0; i < connected.length; i += 8) {
        await Future.wait(connected.skip(i).take(8).map((s) => s.poll((key) => verify(s, key))));
        if (mounted) setState(() {});
      }
      // First-time trust prompts are serialized.
      for (final server in snapshot.where((s) => !connected.contains(s))) {
        if (!mounted || !servers.contains(server)) continue;
        await server.poll((key) => verify(server, key));
        if (mounted) setState(() {});
      }
    } finally {
      if (mounted) setState(() => refreshing = false);
    }
  }

  Future<void> addServer() async {
    final result = await showDialog<Server>(context: context, builder: (_) => const AddServerDialog());
    if (result == null || !mounted) return;
    try {
      final updated = [...servers, result];
      await Vault.save(updated);
      if (!mounted) return;
      setState(() => servers = updated);
      await refresh();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not save server securely.')));
    }
  }

  Future<void> edit(Server s) async {
    if (refreshing || s.busy) return;
    final updated = await showDialog<Server>(context: context, builder: (_) => AddServerDialog(existing: s));
    if (updated == null || !mounted || refreshing) return;
    try {
      final next = servers.map((item) => item == s ? updated : item).toList();
      await Vault.save(next);
      s.dispose();
      if (mounted) setState(() { servers = next; group = ''; });
      await refresh();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not update profile securely.')));
    }
  }

  Future<void> remove(Server s) async {
    if (s.busy || refreshing) return;
    final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('Remove ${s.name}?'), content: const Text('Only the local saved profile will be removed.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove'))]));
    if (yes != true || !mounted) return;
    try {
      final next = servers.where((e) => e != s).toList();
      await Vault.save(next);
      s.dispose();
      if (mounted) setState(() { servers = next; group = ''; });
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not remove profile.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = servers.where((s) => (!onlineOnly || s.sample != null) && (group.isEmpty || s.group == group) &&
      '${s.name} ${s.host} ${s.group}'.toLowerCase().contains(search.toLowerCase())).toList();
    final groups = servers.map((s) => s.group).where((g) => g.isNotEmpty).toSet().toList()..sort();
    final online = servers.where((s) => s.sample != null).length;
    final failed = servers.where((s) => s.error != null).length;
    final alerts = servers.where((s) => (s.cpu ?? 0) >= 90 || (s.sample?.ram ?? 0) >= 90 || (s.sample?.disk ?? 0) >= 90).length;
    return Scaffold(body: Row(children: [
      Container(width: 222, decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface,
        border: Border(right: BorderSide(color: Theme.of(context).dividerColor.withAlpha(55)))),
        padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SizedBox(height: 10),
          const Row(children: [Icon(Icons.dns_rounded, color: accent, size: 30), SizedBox(width: 10),
            Text('SERVERBOX', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: 1))]),
          const SizedBox(height: 42),
          const Text('WORKSPACE', style: TextStyle(fontSize: 11, letterSpacing: 1.5, color: Colors.grey)),
          const SizedBox(height: 12),
          ListTile(selected: !onlineOnly, leading: const Icon(Icons.space_dashboard_outlined), title: const Text('Overview'),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)), onTap: () => setState(() => onlineOnly = false)),
          ListTile(selected: onlineOnly, leading: const Icon(Icons.check_circle_outline), title: const Text('Online servers'),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)), onTap: () => setState(() => onlineOnly = true)),
          const SizedBox(height: 8),
          ListTile(leading: const Icon(Icons.terminal), title: const Text('Batch scripts'),
            onTap: servers.isEmpty ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => BatchWorkspace(servers: List.of(servers))))),
          const Spacer(),
          ListTile(leading: Icon(widget.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            title: Text(widget.dark ? 'Light theme' : 'Dark theme'), onTap: widget.toggleTheme),
          const Padding(padding: EdgeInsets.all(12), child: Text('v$appVersion', style: TextStyle(fontSize: 11, color: Colors.grey))),
        ])),
      Expanded(child: Padding(padding: const EdgeInsets.all(28), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Infrastructure', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w700)),
            SizedBox(height: 5), Text('Your servers, in one place.', style: TextStyle(color: Colors.grey)),
          ])),
          IconButton(tooltip: 'Refresh', onPressed: refreshing ? null : () => unawaited(refresh()), icon: const Icon(Icons.refresh)),
          const SizedBox(width: 8),
          FilledButton.icon(onPressed: loading || error != null ? null : addServer, icon: const Icon(Icons.add), label: const Text('Add server')),
        ]),
        const SizedBox(height: 26),
        Row(children: [
          Expanded(child: summary('Total servers', servers.length, Icons.dns_outlined, accent)),
          const SizedBox(width: 14), Expanded(child: summary('Online', online, Icons.check_circle_outline, green)),
          const SizedBox(width: 14), Expanded(child: summary('Unreachable', failed, Icons.error_outline, Colors.orangeAccent)),
        ]),
        if (alerts > 0) Padding(padding: const EdgeInsets.only(top: 12), child: Row(children: [const Icon(Icons.warning_amber_rounded, color: Colors.orangeAccent), const SizedBox(width: 8), Text('$alerts server(s) above 90% CPU, memory or disk')])),
        const SizedBox(height: 25),
        Row(children: [
          Expanded(child: TextField(onChanged: (v) => setState(() => search = v),
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: 'Search servers',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))))),
          const SizedBox(width: 12),
          DropdownButton<String>(value: group, onChanged: (v) => setState(() => group = v ?? ''),
            items: [const DropdownMenuItem(value: '', child: Text('All groups')),
              for (final g in groups) DropdownMenuItem(value: g, child: Text(g))]),
          const SizedBox(width: 20),
          Text(refreshing ? 'Refreshing…' : 'Auto-refresh · 8s', style: const TextStyle(color: Colors.grey)),
        ]),
        const SizedBox(height: 18),
        Expanded(child: loading ? const Center(child: CircularProgressIndicator()) :
          error != null ? Center(child: Text(error!)) :
          visible.isEmpty ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.dns_outlined, size: 64, color: accent), const SizedBox(height: 18),
            Text(servers.isEmpty ? 'Connect your first server' : 'No matching servers', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(servers.isEmpty ? 'Live Linux metrics over SSH. No agent required.' : 'Try another search or filter.'),
            if (servers.isEmpty) ...[const SizedBox(height: 18), OutlinedButton(onPressed: addServer, child: const Text('Add a server'))],
          ])) :
          LayoutBuilder(builder: (context, constraints) => GridView.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: constraints.maxWidth >= 1100 ? 3 : constraints.maxWidth >= 640 ? 2 : 1,
              crossAxisSpacing: 14, mainAxisSpacing: 14, mainAxisExtent: 310),
            itemCount: visible.length,
            itemBuilder: (_, i) => ServerCard(server: visible[i], onOpen: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ServerDetails(server: visible[i]))), onEdit: refreshing ? null : () => edit(visible[i]), onRemove: refreshing ? null : () => remove(visible[i])),
          ))),
      ]))),
    ]));
  }

  Widget summary(String label, int value, IconData icon, Color color) => Card(
    elevation: 0, child: Padding(padding: const EdgeInsets.all(20), child: Row(children: [
      Icon(icon, color: color, size: 30), const SizedBox(width: 14),
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: Colors.grey)),
        Text('$value', style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700)),
      ]),
    ])));
}

class ServerCard extends StatelessWidget {
  const ServerCard({super.key, required this.server, this.onRemove, this.onOpen, this.onEdit});
  final Server server;
  final VoidCallback? onRemove, onOpen, onEdit;
  String rate(double? v) => v == null ? '—' : v >= 1048576 ? '${(v / 1048576).toStringAsFixed(1)} MiB/s' : '${(v / 1024).toStringAsFixed(1)} KiB/s';
  @override
  Widget build(BuildContext context) {
    final s = server, m = server.sample;
    final state = m != null ? 'Online' : s.error != null ? 'Unreachable' : 'Connecting';
    return Card(elevation: 0, clipBehavior: Clip.antiAlias, child: InkWell(onTap: onOpen, child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Icon(Icons.dns_rounded, color: accent), const SizedBox(width: 10),
        Expanded(child: Text(s.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
        Text(state, style: TextStyle(fontSize: 11, color: m != null ? green : Colors.orangeAccent)),
        PopupMenuButton<String>(enabled: onRemove != null || onEdit != null, onSelected: (v) { if (v == 'edit') onEdit?.call(); if (v == 'remove') onRemove?.call(); }, itemBuilder: (_) => [if (onEdit != null) const PopupMenuItem(value: 'edit', child: Text('Edit profile')), if (onRemove != null) const PopupMenuItem(value: 'remove', child: Text('Remove profile'))]),
      ]),
      Text('${s.user}@${s.host}:${s.port}${s.group.isEmpty ? '' : ' • ${s.group}'}', overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.grey, fontSize: 12)),
      const SizedBox(height: 16),
      metric('CPU', s.cpu, accent), const SizedBox(height: 10),
      metric('Memory', m?.ram, green), const SizedBox(height: 10),
      metric('Disk /', m?.disk, Colors.purpleAccent),
      const Spacer(),
      if (s.error != null) Text(s.error!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.orangeAccent, fontSize: 11)),
      SizedBox(height: 32, width: double.infinity, child: CustomPaint(painter: Sparkline(s.history.toList()))),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: Text('↓ ${rate(m?.rate(s.previous, false))}', style: const TextStyle(fontSize: 12))),
        Expanded(child: Text('↑ ${rate(m?.rate(s.previous, true))}', style: const TextStyle(fontSize: 12))),
      ]),
    ]))));
  }
  Widget metric(String name, double? value, Color color) => Column(children: [
    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Text(name, style: const TextStyle(fontSize: 12)), Text(value == null ? '—' : '${value.toStringAsFixed(1)}%', style: const TextStyle(fontSize: 12)),
    ]),
    const SizedBox(height: 5),
    LinearProgressIndicator(value: (value ?? 0) / 100, color: color, backgroundColor: color.withAlpha(28), borderRadius: BorderRadius.circular(6), minHeight: 5),
  ]);
}
class Sparkline extends CustomPainter {
  Sparkline(this.values);
  final List<double> values;
  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final line = Path();
    for (var i = 0; i < values.length; i++) {
      final x = i * size.width / (values.length - 1), y = size.height * (1 - values[i] / 100);
      if (i == 0) { line.moveTo(x, y); } else { line.lineTo(x, y); }
    }
    canvas.drawPath(line, Paint()..color = accent..style = PaintingStyle.stroke..strokeWidth = 2..strokeCap = StrokeCap.round);
  }
  @override
  bool shouldRepaint(covariant Sparkline oldDelegate) => true;
}

class AddServerDialog extends StatefulWidget {
  const AddServerDialog({super.key, this.existing});
  final Server? existing;
  @override
  State<AddServerDialog> createState() => _AddServerDialogState();
}
class _AddServerDialogState extends State<AddServerDialog> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(), host = TextEditingController(), port = TextEditingController(text: '22'),
    user = TextEditingController(text: 'root'), password = TextEditingController(), group = TextEditingController(), key = TextEditingController(), passphrase = TextEditingController();
  bool keyAuth = false;
  @override
  void initState() { super.initState(); final s = widget.existing; if (s != null) { name.text = s.name; host.text = s.host; port.text = s.port.toString(); user.text = s.user; password.text = s.password; group.text = s.group; key.text = s.privateKey; passphrase.text = s.passphrase; keyAuth = s.privateKey.isNotEmpty; } }
  @override
  void dispose() {
    for (final c in [name, host, port, user, password, group, key, passphrase]) { c.dispose(); }
    super.dispose();
  }
  Widget field(String label, TextEditingController c, {bool secret = false, String? Function(String?)? validate}) =>
    Padding(padding: const EdgeInsets.only(bottom: 12), child: TextFormField(controller: c, obscureText: secret,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      validator: validate ?? (v) => v == null || v.trim().isEmpty ? 'Required' : null));
  @override
  Widget build(BuildContext context) => AlertDialog(title: const Text('Connect a server'),
    content: SizedBox(width: 410, child: Form(key: form, child: SingleChildScrollView(child: Column(children: [
      field('Display name', name), field('Host / IP address', host),
      field('SSH port', port, validate: (v) { final n = int.tryParse(v ?? ''); return n == null || n < 1 || n > 65535 ? 'Invalid port' : null; }),
      field('Username', user),
      field('Group (optional)', group, validate: (_) => null),
      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('SSH private key authentication'), value: keyAuth, onChanged: (v) => setState(() => keyAuth = v)),
      if (keyAuth) ...[
        TextFormField(controller: key, minLines: 4, maxLines: 6, decoration: const InputDecoration(labelText: 'Private key (PEM / OpenSSH)', border: OutlineInputBorder()), validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null),
        const SizedBox(height: 12), field('Key passphrase (optional)', passphrase, secret: true, validate: (_) => null),
      ] else field('Password', password, secret: true),
      const Text('Credentials are stored locally using Windows secure storage.', style: TextStyle(fontSize: 12, color: Colors.grey)),
    ])))),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () {
        if (!form.currentState!.validate()) return;
        Navigator.pop(context, Server(id: widget.existing?.id ?? DateTime.now().microsecondsSinceEpoch.toString(), name: name.text.trim(),
          host: host.text.trim(), port: int.parse(port.text), user: user.text.trim(), password: keyAuth ? '' : password.text, group: group.text.trim(), privateKey: keyAuth ? key.text.trim() : '', passphrase: keyAuth ? passphrase.text : ''));
      }, child: const Text('Save & connect'))]);
}
