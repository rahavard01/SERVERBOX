import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'server.dart';
import 'terminal.dart';
import 'files.dart';

const _blue = Color(0xff54b9ff);
const _mint = Color(0xff38d4a5);
const _violet = Color(0xffba9aff);

class ServerDetails extends StatefulWidget {
  const ServerDetails({super.key, required this.server});
  final Server server;
  @override
  State<ServerDetails> createState() => _ServerDetailsState();
}
class _ServerDetailsState extends State<ServerDetails> {
  Timer? _timer;
  int selected = 0;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }
  @override
  void dispose() { _timer?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final s = widget.server;
    return Scaffold(
      appBar: AppBar(title: Text(s.name), backgroundColor: Colors.transparent,
        actions: [Padding(padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Center(child: Text(s.sample == null ? 'Disconnected' : '●  Live SSH',
            style: TextStyle(color: s.sample == null ? Colors.orangeAccent : _mint))))]),
      body: Padding(padding: const EdgeInsets.fromLTRB(28, 6, 28, 22),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${s.user}@${s.host}:${s.port}', style: const TextStyle(color: Colors.grey)),
          const SizedBox(height: 20),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (i, item) in ['Overview', 'Terminal', 'Files', 'Commands', 'Processes', 'Services', 'Docker'].indexed)
              ChoiceChip(label: Text(item), selected: selected == i, onSelected: (_) => setState(() => selected = i)),
          ]),
          const SizedBox(height: 20),
          Expanded(child: IndexedStack(index: selected, children: [
            _Overview(server: s),
            TerminalWorkspace(server: s),
            FileWorkspace(server: s),
            _CommandPanel(server: s, title: 'SSH commands', description: 'Non-interactive command execution. Output and exit status are shown below.', custom: true),
            _CommandPanel(server: s, title: 'Processes', description: 'Top processes sorted by CPU usage.', preset: 'ps -eo pid,user,pcpu,pmem,comm --sort=-pcpu | head -n 51'),
            _CommandPanel(server: s, title: 'System services', description: 'Inspect loaded systemd services. No service state is changed.', preset: 'systemctl list-units --type=service --all --no-pager --plain'),
            _CommandPanel(server: s, title: 'Docker containers', description: 'List running and stopped containers. Docker access is required.', preset: 'docker ps -a --no-trunc'),
          ])),
        ])),
    );
  }
}

String bytes(num? v) {
  if (v == null) return '—';
  if (v >= 1073741824) return '${(v / 1073741824).toStringAsFixed(2)} GiB';
  if (v >= 1048576) return '${(v / 1048576).toStringAsFixed(1)} MiB';
  if (v >= 1024) return '${(v / 1024).toStringAsFixed(1)} KiB';
  return '${v.toStringAsFixed(0)} B';
}
String percent(double? v) => v == null ? '—' : '${v.toStringAsFixed(1)}%';
String uptime(double? seconds) {
  if (seconds == null) return '—';
  final d = Duration(seconds: seconds.floor());
  return '${d.inDays}d ${d.inHours % 24}h ${d.inMinutes % 60}m';
}

class _Overview extends StatelessWidget {
  const _Overview({required this.server});
  final Server server;
  @override
  Widget build(BuildContext context) {
    final s = server, m = s.sample;
    final down = m?.rate(s.previous, false), up = m?.rate(s.previous, true);
    return LayoutBuilder(builder: (context, c) {
      final w = (c.maxWidth - (c.maxWidth > 760 ? 16 : 0)) / (c.maxWidth > 760 ? 2 : 1);
      return ListView(children: [
        if (m == null) const Padding(padding: EdgeInsets.only(bottom: 16), child: Text('No current metrics. Check the SSH connection.', style: TextStyle(color: Colors.orangeAccent))),
        Wrap(spacing: 16, runSpacing: 16, children: [
          SizedBox(width: w, child: _MetricCard(label: 'Processor', value: percent(s.cpu), subtitle: 'Load average: ${m?.load.toStringAsFixed(2) ?? '—'}', color: _blue, values: s.history, max: 100)),
          SizedBox(width: w, child: _MetricCard(label: 'Memory', value: percent(m?.ram), subtitle: m == null ? '—' : '${bytes(m.ramTotal - m.ramAvailable)} / ${bytes(m.ramTotal)}', color: _mint, values: s.ramHistory, max: 100)),
          SizedBox(width: w, child: _MetricCard(label: 'Root filesystem', value: percent(m?.disk), subtitle: m == null ? '—' : '${bytes(m.diskUsed)} / ${bytes(m.diskTotal)}', color: _violet, values: s.diskHistory, max: 100)),
          SizedBox(width: w, child: _MetricCard(label: 'Network • receive', value: down == null ? '—' : '${bytes(down)}/s', subtitle: 'Total received: ${bytes(m?.rx)}', color: _blue, values: s.rxHistory)),
          SizedBox(width: w, child: _MetricCard(label: 'Network • transmit', value: up == null ? '—' : '${bytes(up)}/s', subtitle: 'Total sent: ${bytes(m?.tx)}', color: _mint, values: s.txHistory)),
          SizedBox(width: w, child: Card(elevation: 0, child: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('System uptime', style: TextStyle(color: Colors.grey)),
            const SizedBox(height: 12), Text(uptime(m?.uptime), style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12), Text('Last sample: ${m?.at.toLocal().toString().split('.').first ?? '—'}'),
            const SizedBox(height: 24), const Text('Agentless Linux telemetry', style: TextStyle(color: Colors.grey)),
          ])))),
        ]),
      ]);
    });
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.label, required this.value, required this.subtitle, required this.color, required this.values, this.max});
  final String label, value, subtitle;
  final Color color;
  final List<double> values;
  final double? max;
  @override
  Widget build(BuildContext context) => Card(elevation: 0, child: Padding(
    padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8), Text(value, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
      Text(subtitle, style: const TextStyle(color: Colors.grey, fontSize: 12)),
      const SizedBox(height: 16),
      SizedBox(height: 100, width: double.infinity, child: CustomPaint(painter: _Graph(List.of(values), color, max))),
      const SizedBox(height: 6),
      Text(values.length < 2 ? 'Waiting for samples' : 'Latest ${values.length} samples', style: const TextStyle(color: Colors.grey, fontSize: 11)),
    ])));
}

