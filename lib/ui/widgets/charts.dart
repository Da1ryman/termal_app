import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// Плитка с одной метрикой: крупное значение, подпись, подсказка.
class MetricTile extends StatelessWidget {
  const MetricTile({
    super.key,
    required this.label,
    required this.value,
    this.hint,
    this.icon,
    this.accent = AppColors.ember,
    this.progress,
  });

  final String label;
  final String value;
  final String? hint;
  final IconData? icon;
  final Color accent;

  /// 0..1 — тонкая полоска под значением, если метрика относительная.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 13),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.stroke),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, size: 13, color: accent),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textDim,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: const TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.8,
                color: AppColors.text,
              ),
            ),
          ),
          if (progress != null) ...[
            const SizedBox(height: 9),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: progress!.clamp(0.0, 1.0),
                minHeight: 4,
                backgroundColor: AppColors.surfaceHi,
                valueColor: AlwaysStoppedAnimation(accent),
              ),
            ),
          ],
          if (hint != null) ...[
            const SizedBox(height: 6),
            Text(
              hint!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10.5, color: AppColors.textFaint),
            ),
          ],
        ],
      ),
    );
  }
}

/// Столбчатая диаграмма активности по дням.
class ActivityBars extends StatelessWidget {
  const ActivityBars({
    super.key,
    required this.values,
    required this.labels,
    this.height = 120,
    this.color = AppColors.ember,
  });

  final List<int> values;
  final List<String> labels;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final maxV = values.isEmpty ? 0 : values.reduce(max);
    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: List.generate(values.length, (i) {
          final v = values[i];
          final ratio = maxV == 0 ? 0.0 : v / maxV;
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2.5),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (v > 0)
                    Text(
                      '$v',
                      style: const TextStyle(fontSize: 9.5, color: AppColors.textFaint),
                    ),
                  const SizedBox(height: 3),
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: ratio),
                    duration: Duration(milliseconds: 420 + i * 18),
                    curve: Curves.easeOutCubic,
                    builder: (context, t, _) => Container(
                      height: max(3, t * (height - 34)),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: v == 0
                              ? [AppColors.surfaceHi, AppColors.surfaceHi]
                              : [color.withValues(alpha: 0.35), color],
                        ),
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    i < labels.length ? labels[i] : '',
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    style: const TextStyle(fontSize: 8.5, color: AppColors.textFaint),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// Кольцевой индикатор с числом внутри.
class RingGauge extends StatelessWidget {
  const RingGauge({
    super.key,
    required this.value,
    required this.caption,
    this.label = '',
    this.color = AppColors.mint,
    this.size = 118,
  });

  final double value;
  final String caption;
  final String label;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(t, color),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  caption,
                  style: TextStyle(
                    fontSize: size * 0.2,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.6,
                    color: AppColors.text,
                  ),
                ),
                if (label.isNotEmpty)
                  Text(
                    label,
                    style: const TextStyle(fontSize: 10.5, color: AppColors.textFaint),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.color);
  final double value;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final center = rect.center;
    final radius = size.width / 2 - 7;
    const start = -pi / 2;

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.round
      ..color = AppColors.surfaceHi;
    canvas.drawCircle(center, radius, track);

    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: start,
        endAngle: start + 2 * pi,
        colors: [color.withValues(alpha: 0.45), color],
      ).createShader(Rect.fromCircle(center: center, radius: radius));

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      start,
      2 * pi * value,
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.value != value || old.color != color;
}

/// Распределения схожести: свои против чужих, с отметкой текущего порога.
class ScoreDistribution extends StatelessWidget {
  const ScoreDistribution({
    super.key,
    required this.genuine,
    required this.impostor,
    required this.threshold,
    this.height = 150,
  });

  final List<double> genuine;
  final List<double> impostor;
  final double threshold;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: CustomPaint(
        size: Size.infinite,
        painter: _DistributionPainter(genuine, impostor, threshold),
      ),
    );
  }
}

