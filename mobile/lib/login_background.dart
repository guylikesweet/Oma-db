import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Warm, layered entry backdrop: soft light, tactile glass and subtle brand
/// movement replace the old floating-icon wallpaper.
class LoginBackground extends StatefulWidget {
  const LoginBackground({super.key});
  @override State<LoginBackground> createState() => _LoginBackgroundState();
}
class _LoginBackgroundState extends State<LoginBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this, duration: const Duration(seconds: 22))..repeat();
  @override void dispose() { _controller.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value * 6.283185307;
        return Stack(fit: StackFit.expand, children: [
          const DecoratedBox(decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [Color(0xFFF4F7F3), Color(0xFFE6F0E9), Color(0xFFFFF0E7)]))),
          Positioned(left: -110 + 18 * (1 + _sin(t)), top: -135,
            child: _orb(360, const Color(0xFF0B8B61).withValues(alpha: .20))),
          Positioned(right: -130, top: 130 + 20 * (1 + _sin(t + 1)),
            child: _orb(340, const Color(0xFFFC4300).withValues(alpha: .13))),
          Positioned(left: 80, bottom: -210 + 16 * (1 + _sin(t + 2)),
            child: _orb(430, const Color(0xFF0B8B61).withValues(alpha: .12))),
          Positioned.fill(child: CustomPaint(painter: _TexturePainter())),
          Positioned.fill(child: Center(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 1.2, sigmaY: 1.2),
              child: Opacity(opacity: .045,
                child: Image.asset('assets/images/app_icon.png',
                  width: 330, height: 330, fit: BoxFit.contain)),
            ),
          )),
          Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Colors.white.withValues(alpha: .10), Colors.white.withValues(alpha: .42)])))),
        ]);
      },
    );
  }
  double _sin(double v) => math.sin(v);
  Widget _orb(double size, Color color) => ImageFiltered(
    imageFilter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
    child: Container(width: size, height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color,
        boxShadow: [BoxShadow(color: color, blurRadius: 55, spreadRadius: 25)])),
  );
}
class _TexturePainter extends CustomPainter {
  @override void paint(Canvas canvas, Size size) {
    final line = Paint()..color = const Color(0xFF173F2F).withValues(alpha: .025)..strokeWidth = 1;
    for (var y = 0.0; y < size.height; y += 34) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y + 10), line);
    }
  }
  @override bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
class LoginPopIn extends StatelessWidget {
  const LoginPopIn({super.key, required this.child});
  final Widget child;
  @override Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1), duration: const Duration(milliseconds: 520),
    curve: Curves.easeOutCubic,
    builder: (context, value, child) => Opacity(
      opacity: value.clamp(0.0, 1.0),
      child: Transform.translate(offset: Offset(0, 18 * (1 - value)),
        child: Transform.scale(scale: .975 + .025 * value, child: child)),
    ),
    child: child,
  );
}
