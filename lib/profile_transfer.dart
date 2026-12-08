import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:developer' as developer;
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'server.dart';
import 'settings_section.dart';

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

// Create the isolate closure in a top-level function. It can only capture
// serializable payloads, never widget State, native handles or SSH clients.
Future<Uint8List> encryptBackupInWorker(List<Map<String,dynamic>> profiles,String password)=>
  Isolate.run(()=>encryptProfiles(profiles,password));

Future<List<Map<String,dynamic>>> decryptBackupInWorker(Uint8List bytes,String password)=>
  Isolate.run(()=>decryptProfiles(bytes,password));

const profileBackupName='SERVERBOX-profiles.sbx';

Future<void> writeEncryptedBackup(String path,Uint8List bytes)async{
  final file=File(path);
  await file.writeAsBytes(bytes,flush:true);
}

Future<Uint8List> readEncryptedBackup(String path)async{
  final file=File(path);
  if(await file.length()>backupLimit)throw const FormatException('Backup is too large');
  final bytes=await file.readAsBytes();
  if(bytes.length>backupLimit)throw const FormatException('Backup is too large');
  return bytes;
}

enum TransferResult { success, failure, cancelled }

class TransferMessage extends StatelessWidget {
  const TransferMessage({super.key,required this.message,required this.result});
  final String message;
  final TransferResult result;
  @override
  Widget build(BuildContext context){
    final dark=Theme.of(context).brightness==Brightness.dark;
    final color=switch(result){
      TransferResult.success=>dark?const Color(0xff55d6a5):const Color(0xff16865d),
      TransferResult.failure=>dark?const Color(0xfff08080):const Color(0xffc84f55),
      TransferResult.cancelled=>Theme.of(context).colorScheme.onSurfaceVariant,
    };
    final icon=switch(result){
      TransferResult.success=>Icons.check_circle_outline,
      TransferResult.failure=>Icons.error_outline,
      TransferResult.cancelled=>Icons.info_outline,
    };
    return Padding(padding:const EdgeInsets.only(top:12),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Icon(icon,size:18,color:color),const SizedBox(width:8),
      Expanded(child:Text(message,style:TextStyle(color:color,fontSize:13))),
    ]));
  }
}

