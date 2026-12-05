import 'dart:math' as math;
import 'package:flutter/material.dart';

typedef NeonBuilder = Widget Function(BuildContext, Animation<double>?);

class NeonGrid extends StatefulWidget {
  const NeonGrid({super.key, required this.builder});
  final NeonBuilder builder;
  @override
  State<NeonGrid> createState() => _NeonGridState();
}

class _NeonGridState extends State<NeonGrid> with SingleTickerProviderStateMixin {
  late final AnimationController clock = AnimationController(vsync: this, duration: const Duration(seconds: 10));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = !MediaQuery.disableAnimationsOf(context) && TickerMode.of(context);
    if (enabled && !clock.isAnimating) {
      clock.repeat();
    } else if (!enabled && clock.isAnimating) {
      clock.stop();
    }
  }

  @override
  void dispose() { clock.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => widget.builder(context, clock);
}

class NeonFrame extends StatelessWidget {
  const NeonFrame({super.key, required this.child, this.animation});
  final Widget child;
  final Animation<double>? animation;

  @override
  Widget build(BuildContext context) {
    final clock = animation;
    if (clock == null) return child;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(fit: StackFit.passthrough, children: [
      child,
      Positioned.fill(
        child: IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(painter: NeonBorderPainter(clock, dark: dark)),
          ),
        ),
      ),
    ]);
  }
}

class NeonBorderPainter extends CustomPainter {
  NeonBorderPainter(this.animation, {required this.dark}) : super(repaint: animation);
  final Animation<double> animation;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 12 || size.height < 12) return;
    // The Card theme uses the standard four logical pixel margin.
    final rect = (Offset.zero & size).deflate(4.8);
    final frame = RRect.fromRectAndRadius(rect, const Radius.circular(17.2));
    final colors = dark
        ? const [Color(0xff6558d3), Color(0xff39c7ec), Color(0xffa49aff), Color(0xff6558d3)]
        : const [Color(0xff7162cc), Color(0xff159ab7), Color(0xff9283d7), Color(0xff7162cc)];
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..isAntiAlias = true
      ..shader = SweepGradient(
        colors: colors,
        stops: const [0, .35, .65, 1],
        transform: GradientRotation(animation.value * 2 * math.pi),
      ).createShader(rect);
    canvas.drawRRect(frame, paint);
  }

  @override
  bool shouldRepaint(covariant NeonBorderPainter oldDelegate) =>
      oldDelegate.dark != dark || oldDelegate.animation != animation;
}
