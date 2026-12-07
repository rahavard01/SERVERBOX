import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'server.dart';

class FileWorkspace extends StatefulWidget {
  const FileWorkspace({super.key, required this.server, this.active = true});
  final bool active;
  final Server server;
  @override
  State<FileWorkspace> createState() => _FileWorkspaceState();
}
class _FileWorkspaceState extends State<FileWorkspace> {
  final address = TextEditingController(text: '.');
  String path = '.', message = '';
  List<SftpName> entries = [];
  SftpClient? _sftp;
  bool busy = false, initialized = false;
  int? transferred;
  bool attempted = false;
  final selectedFiles=<String>{};
  @override
  void initState() { super.initState(); activatePage(); }
  @override
  void didUpdateWidget(covariant FileWorkspace oldWidget) { super.didUpdateWidget(oldWidget); if (widget.active) activatePage(); }
  void activatePage() {
    if (!widget.active || attempted || widget.server.sample == null) return;
    attempted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && widget.active) unawaited(browse('.')); else attempted = false; });
  }
  String join(String name) => path == '/' ? '/$name' : '$path/$name';

  Future<void> task(Future<void> Function(SftpClient) work) async {
    if (busy || widget.server.sample == null) return;
    setState(() { busy = true; message = ''; transferred = null; });
    try {
      final client = _sftp ?? await widget.server.openFiles();
      if (!mounted) { await client.close(); return; }
      _sftp = client;
      await work(client);
    } catch (e) {
      final client = _sftp; _sftp = null;
      if (client != null) unawaited(client.close().catchError((Object _) {}));
      if (mounted) setState(() => message = 'SFTP error: $e');
    } finally {
      if (mounted) setState(() { busy = false; transferred = null; });
    }
  }
  Future<void> load(SftpClient c, String destination) async {
    final resolved = await c.absolute(destination).timeout(const Duration(seconds: 15));
    final result = await c.listdir(resolved).timeout(const Duration(seconds: 30));
    result.removeWhere((e) => e.filename == '.' || e.filename == '..');
    result.sort((a,b) {
      if (a.attr.isDirectory != b.attr.isDirectory) return a.attr.isDirectory ? -1 : 1;
      return a.filename.toLowerCase().compareTo(b.filename.toLowerCase());
    });
    if (mounted) setState(() { path = resolved; address.text = path; entries = result; initialized = true; selectedFiles.clear(); });
  }
  Future<void> browse(String value) => task((c) => load(c, value));
  void progress(int bytes) {
    if (mounted) setState(() => transferred = bytes);
  }
  Future<String?> askName(String title, {String initial = ''}) async {
    final ctrl = TextEditingController(text: initial);
    final name = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: Text(title), content: TextField(controller: ctrl, autofocus: true, decoration: const InputDecoration(labelText: 'Name')),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Confirm'))]));
    ctrl.dispose();
    if (name == null || name.trim().isEmpty || name == '.' || name == '..' || name.contains('/') || name.contains('\x00')) return null;
    return name;
  }
  Future<bool> confirm(String title, String content) async => await showDialog<bool>(
    context: context, builder: (ctx) => AlertDialog(title: Text(title), content: Text(content),
    actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm'))])) == true;

  Future<void> createFolder() async {
    final name = await askName('New folder');
    if (name == null || !mounted) return;
    await task((c) async { await c.mkdir(join(name)); await load(c,path); });
  }
  Future<void> rename(SftpName item) async {
    final name = await askName('Rename', initial: item.filename);
    if (name == null || name == item.filename || !mounted) return;
    if (entries.any((e) => e.filename == name)) {
      setState(() => message = 'That name already exists.'); return;
    }
    await task((c) async { await c.rename(join(item.filename), join(name)); await load(c,path); });
  }
  Future<void> remove(SftpName item) async {
    if (!await confirm('Delete ${item.filename}?', 'This permanently removes the remote item. Directories must be empty.') || !mounted) return;
    await task((c) async {
      if (item.attr.isDirectory) { await c.rmdir(join(item.filename)); }
      else { await c.remove(join(item.filename)); }
      await load(c,path);
    });
  }
  Future<void> permissions(SftpName item)async{
    if(item.attr.isSymbolicLink)return;
    final mode=item.attr.mode;
    final ctrl=TextEditingController(text:mode==null?'':(mode.value&0xfff).toRadixString(8).padLeft(3,'0'));
    final value=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:Text('Permissions · ${item.filename}'),content:TextField(controller:ctrl,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Octal permissions',hintText:'644 or 755')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,ctrl.text.trim()),child:const Text('Apply'))]));
    ctrl.dispose();
    if(value==null||!mounted)return;
    final n=RegExp(r'^[0-7]{3,4}
    final selection = await FilePicker.platform.pickFiles(allowMultiple:Platform.isAndroid);
    if (selection == null || !mounted) return;
    if(selection.files.any((picked)=>picked.path==null||entries.any((e)=>e.filename==picked.name))){
      setState(()=>message='A selected file is unavailable or its remote name already exists.');return;
    }
    await task((c) async {
      for(final picked in selection.files){
        final remote=await c.open(join(picked.name),mode:SftpFileOpenMode.write|SftpFileOpenMode.create|SftpFileOpenMode.exclusive);
        try{await remote.write(File(picked.path!).openRead().map(Uint8List.fromList),onProgress:progress);}
        finally{await remote.close();}
      }
      await load(c,path);
    });
  }
  Future<void> download(SftpName item) async {
    if(Platform.isAndroid){
      await task((c) async {
        final dir=await Directory.systemTemp.createTemp('serverbox-download-');
        final local=File('${dir.path}/download');
        try{
          final remote=await c.open(join(item.filename));
          final sink=local.openWrite();
          try{await for(final chunk in remote.read(onProgress:progress)){sink.add(chunk);}await sink.flush();}
          finally{await sink.close();await remote.close();}
          if(!mounted)return;
          final saved=await const MethodChannel('com.serverbox.serverbox/files').invokeMethod<bool>('save',{'path':local.path,'name':item.filename});
          if(mounted)setState(()=>message=saved==true?'Download saved.':'Save cancelled.');
        }finally{await dir.delete(recursive:true);}
      });
      return;
    }
    final destination = await FilePicker.platform.saveFile(fileName: item.filename, dialogTitle: 'Download remote file');
    if (destination == null || !mounted) return;
    final local = File(destination);
    if (await local.exists()) {
      if (mounted) setState(() => message = 'Choose a new local filename to avoid overwriting.');
      return;
    }
    await task((c) async {
      final remote = await c.open(join(item.filename));
      final sink = local.openWrite();
      try { await for (final chunk in remote.read(onProgress: progress)) { sink.add(chunk); } await sink.flush(); }
      finally { await sink.close(); await remote.close(); }
      if (mounted) setState(() => message = 'Downloaded to $destination');
    });
  }
  Future<void> editText(SftpName item) async {
    if (!item.attr.isFile || (item.attr.size ?? 1048577) > 1048576) {
      setState(() => message = 'Text editor supports regular files up to 1 MiB.');
      return;
    }
    await task((c) async {
      final file = await c.open(join(item.filename));
      late String original;
      try {
        final data = await file.readBytes(length: 1048577);
        if (data.length > 1048576 || data.contains(0)) throw const FormatException('Not a supported text file');
        original = utf8.decode(data);
      } finally { await file.close(); }
      if (!mounted) return;
      final editor = TextEditingController(text: original);
      final edited = await showDialog<String>(context: context, barrierDismissible: false, builder: (ctx) => AlertDialog(
        title: Text('Edit ${item.filename}'),
        content: SizedBox(width: 760, height: 460, child: TextField(controller: editor, expands: true, minLines: null, maxLines: null,
          style: const TextStyle(fontFamily: 'Consolas', fontSize: 13), decoration: const InputDecoration(border: OutlineInputBorder()),
          textAlignVertical: TextAlignVertical.top)),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, editor.text), child: const Text('Save as new file'))]));
      editor.dispose();
      if (edited == null || !mounted) return;
      final name = await askName('Save edited copy', initial: '${item.filename}.edited');
      if (name == null || !mounted) return;
      final copy = await c.open(join(name), mode: SftpFileOpenMode.write | SftpFileOpenMode.create | SftpFileOpenMode.exclusive);
      try { await copy.writeBytes(Uint8List.fromList(utf8.encode(edited))); }
      finally { await copy.close(); }
      await load(c,path);
      if (mounted) setState(() => message = 'Saved edited copy. Original file preserved.');
    });
  }
  @override
  void dispose() {
    address.dispose();
    final client = _sftp;
    if (client != null) unawaited(client.close().catchError((Object _) {}));
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final enabled = !busy && widget.server.sample != null;
    final compact=MediaQuery.sizeOf(context).width<600;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Icon(Icons.folder_open), const SizedBox(width: 10),
        const Expanded(child: Text('Remote files', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
        if(compact)IconButton(tooltip:'New folder',onPressed:enabled&&initialized?createFolder:null,icon:const Icon(Icons.create_new_folder_outlined))else OutlinedButton.icon(onPressed: enabled && initialized ? createFolder : null, icon: const Icon(Icons.create_new_folder_outlined), label: const Text('Folder')),
        const SizedBox(width: 8),
        if(compact)IconButton.filled(tooltip:'Upload',onPressed:enabled&&initialized?upload:null,icon:const Icon(Icons.upload))else FilledButton.icon(onPressed: enabled && initialized ? upload : null, icon: const Icon(Icons.upload), label: const Text('Upload')),
      ]),
      const SizedBox(height: 16),
      Row(children: [
        IconButton(tooltip: 'Parent directory', onPressed: enabled && initialized ? () => browse(join('..')) : null, icon: const Icon(Icons.arrow_upward)),
        Expanded(child: TextField(controller: address, onSubmitted: enabled ? browse : null, decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(18)), labelText: 'Remote path'))),
        IconButton(tooltip: 'Open path', onPressed: enabled ? () => browse(address.text) : null, icon: const Icon(Icons.arrow_forward)),
        IconButton(tooltip: 'Refresh', onPressed: enabled ? () => browse(path) : null, icon: const Icon(Icons.refresh)),
      ]),
      if(compact&&selectedFiles.isNotEmpty)Row(children:[Expanded(child:Text('${selectedFiles.length} selected')),IconButton(tooltip:'Clear selection',onPressed:()=>setState(()=>selectedFiles.clear()),icon:const Icon(Icons.close)),IconButton(tooltip:'Delete selected',onPressed:enabled?deleteSelected:null,icon:const Icon(Icons.delete_outline))]),
      if (busy) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: LinearProgressIndicator()),
      if (transferred != null) Text('${transferred! ~/ 1024} KiB transferred'),
      if (message.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: SelectableText(message)),
      const SizedBox(height: 12),
      Expanded(child: !initialized ? Center(child: FilledButton.icon(onPressed: enabled ? () => browse('.') : null,
        icon: const Icon(Icons.folder_open), label: const Text('Open remote home directory'))) :
        Card(elevation: 0, child: entries.isEmpty ? const Center(child: Text('Empty folder')) :
          ListView.separated(itemCount: entries.length, separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final e = entries[i], dir = e.attr.isDirectory;
              return ListTile(leading: compact&&selectedFiles.isNotEmpty?Checkbox(value:selectedFiles.contains(e.filename),onChanged:enabled?(v)=>setState((){if(v==true){selectedFiles.add(e.filename);}else{selectedFiles.remove(e.filename);}}):null):Icon(dir ? Icons.folder_rounded : Icons.insert_drive_file_outlined, color: dir ? Colors.amber : null),
                title: Text(e.filename, overflow: TextOverflow.ellipsis),
                subtitle: Text(dir ? 'Directory' : '${e.attr.size ?? 0} bytes'),
                onLongPress:compact&&enabled?()=>setState(()=>selectedFiles.add(e.filename)):null,
                onTap: enabled&&compact&&selectedFiles.isNotEmpty?()=>setState((){if(!selectedFiles.add(e.filename))selectedFiles.remove(e.filename);}):enabled && dir ? () => browse(join(e.filename)) : null,
                trailing: PopupMenuButton<String>(enabled: enabled, onSelected: (action) {
                  if (action == 'rename') { unawaited(rename(e)); }
                  if (action == 'delete') { unawaited(remove(e)); }
                  if (action == 'download') { unawaited(download(e)); }
                  if (action == 'edit') { unawaited(editText(e)); }
                  if (action == 'permissions') { unawaited(permissions(e)); }
                }, itemBuilder: (_) => [
                  if (e.attr.isFile) const PopupMenuItem(value: 'download', child: Text('Download')),
                  if (e.attr.isFile && (e.attr.size ?? 1048577) <= 1048576) const PopupMenuItem(value: 'edit', child: Text('Edit text / save copy')),
                  if(!e.attr.isSymbolicLink)const PopupMenuItem(value:'permissions',child:Text('Permissions')),
                  const PopupMenuItem(value: 'rename', child: Text('Rename')),
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ]));
            }))),
    ]);
  }
}
).hasMatch(value)?int.tryParse(value,radix:8):null;
    if(n==null){setState(()=>message='Enter three or four octal digits.');return;}
    await task((c)async{
      final attrs=await c.stat(join(item.filename),followLink:false);
      if(attrs.isSymbolicLink)throw StateError('Symbolic links are not supported.');
      final current=attrs.mode;
      if(current==null)throw StateError('Current permissions unavailable.');
      await c.setStat(join(item.filename),SftpFileAttrs(mode:SftpFileMode.value((current.value&~0xfff)|n)));
      await load(c,path);
    });
  }
  Future<void> deleteSelected()async{
    final targets=entries.where((e)=>selectedFiles.contains(e.filename)).toList();
    if(targets.isEmpty||!await confirm('Delete ${targets.length} remote items?','This permanently deletes the selected remote files and empty directories.')||!mounted)return;
    await task((c)async{
      int failed=0;
      for(final e in targets){try{if(e.attr.isDirectory){await c.rmdir(join(e.filename));}else{await c.remove(join(e.filename));}}catch(_){failed++;}}
      await load(c,path);if(mounted)setState(()=>message='${targets.length-failed} removed · $failed failed');
    });
  }
  Future<void> upload() async {
    final selection = await FilePicker.platform.pickFiles(allowMultiple:Platform.isAndroid);
    if (selection == null || !mounted) return;
    if(selection.files.any((picked)=>picked.path==null||entries.any((e)=>e.filename==picked.name))){
      setState(()=>message='A selected file is unavailable or its remote name already exists.');return;
    }
    await task((c) async {
      for(final picked in selection.files){
        final remote=await c.open(join(picked.name),mode:SftpFileOpenMode.write|SftpFileOpenMode.create|SftpFileOpenMode.exclusive);
        try{await remote.write(File(picked.path!).openRead().map(Uint8List.fromList),onProgress:progress);}
        finally{await remote.close();}
      }
      await load(c,path);
    });
  }
  Future<void> download(SftpName item) async {
    if(Platform.isAndroid){
      await task((c) async {
        final dir=await Directory.systemTemp.createTemp('serverbox-download-');
        final local=File('${dir.path}/download');
        try{
          final remote=await c.open(join(item.filename));
          final sink=local.openWrite();
          try{await for(final chunk in remote.read(onProgress:progress)){sink.add(chunk);}await sink.flush();}
          finally{await sink.close();await remote.close();}
          if(!mounted)return;
          final saved=await const MethodChannel('com.serverbox.serverbox/files').invokeMethod<bool>('save',{'path':local.path,'name':item.filename});
          if(mounted)setState(()=>message=saved==true?'Download saved.':'Save cancelled.');
        }finally{await dir.delete(recursive:true);}
      });
      return;
    }
    final destination = await FilePicker.platform.saveFile(fileName: item.filename, dialogTitle: 'Download remote file');
    if (destination == null || !mounted) return;
    final local = File(destination);
    if (await local.exists()) {
      if (mounted) setState(() => message = 'Choose a new local filename to avoid overwriting.');
      return;
    }
    await task((c) async {
      final remote = await c.open(join(item.filename));
      final sink = local.openWrite();
      try { await for (final chunk in remote.read(onProgress: progress)) { sink.add(chunk); } await sink.flush(); }
      finally { await sink.close(); await remote.close(); }
      if (mounted) setState(() => message = 'Downloaded to $destination');
    });
  }
  Future<void> editText(SftpName item) async {
    if (!item.attr.isFile || (item.attr.size ?? 1048577) > 1048576) {
      setState(() => message = 'Text editor supports regular files up to 1 MiB.');
      return;
    }
    await task((c) async {
      final file = await c.open(join(item.filename));
      late String original;
      try {
        final data = await file.readBytes(length: 1048577);
        if (data.length > 1048576 || data.contains(0)) throw const FormatException('Not a supported text file');
        original = utf8.decode(data);
      } finally { await file.close(); }
      if (!mounted) return;
      final editor = TextEditingController(text: original);
      final edited = await showDialog<String>(context: context, barrierDismissible: false, builder: (ctx) => AlertDialog(
        title: Text('Edit ${item.filename}'),
        content: SizedBox(width: 760, height: 460, child: TextField(controller: editor, expands: true, minLines: null, maxLines: null,
          style: const TextStyle(fontFamily: 'Consolas', fontSize: 13), decoration: const InputDecoration(border: OutlineInputBorder()),
          textAlignVertical: TextAlignVertical.top)),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, editor.text), child: const Text('Save as new file'))]));
      editor.dispose();
      if (edited == null || !mounted) return;
      final name = await askName('Save edited copy', initial: '${item.filename}.edited');
      if (name == null || !mounted) return;
      final copy = await c.open(join(name), mode: SftpFileOpenMode.write | SftpFileOpenMode.create | SftpFileOpenMode.exclusive);
      try { await copy.writeBytes(Uint8List.fromList(utf8.encode(edited))); }
      finally { await copy.close(); }
      await load(c,path);
      if (mounted) setState(() => message = 'Saved edited copy. Original file preserved.');
    });
  }
  @override
  void dispose() {
    address.dispose();
    final client = _sftp;
    if (client != null) unawaited(client.close().catchError((Object _) {}));
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final enabled = !busy && widget.server.sample != null;
    final compact=MediaQuery.sizeOf(context).width<600;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Icon(Icons.folder_open), const SizedBox(width: 10),
        const Expanded(child: Text('Remote files', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
        if(compact)IconButton(tooltip:'New folder',onPressed:enabled&&initialized?createFolder:null,icon:const Icon(Icons.create_new_folder_outlined))else OutlinedButton.icon(onPressed: enabled && initialized ? createFolder : null, icon: const Icon(Icons.create_new_folder_outlined), label: const Text('Folder')),
        const SizedBox(width: 8),
        if(compact)IconButton.filled(tooltip:'Upload',onPressed:enabled&&initialized?upload:null,icon:const Icon(Icons.upload))else FilledButton.icon(onPressed: enabled && initialized ? upload : null, icon: const Icon(Icons.upload), label: const Text('Upload')),
      ]),
      const SizedBox(height: 16),
      Row(children: [
        IconButton(tooltip: 'Parent directory', onPressed: enabled && initialized ? () => browse(join('..')) : null, icon: const Icon(Icons.arrow_upward)),
        Expanded(child: TextField(controller: address, onSubmitted: enabled ? browse : null, decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(18)), labelText: 'Remote path'))),
        IconButton(tooltip: 'Open path', onPressed: enabled ? () => browse(address.text) : null, icon: const Icon(Icons.arrow_forward)),
        IconButton(tooltip: 'Refresh', onPressed: enabled ? () => browse(path) : null, icon: const Icon(Icons.refresh)),
      ]),
      if (busy) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: LinearProgressIndicator()),
      if (transferred != null) Text('${transferred! ~/ 1024} KiB transferred'),
      if (message.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: SelectableText(message)),
      const SizedBox(height: 12),
      Expanded(child: !initialized ? Center(child: FilledButton.icon(onPressed: enabled ? () => browse('.') : null,
        icon: const Icon(Icons.folder_open), label: const Text('Open remote home directory'))) :
        Card(elevation: 0, child: entries.isEmpty ? const Center(child: Text('Empty folder')) :
          ListView.separated(itemCount: entries.length, separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final e = entries[i], dir = e.attr.isDirectory;
              return ListTile(leading: Icon(dir ? Icons.folder_rounded : Icons.insert_drive_file_outlined, color: dir ? Colors.amber : null),
                title: Text(e.filename, overflow: TextOverflow.ellipsis),
                subtitle: Text(dir ? 'Directory' : '${e.attr.size ?? 0} bytes'),
                onTap: enabled && dir ? () => browse(join(e.filename)) : null,
                trailing: PopupMenuButton<String>(enabled: enabled, onSelected: (action) {
                  if (action == 'rename') { unawaited(rename(e)); }
                  if (action == 'delete') { unawaited(remove(e)); }
                  if (action == 'download') { unawaited(download(e)); }
                  if (action == 'edit') { unawaited(editText(e)); }
                }, itemBuilder: (_) => [
                  if (e.attr.isFile) const PopupMenuItem(value: 'download', child: Text('Download')),
                  if (e.attr.isFile && (e.attr.size ?? 1048577) <= 1048576) const PopupMenuItem(value: 'edit', child: Text('Edit text / save copy')),
                  const PopupMenuItem(value: 'rename', child: Text('Rename')),
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ]));
            }))),
    ]);
  }
}
