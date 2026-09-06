import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../thermal/face_detector_service.dart';
import '../../thermal/face_thermal_mapper.dart';
import '../../thermal/thermal_frame.dart';

/// Режим проецирования тепловизора относительно лица.
enum ThermalFaceMaskMode {
  /// Тепловизор проецируется строго внутри контура/овала лица
  faceMask,

  /// Тепловизор накладывается на весь кадр видоискателя
  fullFrame,

  /// Только ориентиры и контур лица с температурными метками без тепловой текстуры
  landmarksOnly,
}

/// Виджет интерактивного отображения термограммы, наложенной на лицо с температурными метками.
class FaceThermalOverlayView extends StatefulWidget {
  const FaceThermalOverlayView({
    super.key,
    required this.features,
    this.thermalFrame,
    this.analysis,
    this.previewSize,
    this.isFrontCamera = true,
    this.opacity = 0.70,
    this.maskMode = ThermalFaceMaskMode.faceMask,
    this.paletteIndex = 0,
    this.showBadges = true,
  });

  final DetectedFaceFeatures features;
  final ThermalFrame? thermalFrame;
  final FaceThermalAnalysis? analysis;
  final Size? previewSize;
  final bool isFrontCamera;
  final double opacity;
  final ThermalFaceMaskMode maskMode;
  final int paletteIndex;
  final bool showBadges;

  @override
  State<FaceThermalOverlayView> createState() => _FaceThermalOverlayViewState();
}

class _FaceThermalOverlayViewState extends State<FaceThermalOverlayView> {
  ui.Image? _thermalImage;
  int _renderGen = 0;

  @override
  void initState() {
    super.initState();
    _buildImage();
  }

  @override
  void didUpdateWidget(covariant FaceThermalOverlayView old) {
    super.didUpdateWidget(old);
    if (old.thermalFrame != widget.thermalFrame ||
        old.paletteIndex != widget.paletteIndex) {
      _buildImage();
    }
  }

  @override
  void dispose() {
    _thermalImage?.dispose();
    super.dispose();
  }

  Future<void> _buildImage() async {
    final frame = widget.thermalFrame;
    if (frame == null) {
      setState(() => _thermalImage = null);
      return;
    }

    final gen = ++_renderGen;
    final img = await FaceThermalMapper.createThermalImage(
      frame,
      paletteIndex: widget.paletteIndex,
    );

    if (!mounted || gen != _renderGen) {
      img.dispose();
      return;
    }

    setState(() {
      _thermalImage?.dispose();
      _thermalImage = img;
    });
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: FaceThermalOverlayPainter(
        features: widget.features,
        analysis: widget.analysis,
        thermalImage: _thermalImage,
        previewSize: widget.previewSize,
        isFrontCamera: widget.isFrontCamera,
        opacity: widget.opacity,
        maskMode: widget.maskMode,
        showBadges: widget.showBadges,
      ),
      size: Size.infinite,
    );
  }
}

/// Painter наложения теплового изображения и анатомических ориентиров на лицо.
class FaceThermalOverlayPainter extends CustomPainter {
  FaceThermalOverlayPainter({
    required this.features,
    this.analysis,
    this.thermalImage,
    this.previewSize,
    this.isFrontCamera = true,
    this.opacity = 0.70,
    this.maskMode = ThermalFaceMaskMode.faceMask,
    this.showBadges = true,
  });

  final DetectedFaceFeatures features;
  final FaceThermalAnalysis? analysis;
  final ui.Image? thermalImage;
  final Size? previewSize;
  final bool isFrontCamera;
  final double opacity;
  final ThermalFaceMaskMode maskMode;
  final bool showBadges;