class _DistributionPainter extends CustomPainter {
  _DistributionPainter(this.genuine, this.impostor, this.threshold);

  final List<double> genuine;
  final List<double> impostor;
  final double threshold;

  static const int bins = 24;
  static const double from = 0.5;
  static const double to = 1.0;

  List<int> _hist(List<double> values) {
    final h = List<int>.filled(bins, 0);
    for (final v in values) {
      final t = ((v - from) / (to - from) * bins).floor().clamp(0, bins - 1);
      h[t]++;
    }
    return h;
  }

  @override
  void paint(Canvas canvas, Size size) {
    const axisH = 18.0;
    final plotH = size.height - axisH;
    final hg = _hist(genuine);
    final hi = _hist(impostor);
    final maxV = [...hg, ...hi].fold<int>(1, max);
    final bw = size.width / bins;

    void drawHist(List<int> h, Color color) {
      final paint = Paint()..color = color.withValues(alpha: 0.55);
      for (var i = 0; i < bins; i++) {
        if (h[i] == 0) continue;
        final barH = h[i] / maxV * (plotH - 6);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(i * bw + 1, plotH - barH, bw - 2, barH),
            const Radius.circular(3),
          ),
          paint,
        );
      }
    }

    // Базовая линия.
    canvas.drawLine(
      Offset(0, plotH),
      Offset(size.width, plotH),
      Paint()..color = AppColors.stroke,
    );

    drawHist(hi, AppColors.danger);
    drawHist(hg, AppColors.mint);

    // Порог.
    final tx = ((threshold - from) / (to - from)).clamp(0.0, 1.0) * size.width;
    final dash = Paint()
      ..color = AppColors.amber
      ..strokeWidth = 1.5;
    for (var y = 0.0; y < plotH; y += 7) {
      canvas.drawLine(Offset(tx, y), Offset(tx, y + 4), dash);
    }

    // Подписи шкалы.
    for (final v in [0.5, 0.75, 1.0]) {
      final x = (v - from) / (to - from) * size.width;
      final tp = TextPainter(
        text: TextSpan(
          text: '${(v * 100).round()}%',
          style: const TextStyle(fontSize: 9.5, color: AppColors.textFaint),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset((x - tp.width / 2).clamp(0, size.width - tp.width), plotH + 4),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DistributionPainter old) =>
      old.threshold != threshold ||
      old.genuine.length != genuine.length ||
      old.impostor.length != impostor.length;
}

/// Кривые FAR/FRR по порогу: где они пересекаются — точка EER.
class ErrorCurves extends StatelessWidget {
  const ErrorCurves({
    super.key,
    required this.thresholds,
    required this.far,
    required this.frr,
    required this.current,
    this.height = 160,
  });

  final List<double> thresholds;
  final List<double> far;
  final List<double> frr;
  final double current;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: CustomPaint(
        size: Size.infinite,
        painter: _CurvesPainter(thresholds, far, frr, current),
      ),
    );
  }
}

class _CurvesPainter extends CustomPainter {
  _CurvesPainter(this.thresholds, this.far, this.frr, this.current);

  final List<double> thresholds;
  final List<double> far;
  final List<double> frr;
  final double current;

