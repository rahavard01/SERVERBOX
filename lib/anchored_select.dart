import 'package:flutter/material.dart';

class SelectOption<T> {
  const SelectOption(this.value, this.label, {this.icon, this.enabled = true});
  final T value;
  final String label;
  final IconData? icon;
  final bool enabled;
}

class AnchoredSelect<T> extends StatefulWidget {
  const AnchoredSelect({
    super.key,
    required this.label,
    required this.options,
    required this.onSelected,
    this.width = 210,
    this.icon,
    this.compact=false,
  });
  final String label;
  final List<SelectOption<T>> options;
  final ValueChanged<T> onSelected;
  final double width;
  final IconData? icon;
  final bool compact;
  @override
  State<AnchoredSelect<T>> createState() => _AnchoredSelectState<T>();
}

class _AnchoredSelectState<T> extends State<AnchoredSelect<T>> {
  final controller = MenuController();
  bool opened = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surface = dark ? const Color(0xff182230) : Colors.white;
    final border = dark ? const Color(0xff3b5068) : const Color(0xffc7d5e4);
    final radius = BorderRadius.circular(12);
    final selectedColor = dark ? const Color(0xff8acbff) : const Color(0xff1268a8);
    final hasIcons = widget.options.any((option) => option.icon != null && option.icon != Icons.check);
    final hover = selectedColor.withAlpha(dark ? 18 : 13);

    return MenuAnchor(
      controller: controller,
      clipBehavior: Clip.antiAlias,
      alignmentOffset: const Offset(0, 4),
      onOpen: () => setState(() => opened = true),
      onClose: () { if (mounted) setState(() => opened = false); },
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomStart,
        backgroundColor: WidgetStatePropertyAll(surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: WidgetStatePropertyAll(dark ? Colors.black54 : const Color(0x33536c88)),
        elevation: const WidgetStatePropertyAll(6),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        minimumSize: WidgetStatePropertyAll(Size(widget.width, 0)),
        maximumSize: WidgetStatePropertyAll(Size(widget.width, 300)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: border))),
      ),
      menuChildren: [
        if (widget.options.isEmpty)
          const Padding(padding: EdgeInsets.all(12), child: Text('No options available')),
        for (final option in widget.options)
          SizedBox(
            width: widget.width,
            height: 48,
            child: MenuItemButton(
              onPressed: option.enabled ? () => widget.onSelected(option.value) : null,
              style: ButtonStyle(
                alignment: Alignment.centerLeft,
                minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
                shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
                padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
                backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
                overlayColor: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.pressed) ? selectedColor.withAlpha(30) :
                  states.contains(WidgetState.hovered) || states.contains(WidgetState.focused) ? hover : Colors.transparent),
                foregroundColor: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.disabled) ? scheme.onSurface.withAlpha(100) :
                  option.icon == Icons.check ? selectedColor : scheme.onSurface),
                textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
              ),
              child: Row(children: [
                if (hasIcons) ...[
                  SizedBox(width: 19, child: Icon(option.icon == Icons.check ? widget.icon : option.icon, size: 16)),
                  const SizedBox(width: 8),
                ],
                Expanded(child: widget.compact?Tooltip(message:option.label,child:Text(option.label,maxLines:2,overflow:TextOverflow.clip)):Text(option.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                const SizedBox(width: 8),
                SizedBox(width: 16, child: option.icon == Icons.check ? Icon(Icons.check_rounded, size: 16, color: selectedColor) : null),
              ]),
            ),
          ),
      ],
      builder: (context, menu, child) => SizedBox(
        width: widget.width,
        height: 42,
        child: Material(
          color: surface,
          shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: opened ? Color.lerp(border, selectedColor, .45)! : border)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: radius,
            hoverColor: hover,
            focusColor: hover,
            splashColor: selectedColor.withAlpha(20),
            highlightColor: Colors.transparent,
            onTap: () => menu.isOpen ? menu.close() : menu.open(),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: widget.compact?8:12),
              child: Row(children: [
                if (widget.icon != null) ...[
                  Icon(widget.icon, size: widget.compact?16:18, color: scheme.primary),
                  SizedBox(width: widget.compact?5:8),
                ],
                Expanded(child: widget.compact?Tooltip(message:widget.label,child:FittedBox(alignment:Alignment.centerLeft,fit:BoxFit.scaleDown,child:Text(widget.label,maxLines:1,style:const TextStyle(fontWeight:FontWeight.w500,fontSize:13)))):Text(widget.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13))),
                SizedBox(width: widget.compact?3:5),
                Icon(opened ? Icons.expand_less : Icons.expand_more, size: 19, color: scheme.onSurfaceVariant),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
