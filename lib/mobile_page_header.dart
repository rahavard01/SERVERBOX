import 'package:flutter/material.dart';

class MobilePageHeader extends StatelessWidget {
  const MobilePageHeader({super.key,required this.title,required this.onBack});
  final String title;
  final VoidCallback? onBack;
  @override
  Widget build(BuildContext context)=>Row(children:[
    IconButton(tooltip:'Back',onPressed:onBack,icon:const Icon(Icons.arrow_back)),
    const SizedBox(width:4),
    Expanded(child:Text(title,style:const TextStyle(fontSize:28,fontWeight:FontWeight.w700),maxLines:2,overflow:TextOverflow.ellipsis)),
  ]);
}