  @override
  void paint(Canvas canvas, Size size) {
    if (thresholds.isEmpty) return;
    const axisH = 18.0;
    final plotH = size.height - axisH;
    final minT = thresholds.first;
    final maxT = thresholds.last;

    double xOf(double t) => (t - minT) / (maxT - minT) * size.width;
    double yOf(double v) => plotH - v.clamp(0.0, 1.0) * (plotH - 6);

    // Сетка.
    final grid = Paint()..color = AppColors.strokeSoft;
    for (var i = 0; i <= 4; i++) {
      final y = plotH * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    Path pathOf(List<double> values) {
      final p = Path();
      for (var i = 0; i < values.length; i++) {
        final x = xOf(thresholds[i]);
        final y = yOf(values[i]);
        if (i == 0) {
          p.moveTo(x, y);
        } else {
          p.lineTo(x, y);
        }
      }
      return p;
    }

    canvas.drawPath(
      pathOf(far),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = AppColors.danger,
    );
    canvas.drawPath(
      pathOf(frr),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = AppColors.cold,
    );

    // Текущий порог.
    final cx = xOf(current.clamp(minT, maxT));
    final marker = Paint()..color = AppColors.amber.withValues(alpha: 0.8);
    for (var y = 0.0; y < plotH; y += 7) {
      canvas.drawLine(Offset(cx, y), Offset(cx, y + 4), marker..strokeWidth = 1.4);
    }

    for (final t in [minT, (minT + maxT) / 2, maxT]) {
      final tp = TextPainter(
        text: TextSpan(
          text: '${(t * 100).round()}%',
          style: const TextStyle(fontSize: 9.5, color: AppColors.textFaint),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset((xOf(t) - tp.width / 2).clamp(0, size.width - tp.width), plotH + 4),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CurvesPainter old) =>
      old.current != current || old.far.length != far.length;
}

/// Активность по часам суток — полоса из 24 ячеек.
class HourStrip extends StatelessWidget {
  const HourStrip({super.key, required this.values, this.color = AppColors.ember});

  final List<int> values;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final maxV = values.isEmpty ? 0 : values.reduce(max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: List.generate(values.length, (i) {
            final ratio = maxV == 0 ? 0.0 : values[i] / maxV;
            return Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.2),
                child: Container(
                  height: 30,
                  decoration: BoxDecoration(
                    color: ratio == 0
                        ? AppColors.surfaceHi
                        : Color.lerp(
                            color.withValues(alpha: 0.25),
                            color,
                            ratio,
                          ),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 6),
        const Row(
          children: [
            Text('00', style: TextStyle(fontSize: 9.5, color: AppColors.textFaint)),
            Spacer(),
            Text('06', style: TextStyle(fontSize: 9.5, color: AppColors.textFaint)),
            Spacer(),
            Text('12', style: TextStyle(fontSize: 9.5, color: AppColors.textFaint)),
            Spacer(),
            Text('18', style: TextStyle(fontSize: 9.5, color: AppColors.textFaint)),
            Spacer(),
            Text('23', style: TextStyle(fontSize: 9.5, color: AppColors.textFaint)),
          ],
        ),
      ],
    );
  }
}

/// Матрица ошибок 2x2 для решений модели.
class ConfusionMatrix extends StatelessWidget {
  const ConfusionMatrix({
    super.key,
    required this.tp,
    required this.fp,
    required this.fn,
    required this.tn,
  });

  final int tp;
  final int fp;
  final int fn;
  final int tn;

  @override
  Widget build(BuildContext context) {
    Widget cell(String title, int value, Color color, String hint) {
      return Expanded(
        child: Container(
          margin: const EdgeInsets.all(3),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: 0.22)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(fontSize: 10.5, color: color, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                '$value',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text,
                ),
              ),
              Text(
                hint,
                style: const TextStyle(fontSize: 9.5, color: AppColors.textFaint, height: 1.25),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Row(children: [
          cell('TP', tp, AppColors.mint, 'свой принят'),
          cell('FN', fn, AppColors.cold, 'свой отклонён'),
        ]),
        Row(children: [
          cell('FP', fp, AppColors.danger, 'чужой принят'),
          cell('TN', tn, AppColors.textDim, 'чужой отклонён'),
        ]),
      ],
    );
  }
}

/// Легенда для графиков.
class ChartLegend extends StatelessWidget {
  const ChartLegend({super.key, required this.items});

  final List<(String, Color)> items;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      children: items
          .map((e) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: e.$2,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    e.$1,
                    style: const TextStyle(fontSize: 11.5, color: AppColors.textDim),
                  ),
                ],
              ))
          .toList(),
    );
  }
}
