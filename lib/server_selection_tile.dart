import 'package:flutter/material.dart';
import 'server.dart';

/// Shared visual language for the SSH session picker and inline batch targets.
/// Availability and selection policy belong to the calling workspace.
class ServerSelectionTile extends StatelessWidget {
  const ServerSelectionTile({super.key,required this.server,required this.onTap,this.selected,this.onChanged});
  final Server server;
  final VoidCallback? onTap;
  final bool? selected;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context){
    final scheme=Theme.of(context).colorScheme;
    final online=server.sample!=null;
    final checked=selected==true;
    return Material(
      color:checked?scheme.primary.withAlpha(22):scheme.surfaceContainerLow,
      shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(13),side:BorderSide(color:checked?scheme.primary:scheme.outlineVariant)),
      clipBehavior:Clip.antiAlias,
      child:ListTile(
        enabled:onTap!=null,onTap:onTap,
        leading:Icon(Icons.dns_outlined,color:online?Colors.teal:Colors.grey),
        title:Text(server.name,style:const TextStyle(fontWeight:FontWeight.w600),maxLines:1,overflow:TextOverflow.ellipsis),
        subtitle:Text(server.host,maxLines:1,overflow:TextOverflow.ellipsis),
        trailing:selected==null?Icon(online?Icons.chevron_right:Icons.cloud_off,size:18):
          Checkbox(value:checked,onChanged:onChanged==null?null:(value)=>onChanged!(value??false)),
      ),
    );
  }
}
