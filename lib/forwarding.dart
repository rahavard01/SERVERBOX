import 'dart:async';
import 'dart:io';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'server.dart';

class LocalForward {
  LocalForward(this.client, this.remoteHost, this.remotePort, this.listener) : port = listener.port;
  final SSHClient client;
  final String remoteHost;
  final int remotePort;
  final ServerSocket listener;
  final sockets = <Socket>{};
  final channels = <SSHForwardChannel>{};
  StreamSubscription<Socket>? subscription;
  bool stopped = false;
  int accepted = 0;
  String? lastError;
  final int port;

  static Future<LocalForward> start(SSHClient client, String host, int remote, int local) async {
    final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, local, shared: false);
    final rule = LocalForward(client, host, remote, listener);
    rule.subscription = listener.listen((socket) => unawaited(rule.handle(socket)), onError: (Object e) {
      rule.lastError = e.toString();
      unawaited(rule.stop());
    });
    unawaited(client.done.then((_) => rule.stop(), onError: (Object _) => rule.stop()));
    return rule;
  }
  Future<void> handle(Socket socket) async {
    if (stopped) { socket.destroy(); return; }
    sockets.add(socket);
    SSHForwardChannel? channel;
    try {
      channel = await client.forwardLocal(remoteHost, remotePort).timeout(const Duration(seconds: 12));
      if (stopped) { channel.destroy(); return; }
      channels.add(channel);
      accepted++;
      await Future.wait<void>([
        channel.sink.addStream(socket).then((_) async { await channel!.sink.close(); }),
        socket.addStream(channel.stream).then((_) async { await socket.close(); }),
      ], eagerError: true);
    } catch (e) {
      if (!stopped) lastError = e.toString();
    } finally {
      sockets.remove(socket);
      socket.destroy();
      if (channel != null) { channels.remove(channel); channel.destroy(); }
    }
  }
  Future<void> stop() async {
    if (stopped) return;
    stopped = true;
    for (final socket in sockets.toList()) { socket.destroy(); }
    for (final channel in channels.toList()) { channel.destroy(); }
    await subscription?.cancel();
    await listener.close();
  }
}

class ForwardingWorkspace extends StatefulWidget {
  const ForwardingWorkspace({super.key, required this.server});
  final Server server;
  @override
  State<ForwardingWorkspace> createState() => _ForwardingWorkspaceState();
}
class _ForwardingWorkspaceState extends State<ForwardingWorkspace> {
  final host = TextEditingController(text: '127.0.0.1');
  final remote = TextEditingController(text: '80');
  final local = TextEditingController(text: '8080');
  final rules = <LocalForward>[];
  bool busy = false;
  String message = '';
  Future<void> start() async {
    final r = int.tryParse(remote.text), l = int.tryParse(local.text);
    if (r == null || r < 1 || r > 65535 || l == null || l < 0 || l > 65535 || host.text.trim().isEmpty) {
      setState(() => message = 'Enter a host and valid ports (local 0 selects a free port).');
      return;
    }
    if (busy) return;
    setState(() { busy = true; message = ''; });
    try {
      final rule = await LocalForward.start(widget.server.activeClient, host.text.trim(), r, l);
      if (!mounted) { await rule.stop(); return; }
      setState(() => rules.add(rule));
    } catch(e) { if (mounted) setState(() => message = 'Failed to bind: $e'); }
    finally { if (mounted) setState(() => busy = false); }
  }
  @override
  void dispose() {
    for (final r in rules) { unawaited(r.stop()); }
    host.dispose(); remote.dispose(); local.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Text('Local port forwarding', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700)),
    const SizedBox(height: 8),
    const Text('Access a remote TCP service through SSH. Listeners bind only to 127.0.0.1 and close with this workspace or SSH connection.'),
    const SizedBox(height: 16),
    LayoutBuilder(builder:(context,c){
      final hostField=TextField(controller:host,decoration:InputDecoration(labelText:'Remote host',border:OutlineInputBorder(borderRadius:BorderRadius.circular(18))));
      final remoteField=TextField(controller:remote,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:'Remote port',border:OutlineInputBorder(borderRadius:BorderRadius.circular(18))));
      final localField=TextField(controller:local,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:'Local port',border:OutlineInputBorder(borderRadius:BorderRadius.circular(18))));
      final button=FilledButton.icon(onPressed:busy||widget.server.sample==null?null:start,icon:const Icon(Icons.add),label:const Text('Start'));
      if(c.maxWidth<550)return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[hostField,const SizedBox(height:8),Row(children:[Expanded(child:remoteField),const SizedBox(width:8),Expanded(child:localField)]),const SizedBox(height:8),button]);
      return Row(children:[Expanded(flex:2,child:hostField),const SizedBox(width:8),Expanded(child:remoteField),const SizedBox(width:8),Expanded(child:localField),const SizedBox(width:8),button]);
    }),
    if (message.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(message)),
    const SizedBox(height: 16),
    Expanded(child: ListView(children: [for (final rule in rules) Card(child: ListTile(
      leading: Icon(Icons.swap_horiz, color: rule.stopped ? Colors.grey : Colors.teal),
      title: Text('127.0.0.1:${rule.port} → ${rule.remoteHost}:${rule.remotePort}'),
      subtitle: Text(rule.lastError ?? (rule.stopped ? 'Stopped' : '${rule.accepted} connections accepted')),
      trailing: IconButton(tooltip: 'Stop forwarding', onPressed: rule.stopped ? null : () async { await rule.stop(); if (mounted) setState(() {}); }, icon: const Icon(Icons.stop_circle_outlined)),
    ))])),
  ]);
}
