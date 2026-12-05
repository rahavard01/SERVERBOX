import 'package:flutter/material.dart';

class SelectOption<T> {
  const SelectOption(this.value,this.label,{this.icon,this.enabled=true});
  final T value;
  final String label;
  final IconData? icon;
  final bool enabled;
}

class AnchoredSelect<T> extends StatefulWidget {
  const AnchoredSelect({super.key,required this.label,required this.options,required this.onSelected,this.width=210,this.icon});
  final String label;
  final List<SelectOption<T>> options;
  final ValueChanged<T> onSelected;
  final double width;
  final IconData? icon;
  @override
  State<AnchoredSelect<T>> createState()=>_AnchoredSelectState<T>();
}
class _AnchoredSelectState<T> extends State<AnchoredSelect<T>> {
  final controller=MenuController();
  bool opened=false;
  @override
  Widget build(BuildContext context) {
    final scheme=Theme.of(context).colorScheme;
    final dark=Theme.of(context).brightness==Brightness.dark;
    final surface=dark?const Color(0xff182230):Colors.white;
    final border=dark?const Color(0xff3b5068):const Color(0xffc7d5e4);
    final radius=BorderRadius.circular(13);
    return MenuAnchor(
      controller:controller,alignmentOffset:const Offset(0,5),
      onOpen:()=>setState(()=>opened=true),onClose:(){if(mounted)setState(()=>opened=false);},
      style:MenuStyle(
        alignment:AlignmentDirectional.bottomStart,
        backgroundColor:WidgetStatePropertyAll(surface),
        surfaceTintColor:const WidgetStatePropertyAll(Colors.transparent),
        shadowColor:WidgetStatePropertyAll(dark?Colors.black54:const Color(0x33536c88)),
        elevation:const WidgetStatePropertyAll(8),
        padding:const WidgetStatePropertyAll(EdgeInsets.all(5)),
        minimumSize:WidgetStatePropertyAll(Size(widget.width,0)),
        maximumSize:WidgetStatePropertyAll(Size(widget.width,300)),
        shape:WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius:radius,side:BorderSide(color:border))),
      ),
      menuChildren:[
        if(widget.options.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('No options available')),
        for(final option in widget.options)
          SizedBox(width:widget.width-10,child:MenuItemButton(
            onPressed:option.enabled?()=>widget.onSelected(option.value):null,
            style:ButtonStyle(shape:WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius:BorderRadius.circular(9))),padding:const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal:10,vertical:10))),
            leadingIcon:option.icon==null?null:Icon(option.icon,size:17),
            child:Text(option.label,maxLines:1,overflow:TextOverflow.ellipsis),
          )),
      ],
      builder:(context,menu,child)=>SizedBox(width:widget.width,height:42,child:Material(
        color:surface,shape:RoundedRectangleBorder(borderRadius:radius,side:BorderSide(color:opened?scheme.primary:border)),
        clipBehavior:Clip.antiAlias,
        child:InkWell(borderRadius:radius,onTap:()=>menu.isOpen?menu.close():menu.open(),
          child:Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Row(children:[
            if(widget.icon!=null)...[Icon(widget.icon,size:18,color:scheme.primary),const SizedBox(width:8)],
            Expanded(child:Text(widget.label,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w500))),
            const SizedBox(width:5),Icon(opened?Icons.expand_less:Icons.expand_more,size:19,color:scheme.onSurfaceVariant),
          ])),
        ),
      )),
    );
  }
}
