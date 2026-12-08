import 'package:flutter/material.dart';

/// Shared card geometry for every Settings section.
class SettingsSection extends StatelessWidget {
  const SettingsSection({super.key,required this.title,required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context)=>Card(child:Padding(
    padding:const EdgeInsets.all(18),
    child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(title,style:const TextStyle(fontSize:18,fontWeight:FontWeight.w700)),
      const SizedBox(height:8),...children,
    ]),
  ));
}