  @override
  void paint(Canvas canvas, Size size) {
    if (!features.hasFace) return;

    // Вычисляем размеры исходного изображения с учетом портретной ориентации
    double rawW = features.imageWidth ?? previewSize?.width ?? size.width;
    double rawH = features.imageHeight ?? previewSize?.height ?? size.height;

    // Если previewSize передан в альбомной ориентации камеры (width > height), а экран в портретной (height > width)
    if (features.imageWidth == null && previewSize != null) {
      if (size.height > size.width && previewSize!.width > previewSize!.height) {
        rawW = previewSize!.height;
        rawH = previewSize!.width;
      }
    }

    // Точное масштабирование BoxFit.cover (как у фонового Image.memory)
    final scale = max(size.width / rawW, size.height / rawH);
    final offsetX = (size.width - rawW * scale) / 2.0;
    final offsetY = (size.height - rawH * scale) / 2.0;

    Offset transformPoint(num x, num y) {
      double px = offsetX + x.toDouble() * scale;
      final py = offsetY + y.toDouble() * scale;
      if (isFrontCamera) {
        px = size.width - px;
      }
      return Offset(px, py);
    }

    // 1. Построение контура / овала лица
    final facePath = Path();
    Rect? transformedFaceRect;

    if (features.faceContour.isNotEmpty) {
      for (var i = 0; i < features.faceContour.length; i++) {
        final pt = transformPoint(features.faceContour[i].x, features.faceContour[i].y);
        if (i == 0) {
          facePath.moveTo(pt.dx, pt.dy);
        } else {
          facePath.lineTo(pt.dx, pt.dy);
        }
      }
      facePath.close();
      transformedFaceRect = facePath.getBounds();
    } else if (features.boundingBox != null) {
      final b = features.boundingBox!;
      final p1 = transformPoint(b.left, b.top);
      final p2 = transformPoint(b.right, b.bottom);
      final rawRect = Rect.fromPoints(p1, p2);

      // Корректируем овал лица (слегка сужаем/расширяем для естественной посадки маски)
      transformedFaceRect = rawRect.inflate(rawRect.width * 0.03);
      facePath.addOval(transformedFaceRect);
    }

    // 2. Наложение теплового слоя
    final img = thermalImage;
    if (img != null && maskMode != ThermalFaceMaskMode.landmarksOnly) {
      final imgPaint = Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Colors.white.withValues(alpha: opacity.clamp(0.0, 1.0));

      // В тепловой матрице (FLIR / demoFrame) лицо занимает пропорциональную область:
      final tCx = img.width * 0.50;
      final tCy = img.height * 0.44;
      final tRx = img.width * 0.18;
      final tRy = img.height * 0.24;

      if (maskMode == ThermalFaceMaskMode.faceMask) {
        // Проецирование термограммы строго по контуру лица
        canvas.save();
        canvas.clipPath(facePath);

        // Исходная область лица из теплового снимка (вырезаем именно лицо, а не весь фон с плечами)
        final thermalFaceSrc = Rect.fromCenter(
          center: Offset(tCx, tCy),
          width: tRx * 2.2,
          height: tRy * 2.2,
        );

        final dstRect = transformedFaceRect ?? (Offset.zero & size);
        canvas.drawImageRect(img, thermalFaceSrc, dstRect, imgPaint);
        canvas.restore();
      } else {
        // Наложение на всю сцену с центрированием теплового лица поверх лица на экране
        if (transformedFaceRect != null) {
          final faceCenter = transformedFaceRect.center;
          final s = transformedFaceRect.width / (tRx * 2.2);
          final dstW = img.width * s;
          final dstH = img.height * s;
          final dstRect = Rect.fromLTWH(
            faceCenter.dx - tCx * s,
            faceCenter.dy - tCy * s,
            dstW,
            dstH,
          );
          canvas.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            dstRect,
            imgPaint,
          );
        } else {
          final dstRect = Offset.zero & size;
          canvas.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            dstRect,
            imgPaint,
          );
        }
      }
    }

    // 3. Отрисовка светящейся окантовки лица
    final borderGlowPaint = Paint()
      ..color = (features.isValid ? AppColors.mint : AppColors.amber).withValues(alpha: 0.3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.0
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0);
    canvas.drawPath(facePath, borderGlowPaint);

    final borderStrokePaint = Paint()
      ..color = features.isValid ? AppColors.mint : AppColors.amber
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawPath(facePath, borderStrokePaint);

    // 4. Отрисовка ориентиров и температурных бейджей
    if (showBadges) {
      _drawLandmarks(canvas, transformPoint);
    }
  }

  void _drawLandmarks(Canvas canvas, Offset Function(num x, num y) transformPoint) {
    final items = analysis?.landmarks ?? _fallbackLandmarks();

    for (final item in items) {
      final offset = transformPoint(item.point.x, item.point.y);
      final color = item.statusColor;

      // Внешнее свечение
      final glowPaint = Paint()
        ..color = color.withValues(alpha: 0.35)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(offset, 13, glowPaint);

      // Внутренний кружок точки
      final dotPaint = Paint()
        ..color = color
        ..style = PaintingStyle.fill;
      canvas.drawCircle(offset, 4.5, dotPaint);

      final whiteRing = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      canvas.drawCircle(offset, 4.5, whiteRing);

      // Смещение бейджа, чтобы они не перекрывали друг друга
      Offset labelOffset;
      switch (item.id) {
        case 'left_eye':
          labelOffset = isFrontCamera
              ? Offset(offset.dx + 10, offset.dy - 18)
              : Offset(offset.dx - 80, offset.dy - 18);
          break;
        case 'right_eye':
          labelOffset = isFrontCamera
              ? Offset(offset.dx - 80, offset.dy - 18)
              : Offset(offset.dx + 10, offset.dy - 18);
          break;
        case 'nose':
          labelOffset = Offset(offset.dx + 12, offset.dy - 8);
          break;
        case 'mouth':
          labelOffset = Offset(offset.dx - 36, offset.dy + 12);
          break;
        case 'forehead':
          labelOffset = Offset(offset.dx - 36, offset.dy - 24);
          break;
        case 'left_cheek':
          labelOffset = isFrontCamera
              ? Offset(offset.dx + 10, offset.dy - 4)
              : Offset(offset.dx - 85, offset.dy - 4);
          break;
        case 'right_cheek':
          labelOffset = isFrontCamera
              ? Offset(offset.dx - 85, offset.dy - 4)
              : Offset(offset.dx + 10, offset.dy - 4);
          break;
        default:
          labelOffset = Offset(offset.dx + 8, offset.dy - 8);
      }

      // Отрисовка плашки с температурой
      _drawBadge(canvas, labelOffset, item.name, item.formattedTemp, color);
    }
  }

  void _drawBadge(Canvas canvas, Offset offset, String name, String tempText, Color accentColor) {
    final textSpan = TextSpan(
      children: [
        TextSpan(
          text: '$name ',
          style: const TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w500,
            color: Colors.white70,
          ),
        ),
        TextSpan(
          text: tempText,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            color: accentColor,
          ),
        ),
      ],
    );

    final textPainter = TextPainter(
      text: textSpan,
      textDirection: TextDirection.ltr,
    )..layout();

    final badgeW = textPainter.width + 14;
    final badgeH = textPainter.height + 6;
    final rect = Rect.fromLTWH(offset.dx, offset.dy, badgeW, badgeH);

    // Подложка бейджа (Glassmorphism)
    final bgPaint = Paint()
      ..color = const Color(0xDD0D1117)
      ..style = PaintingStyle.fill;
    canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(8)), bgPaint);

    final borderPaint = Paint()
      ..color = accentColor.withValues(alpha: 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(8)), borderPaint);

    textPainter.paint(canvas, Offset(offset.dx + 7, offset.dy + 3));
  }

  List<LandmarkTemperature> _fallbackLandmarks() {
    final list = <LandmarkTemperature>[];
    void add(String id, String name, Point<int>? pt, ThermalZoneNorm norm) {
      if (pt == null) return;
      list.add(LandmarkTemperature(
        id: id,
        name: name,
        point: pt,
        temp: (norm.minExpected + norm.maxExpected) / 2,
        normalizedX: 0.5,
        normalizedY: 0.5,
        expectedMin: norm.minExpected,
        expectedMax: norm.maxExpected,
      ));
    }

    add('left_eye', 'Глаз L', features.leftEyePos, FacialThermalStandards.eyes);
    add('right_eye', 'Глаз R', features.rightEyePos, FacialThermalStandards.eyes);
    add('nose', 'Нос', features.nosePos, FacialThermalStandards.nose);
    add('left_cheek', 'Щека L', features.leftCheekPos, FacialThermalStandards.cheeks);
    add('right_cheek', 'Щека R', features.rightCheekPos, FacialThermalStandards.cheeks);
    add('mouth', 'Рот', features.mouthPos, FacialThermalStandards.mouth);
    return list;
  }

  @override
  bool shouldRepaint(covariant FaceThermalOverlayPainter oldDelegate) {
    return oldDelegate.features != features ||
        oldDelegate.analysis != analysis ||
        oldDelegate.thermalImage != thermalImage ||
        oldDelegate.previewSize != previewSize ||
        oldDelegate.isFrontCamera != isFrontCamera ||
        oldDelegate.opacity != opacity ||
        oldDelegate.maskMode != maskMode ||
        oldDelegate.showBadges != showBadges;
  }
}
