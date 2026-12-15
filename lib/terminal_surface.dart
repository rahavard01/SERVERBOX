import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

/// Both states occupy the same space inside the terminal's clip, above
/// the mobile tools. The PTY accepts input as soon as it is ready.
class TerminalSurface extends StatelessWidget {
  const TerminalSurface({
    super.key,
    required this.ready,
    required this.colored,
    required this.status,
    required this.child,
  });

  final bool ready, colored;
  final Widget? status;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final background =
        (colored ? TerminalThemes.defaultTheme : TerminalThemes.whiteOnBlack)
            .background;
    final animate = ready && !MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: ready ? 1 : 0),
      duration: animate ? const Duration(milliseconds: 520) : Duration.zero,
      curve: const Interval(.55, 1, curve: Curves.easeOut),
      child: ready ? child : null,
      builder: (context, progress, terminal) => Stack(
        fit: StackFit.expand,
        children: [
          if (terminal != null) terminal,
          if (!ready || progress < 1)
            IgnorePointer(
              ignoring: ready,
              child: Opacity(
                opacity: ready ? 1 - progress : 1,
                child: Material(color: background, child: status),
              ),
            ),
        ],
      ),
    );
  }
}
