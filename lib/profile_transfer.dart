import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'server.dart';

const backupLimit=8*1024*1024;
const backupFormat='SERVERBOX-profile-v1';
final _cipher=AesGcm.with256bits();
final _kdf=Pbkdf2(macAlgorithm:Hmac.sha256(),iterations:600000,bits:256);
List<int> _random(int n){final rng=Random.secure();return List.generate(n,(_)=>rng.nextInt(256));}
Future<Uint8List> encryptProfiles(List<Map<String,dynamic>> profiles,String password)async{
  if(password.length<10)throw ArgumentError('Use at least 10 characters.');
  final data=utf8.encode(jsonEncode(profiles));
  if(data.length>backupLimit~/2)throw const FormatException('Backup is too large');
  final salt=_random(16),nonce=_random(12);
  final key=await _kdf.deriveKey(secretKey:SecretKey(utf8.encode(password)),nonce:salt);
  final box=await _cipher.encrypt(data,secretKey:key,nonce:nonce,aad:utf8.encode(backupFormat));
  return Uint8List.fromList(utf8.encode(jsonEncode({'format':backupFormat,'salt':base64Encode(salt),'nonce':base64Encode(nonce),'data':base64Encode(box.cipherText),'tag':base64Encode(box.mac.bytes)})));
}
Future<List<Map<String,dynamic>>> decryptProfiles(Uint8List file,String password)async{
  if(file.length>backupLimit)throw const FormatException('Backup is too large');
  final j=jsonDecode(utf8.decode(file)) as Map<String,dynamic>;
  if(j['format']!=backupFormat)throw const FormatException('Unsupported backup');
  final salt=base64Decode(j['salt'] as String),nonce=base64Decode(j['nonce'] as String),tag=base64Decode(j['tag'] as String);
  if(salt.length!=16||nonce.length!=12||tag.length!=16)throw const FormatException('Invalid backup');
  final key=await _kdf.deriveKey(secretKey:SecretKey(utf8.encode(password)),nonce:salt);
  final data=await _cipher.decrypt(SecretBox(base64Decode(j['data'] as String),nonce:nonce,mac:Mac(tag)),secretKey:key,aad:utf8.encode(backupFormat));
  final rows=jsonDecode(utf8.decode(data)) as List;
  if(rows.length>5000)throw const FormatException('Too many profiles');
  final result=<Map<String,dynamic>>[];
  for(final row in rows){
    final map=Map<String,dynamic>.from(row as Map);
    final server=Server.fromJson(map);
    if(server.id.isEmpty||server.name.isEmpty||server.host.isEmpty||server.user.isEmpty||server.port<1||server.port>65535)throw const FormatException('Invalid profile');
    result.add(server.toJson());
  }
  return result;
}

class ProfileTransfer extends StatefulWidget {
  const ProfileTransfer({super.key,required this.servers,required this.onImport});
  final List<Server> servers;
  final Future<int> Function(List<Server>) onImport;
  @override
  State<ProfileTransfer> createState()=>_ProfileTransferState();
}
class _ProfileTransferState extends State<ProfileTransfer>{
  bool busy=false;
  String message='';
  Future<String?> password(bool exporting)async{
    final ctrl=TextEditingController(),confirm=TextEditingController();
    final form=GlobalKey<FormState>();
    try{return await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:Text(exporting?'Encrypt profiles':'Unlock backup'),content:Form(key:form,child:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('Use a separate strong password. It is not stored or recoverable.'),
      TextFormField(controller:ctrl,obscureText:true,decoration:const InputDecoration(labelText:'Backup password'),validator:(v)=>v==null||v.length<10?'Use at least 10 characters':null),
      if(exporting)TextFormField(controller:confirm,obscureText:true,decoration:const InputDecoration(labelText:'Confirm password'),validator:(v)=>v!=ctrl.text?'Passwords differ':null),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(ctx,ctrl.text);},child:Text(exporting?'Encrypt':'Unlock'))]));}
    finally{ctrl.dispose();confirm.dispose();}
  }
  Future<void> export()async{
    final pass=await password(true);if(pass==null||!mounted)return;
    final rows=widget.servers.map((s)=>s.toJson()).toList();
    setState(()=>busy=true);
    try{
      final bytes=await Isolate.run(()=>encryptProfiles(rows,pass));
      if(!mounted)return;
      const name='SERVERBOX-profiles.sbx';
      if(Platform.isAndroid){
        final dir=await Directory.systemTemp.createTemp('serverbox-export-');
        try{final file=await File('${dir.path}/backup').writeAsBytes(bytes,flush:true);
          final ok=await const MethodChannel('com.serverbox.serverbox/files').invokeMethod<bool>('save',{'path':file.path,'name':name});
          if(mounted)setState(()=>message=ok==true?'Encrypted backup saved.':'Save cancelled.');
        }finally{await dir.delete(recursive:true);}
      }else{
        final path=await FilePicker.platform.saveFile(fileName:name);
        if(path!=null){await File(path).writeAsBytes(bytes,flush:true);if(mounted)setState(()=>message='Encrypted backup saved.');}
      }
    }catch(_){if(mounted)setState(()=>message='Could not export profiles.');}finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> import()async{
    final picked=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['sbx']);
    final path=picked?.files.single.path;if(path==null||!mounted)return;
    final pass=await password(false);if(pass==null||!mounted)return;
    setState(()=>busy=true);
    try{
      final file=File(path);if(await file.length()>backupLimit)throw const FormatException('Too large');
      final bytes=await file.readAsBytes();
      final rows=await Isolate.run(()=>decryptProfiles(bytes,pass));
      if(!mounted)return;
      final imported=await widget.onImport(rows.map(Server.fromJson).toList());
      if(mounted)setState(()=>message='$imported profiles imported. Existing profiles were kept.');
    }catch(_){if(mounted)setState(()=>message='Invalid backup or password. No profiles were changed.');}finally{if(mounted)setState(()=>busy=false);}
  }
  @override
  Widget build(BuildContext context)=>Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('Profile transfer',style:TextStyle(fontSize:18,fontWeight:FontWeight.w700)),
    const Text('Transfer encrypted server profiles between devices. SSH host keys must be verified on the new device.'),
    const SizedBox(height:8),Wrap(spacing:8,children:[OutlinedButton(onPressed:busy||widget.servers.isEmpty?null:export,child:const Text('Export')),OutlinedButton(onPressed:busy?null:import,child:const Text('Import'))]),
    if(busy)const LinearProgressIndicator(),if(message.isNotEmpty)Text(message),
  ])));
}
