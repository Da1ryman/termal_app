import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// Медленно дышащие тепловые пятна на тёмном фоне — фон экрана входа.
class AuroraBackground extends StatefulWidget {
  const AuroraBackground({
    super.key,
    required this.child,
    this.intensity = 1,
    this.animated = true,
  });

  final Widget child;
  final double intensity;
  final bool animated;

  @override
  State<AuroraBackground> createState() => _AuroraBackgroundState();
}

class _AuroraBackgroundState extends State<AuroraBackground>
    with SingleTickerProviderStateMixin {
  AnimationController? _c;

  @override
  void initState() {
    super.initState();
    if (widget.animated) {
      _c = AnimationController(
        vsync: this,
        duration: const Duration(seconds: 18),
      )..repeat();
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Фон перерисовывается каждый кадр анимации. Отдельные слои не дают
    // этой перерисовке задеть содержимое экрана, а painter слушает
    // анимацию сам — без перестройки виджетов на каждом тике.
    final c = _c;
    return Stack(
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: widget.animated && c != null
                  ? _AuroraPainter(c, widget.intensity)
                  : _AuroraPainter(const AlwaysStoppedAnimation(0.2), widget.intensity),
            ),
          ),
        ),
        Positioned.fill(child: RepaintBoundary(child: widget.child)),
      ],
    );
  }
}

class _AuroraPainter extends CustomPainter {
  _AuroraPainter(this.animation, this.intensity) : super(repaint: animation);
  final Animation<double> animation;
  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    final t = animation.value;
    canvas.drawRect(Offset.zero & size, Paint()..color = AppColors.bg);

    void blob(double phase, Color color, double radius, double alpha) {
      final angle = 2 * pi * (t + phase);
      final center = Offset(
        size.width * (0.5 + 0.32 * cos(angle)),
        size.height * (0.35 + 0.22 * sin(angle * 1.3)),
      );
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: alpha * intensity),
            color.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    blob(0.0, AppColors.hot, size.width * 0.75, 0.20);
    blob(0.35, AppColors.ember, size.width * 0.62, 0.16);
    blob(0.68, AppColors.cold, size.width * 0.70, 0.12);
  }

  @override
  bool shouldRepaint(covariant _AuroraPainter old) =>
      old.animation != animation || old.intensity != intensity;
}
