import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../core/thermal_palette.dart';
import '../../thermal/thermal_frame.dart';

/// Отрисовка радиометрического кадра выбранной палитрой.
/// Кадр превращается в ui.Image один раз и переиспользуется при перерисовках.
class ThermalView extends StatefulWidget {
  const ThermalView({
    super.key,
    required this.frame,
    this.paletteIndex = 0,
    this.smoothing = true,
    this.showGrid = false,
    this.showMarkers = true,
    this.interactive = true,
    this.borderRadius = 20,
  });

  final ThermalFrame frame;
  final int paletteIndex;
  final bool smoothing;
  final bool showGrid;
  final bool showMarkers;
  final bool interactive;
  final double borderRadius;

  @override
  State<ThermalView> createState() => _ThermalViewState();
}

class _ThermalViewState extends State<ThermalView> {
  ui.Image? _image;
  Offset? _probe;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _rebuildImage();
  }

  @override
  void didUpdateWidget(covariant ThermalView old) {
    super.didUpdateWidget(old);
    if (old.frame != widget.frame || old.paletteIndex != widget.paletteIndex) {
      _probe = null;
      _rebuildImage();
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _rebuildImage() async {
    final generation = ++_generation;
    final frame = widget.frame;
    final palette = ThermalPalette.byIndex(widget.paletteIndex);
    final lut = palette.lut();

    final pixels = Uint32List(frame.width * frame.height);
    final minT = frame.minTemp;
    final span = frame.span;
    for (var i = 0; i < pixels.length && i < frame.data.length; i++) {
      final norm = ((frame.data[i] - minT) / span).clamp(0.0, 1.0);
      pixels[i] = lut[(norm * 255).round()];
    }

    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels.buffer.asUint8List(),
      frame.width,
      frame.height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    final image = await completer.future;
    if (!mounted || generation != _generation) {
      image.dispose();
      return;
    }
    setState(() {
      _image?.dispose();
      _image = image;
    });
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: AspectRatio(
        aspectRatio: widget.frame.height == 0
            ? 4 / 3
            : widget.frame.width / widget.frame.height,
        child: GestureDetector(
          onTapDown: widget.interactive
              ? (d) => setState(() => _probe = d.localPosition)
              : null,
          onPanUpdate: widget.interactive
              ? (d) => setState(() => _probe = d.localPosition)
              : null,
          child: Container(
            color: AppColors.bgAlt,
            child: image == null
                ? const Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.ember,
                      ),
                    ),
                  )
                : CustomPaint(
                    painter: _ThermalPainter(
                      image: image,
                      frame: widget.frame,
                      smoothing: widget.smoothing,
                      showGrid: widget.showGrid,
                      showMarkers: widget.showMarkers,
                      probe: _probe,
                    ),
                    size: Size.infinite,
                  ),
          ),
        ),
      ),
    );
  }
}

class _ThermalPainter extends CustomPainter {
  _ThermalPainter({
    required this.image,
    required this.frame,
    required this.smoothing,
    required this.showGrid,
    required this.showMarkers,
    required this.probe,
  });

  final ui.Image image;
  final ThermalFrame frame;
  final bool smoothing;
  final bool showGrid;
  final bool showMarkers;
  final Offset? probe;

  @override
  void paint(Canvas canvas, Size size) {
    final src = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    final dst = Offset.zero & size;
    canvas.drawImageRect(
      image,
      src,
      dst,
      Paint()..filterQuality = smoothing ? FilterQuality.high : FilterQuality.none,
    );

    if (showGrid) {
      final grid = Paint()
        ..color = Colors.white.withValues(alpha: 0.12)
        ..strokeWidth = 1;
      for (var i = 1; i < 3; i++) {
        final x = size.width * i / 3;
        final y = size.height * i / 3;
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
        canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
      }
    }

    if (showMarkers) {
      _drawExtreme(canvas, size, hottest: true);
      _drawExtreme(canvas, size, hottest: false);
    }

    final p = probe;
    if (p != null) {
      final fx = (p.dx / size.width * frame.width).round();
      final fy = (p.dy / size.height * frame.height).round();
      final value = frame.at(fx, fy);
      _drawCrosshair(canvas, size, p, Fmt.temp(value), AppColors.text);
    }
  }

  void _drawExtreme(Canvas canvas, Size size, {required bool hottest}) {
    var idx = 0;
    var best = frame.data.isEmpty ? 0.0 : frame.data[0];
    for (var i = 1; i < frame.data.length; i++) {
      final v = frame.data[i];
      if (hottest ? v > best : v < best) {
        best = v;
        idx = i;
      }
    }
    if (frame.width == 0) return;
    final x = (idx % frame.width) / frame.width * size.width;
    final y = (idx ~/ frame.width) / frame.height * size.height;
    final color = hottest ? AppColors.hot : AppColors.cold;

    canvas.drawCircle(
      Offset(x, y),
      6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white.withValues(alpha: 0.9),
    );
    canvas.drawCircle(Offset(x, y), 3, Paint()..color = color);

    _drawLabel(
      canvas,
      size,
      Offset(x + 10, y - 9),
      '${hottest ? '↑' : '↓'} ${Fmt.temp(best)}',
      color,
    );
  }

  void _drawCrosshair(Canvas canvas, Size size, Offset p, String text, Color color) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.75)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, p.dy), Offset(size.width, p.dy), paint);
    canvas.drawLine(Offset(p.dx, 0), Offset(p.dx, size.height), paint);
    canvas.drawCircle(
      p,
      9,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = Colors.white,
    );
    _drawLabel(canvas, size, Offset(p.dx + 12, p.dy + 10), text, color);
  }

  void _drawLabel(Canvas canvas, Size size, Offset at, String text, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final dx = at.dx.clamp(2.0, size.width - tp.width - 10);
    final dy = at.dy.clamp(2.0, size.height - tp.height - 8);
    final rect = Rect.fromLTWH(dx - 5, dy - 3, tp.width + 10, tp.height + 6);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(7)),
      Paint()..color = Colors.black.withValues(alpha: 0.55),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(7)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = color.withValues(alpha: 0.6),
    );
    tp.paint(canvas, Offset(dx, dy));
  }

  @override
  bool shouldRepaint(covariant _ThermalPainter old) =>
      old.image != image ||
      old.probe != probe ||
      old.showGrid != showGrid ||
      old.smoothing != smoothing ||
      old.showMarkers != showMarkers;
}

/// Горизонтальная шкала палитры с подписями крайних температур.
class ThermalScaleBar extends StatelessWidget {
  const ThermalScaleBar({
    super.key,
    required this.minTemp,
    required this.maxTemp,
    required this.paletteIndex,
  });

  final double minTemp;
  final double maxTemp;
  final int paletteIndex;

  @override
  Widget build(BuildContext context) {
    final palette = ThermalPalette.byIndex(paletteIndex);
    return Column(
      children: [
        Container(
          height: 10,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            gradient: LinearGradient(colors: palette.stops),
            border: Border.all(color: AppColors.stroke),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(Fmt.temp(minTemp),
                style: const TextStyle(fontSize: 11, color: AppColors.cold)),
            Text(palette.name,
                style: const TextStyle(fontSize: 11, color: AppColors.textFaint)),
            Text(Fmt.temp(maxTemp),
                style: const TextStyle(fontSize: 11, color: AppColors.hot)),
          ],
        ),
      ],
    );
  }
}