class _Graph extends CustomPainter {
  _Graph(this.values, this.color, this.maximum);
  final List<double> values;
  final Color color;
  final double? maximum;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final grid = Paint()..color = color.withAlpha(24)..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0,y), Offset(size.width,y), grid);
    }
    if (values.length < 2) return;
    final max = maximum ?? values.fold<double>(1, (a,b) => math.max(a,b));
    final line = Path();
    for (var i = 0; i < values.length; i++) {
      final x = i * size.width / (values.length - 1);
      final y = size.height * (1 - (values[i] / max).clamp(0,1).toDouble());
      if (i == 0) { line.moveTo(x,y); } else { line.lineTo(x,y); }
    }
    final fill = Path.from(line)..lineTo(size.width, size.height)..lineTo(0,size.height)..close();
    canvas.drawPath(fill, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [color.withAlpha(64), color.withAlpha(0)]).createShader(Offset.zero & size));
    canvas.drawPath(line, Paint()..color = color..strokeWidth = 2..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round);
  }
  @override
  bool shouldRepaint(covariant _Graph oldDelegate) => true;
}

class _CommandPanel extends StatefulWidget {
  const _CommandPanel({required this.server, required this.title, required this.description, this.preset, this.custom = false});
  final Server server;
  final String title, description;
  final String? preset;
  final bool custom;
  @override
  State<_CommandPanel> createState() => _CommandPanelState();
}
class _CommandPanelState extends State<_CommandPanel> {
  final input = TextEditingController();
  bool busy = false;
  String output = '';
  String status = 'Not run';
  @override
  void dispose() { input.dispose(); super.dispose(); }
  Future<void> run() async {
    final command = widget.preset ?? input.text.trim();
    if (command.isEmpty || busy) return;
    setState(() { busy = true; status = 'Running…'; output = ''; });
    try {
      final result = await widget.server.execute(command);
      if (!mounted) return;
      setState(() {
        final text = result.stdout + (result.stderr.isEmpty ? '' : '\n[stderr]\n${result.stderr}');
        output = text.length > 100000 ? '${text.substring(0,100000)}\n[Display truncated]' : text;
        status = 'Exit code: ${result.exitCode ?? 'not reported'}';
      });
    } catch (e) {
      if (mounted) setState(() { status = 'Command failed'; output = e.toString(); });
    } finally { if (mounted) setState(() => busy = false); }
  }
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(widget.title, style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w700)),
    const SizedBox(height: 8), Text(widget.description, style: const TextStyle(color: Colors.grey)),
    const SizedBox(height: 16),
    if (widget.custom) ...[
      TextField(controller: input, minLines: 1, maxLines: 4, decoration: const InputDecoration(
        labelText: 'Command', hintText: 'uname -a', border: OutlineInputBorder())),
      const SizedBox(height: 12),
    ],
    Row(children: [
      FilledButton.icon(onPressed: busy || widget.server.sample == null ? null : run,
        icon: Icon(widget.custom ? Icons.play_arrow : Icons.refresh), label: Text(widget.custom ? 'Run command' : 'Load / refresh')),
      const SizedBox(width: 16), Text(status),
    ]),
    const SizedBox(height: 16),
    Expanded(child: Container(width: double.infinity, padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xff10151f), borderRadius: BorderRadius.circular(14)),
      child: SingleChildScrollView(child: SelectableText(output.isEmpty ? 'No output yet.' : output,
        style: const TextStyle(color: Color(0xffd5e2ee), fontFamily: 'Consolas', fontSize: 13, height: 1.5))))),
  ]);
}