class ProfileTransfer extends StatefulWidget {
  const ProfileTransfer({super.key,required this.servers,required this.onImport,this.chooseDestination,this.mobile=false});
  final List<Server> servers;
  final Future<int> Function(List<Server>) onImport;
  final Future<String?> Function()? chooseDestination;
  final bool mobile;
  bool get hasProfiles=>servers.isNotEmpty;
  @override
  State<ProfileTransfer> createState()=>_ProfileTransferState();
}
class _ProfileTransferState extends State<ProfileTransfer>{
  bool busy=false;
  String message='';
  String progress='';
  TransferResult result=TransferResult.cancelled;
  void report(TransferResult status,String text){if(mounted)setState((){result=status;message=text;});}
  void stage(String value){if(mounted)setState(()=>progress=value);}
  void logFailure(String step,Object error){developer.log('Profile transfer failed at '+step+' ('+error.runtimeType.toString()+')',name:'SERVERBOX.profile_transfer');}
  Future<String?> password(bool exporting)async{
    final ctrl=TextEditingController(),confirm=TextEditingController();
    final form=GlobalKey<FormState>();
    try{
      final route=DialogRoute<String>(context:context,builder:(ctx)=>AlertDialog(scrollable:true,title:Text(exporting?'Encrypt profiles':'Unlock backup'),content:Form(key:form,child:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('Use a separate strong password. It is not stored or recoverable.'),
      TextFormField(controller:ctrl,obscureText:true,decoration:const InputDecoration(labelText:'Backup password'),validator:(v)=>v==null||v.length<10?'Use at least 10 characters':null),
      if(exporting)TextFormField(controller:confirm,obscureText:true,decoration:const InputDecoration(labelText:'Confirm password'),validator:(v)=>v!=ctrl.text?'Passwords differ':null),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(ctx,ctrl.text);},child:Text(exporting?'Encrypt':'Unlock'))]));
      final value=await Navigator.of(context,rootNavigator:true).push(route);
      await route.completed;
      return value;
    }
    finally{ctrl.dispose();confirm.dispose();}
  }
  Future<void> exportBackup()async{
    if(busy)return;
    setState((){busy=true;message='';progress='';});
    String step='password';
    try{
      final pass=await password(true);if(!mounted)return;
      if(pass==null){report(TransferResult.cancelled,'Export cancelled.');return;}
      String? path;
      if(!Platform.isAndroid){
        step='destination';
        path=await (widget.chooseDestination?.call()??FilePicker.platform.saveFile(dialogTitle:'Save encrypted profiles',fileName:profileBackupName,type:FileType.custom,allowedExtensions:['sbx'],lockParentWindow:true));
        if(!mounted)return;
        if(path==null){report(TransferResult.cancelled,'Save cancelled.');return;}
      }
      step='encryption';stage('Encrypting profiles…');
      final rows=widget.servers.map((s)=>s.toJson()).toList();
      final bytes=await encryptBackupInWorker(rows,pass);
      if(!mounted)return;
      step='save';stage('Saving encrypted backup…');
      if(Platform.isAndroid){
        final dir=await Directory.systemTemp.createTemp('serverbox-export-');
        try{
          final file=await File('${dir.path}/backup').writeAsBytes(bytes,flush:true);
          final ok=await const MethodChannel('com.serverbox.serverbox/files').invokeMethod<bool>('save',{'path':file.path,'name':profileBackupName});
          if(ok!=true){report(TransferResult.cancelled,'Save cancelled.');return;}
        }finally{try{await dir.delete(recursive:true);}catch(_){}}
      }else{
        await writeEncryptedBackup(path!,bytes);
      }
      report(TransferResult.success,'Encrypted backup saved.');
    }catch(e){
      logFailure(step,e);
      report(TransferResult.failure,switch(step){
        'destination'=>'Could not open the save dialog.',
        'encryption'=>'Could not encrypt profiles.',
        'save'=>'Could not save the encrypted backup.',
        _=>'Could not export profiles.',
      });
    }finally{if(mounted)setState((){busy=false;progress='';});}
  }
  Future<void> importBackup()async{
    if(busy)return;
    setState((){busy=true;message='';progress='';});
    String step='selection';
    try{
      final picked=await FilePicker.platform.pickFiles();
      if(!mounted)return;
      final path=picked?.files.single.path;
      if(path==null){report(TransferResult.cancelled,'Import cancelled.');return;}
      step='password';
      final pass=await password(false);if(!mounted)return;
      if(pass==null){report(TransferResult.cancelled,'Import cancelled.');return;}
      step='read';stage('Reading encrypted backup…');
      final bytes=await readEncryptedBackup(path);
      step='decryption';stage('Decrypting profiles…');
      final rows=await decryptBackupInWorker(bytes,pass);
      if(!mounted)return;
      step='import';stage('Importing profiles…');
      final imported=await widget.onImport(rows.map(Server.fromJson).toList());
      report(TransferResult.success,'$imported profiles imported.');
    }catch(e){
      logFailure(step,e);
      report(TransferResult.failure,switch(step){
        'selection'=>'Could not open the file picker.',
        'read'=>'Could not read the backup file.',
        'decryption'=>'Invalid backup or password.',
        'import'=>'Could not save imported profiles.',
        _=>'Could not import profiles.',
      });
    }finally{if(mounted)setState((){busy=false;progress='';});}
  }
  Widget operationCard(IconData icon,String title,String description,String action,VoidCallback? callback)=>Card(child:Padding(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Align(alignment:Alignment.centerLeft,child:Icon(icon,size:26,color:Theme.of(context).colorScheme.primary)),
    const SizedBox(height:10),
    Text(title,style:const TextStyle(fontSize:18,fontWeight:FontWeight.w700)),
    const SizedBox(height:6),
    Text(description,style:Theme.of(context).textTheme.bodyMedium),
    const SizedBox(height:16),
    OutlinedButton(onPressed:callback,child:Text(action)),
  ])));
  @override
  Widget build(BuildContext context){
    if(widget.mobile)return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      operationCard(Icons.upload_file_outlined,'Export profiles','Create an encrypted backup of your server profiles.','Export',busy||!widget.hasProfiles?null:exportBackup),
      const SizedBox(height:8),
      operationCard(Icons.file_download_outlined,'Import profiles','Restore profiles from an encrypted backup.','Import',busy?null:importBackup),
      Padding(padding:const EdgeInsets.all(16),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Icon(Icons.verified_user_outlined,size:20,color:Theme.of(context).colorScheme.onSurfaceVariant),
        const SizedBox(width:10),
        const Expanded(child:Text('SSH host keys must be verified on the new device.')),
      ])),
      if(busy&&progress.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const LinearProgressIndicator(),const SizedBox(height:6),Text(progress,style:const TextStyle(fontSize:13)),
      ])),
      if(message.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:TransferMessage(message:message,result:result)),
    ]);
    return SettingsSection(title:'Profile transfer',children:[
    Padding(padding:const EdgeInsets.fromLTRB(16,8,16,8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Transfer encrypted server profiles between devices. SSH host keys must be verified on the new device.',style:Theme.of(context).textTheme.bodyLarge),
    const SizedBox(height:16),
    Wrap(spacing:10,runSpacing:8,children:[
      SizedBox(width:104,height:42,child:OutlinedButton(style:OutlinedButton.styleFrom(padding:EdgeInsets.zero,alignment:Alignment.center),onPressed:busy||widget.servers.isEmpty?null:exportBackup,child:const Text('Export',textAlign:TextAlign.center,style:TextStyle(height:1,leadingDistribution:TextLeadingDistribution.even)))),
      SizedBox(width:104,height:42,child:OutlinedButton(style:OutlinedButton.styleFrom(padding:EdgeInsets.zero,alignment:Alignment.center),onPressed:busy?null:importBackup,child:const Text('Import',textAlign:TextAlign.center,style:TextStyle(height:1,leadingDistribution:TextLeadingDistribution.even)))),
    ]),
    if(busy&&progress.isNotEmpty)...[const SizedBox(height:12),const LinearProgressIndicator(),const SizedBox(height:6),Text(progress,style:const TextStyle(fontSize:13))],
    if(message.isNotEmpty)TransferMessage(message:message,result:result),
  ])),]);
  }
}
