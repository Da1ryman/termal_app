import 'dart:math';
import 'package:flutter/material.dart';
import '../../core/theme.dart';
import '../../thermal/face_detector_service.dart';

/// Визуализация обнаруженного лица и анатомических областей (глаза, нос, щеки, рот)
class FaceLandmarksPainter extends CustomPainter {
  FaceLandmarksPainter({
    required this.features,
    this.previewSize,
    this.isFrontCamera = true,
  });

  final DetectedFaceFeatures features;
  final Size? previewSize;
  final bool isFrontCamera;

  @override
  void paint(Canvas canvas, Size size) {
    if (!features.hasFace) return;

    // Коэффициенты масштабирования координат изображения под размеры Canvas
    final srcW = previewSize?.width ?? features.imageWidth ?? size.width;
    final srcH = previewSize?.height ?? features.imageHeight ?? size.height;

    final scaleX = size.width / srcW;
    final scaleY = size.height / srcH;

    Offset transformPoint(num x, num y) {
      double px = x.toDouble() * scaleX;
      final py = y.toDouble() * scaleY;
      if (isFrontCamera) {
        // Зеркальное отображение для фронтальной камеры, чтобы совпадало с зеркальным превью
        px = size.width - px;
      }
      return Offset(px, py);
    }

    final boxPaint = Paint()
      ..color = features.isValid ? AppColors.mint : AppColors.amber
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;

    // 1. Отрисовка контура лица или boundingBox
    if (features.faceContour.isNotEmpty) {
      final path = Path();
      for (var i = 0; i < features.faceContour.length; i++) {
        final pt = transformPoint(features.faceContour[i].x, features.faceContour[i].y);
        if (i == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      path.close();
      canvas.drawPath(path, boxPaint);
    } else if (features.boundingBox != null) {
      final b = features.boundingBox!;
      final p1 = transformPoint(b.left, b.top);
      final p2 = transformPoint(b.right, b.bottom);
      final rect = Rect.fromPoints(p1, p2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(16)),
        boxPaint,
      );
    }

    void drawMarker(Point<int>? pt, Color color, String label) {
      if (pt == null) return;
      final offset = transformPoint(pt.x, pt.y);

      // Внешнее свечение
      final glowPaint = Paint()
        ..color = color.withValues(alpha: 0.35)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(offset, 14, glowPaint);

      // Внутренний кружок
      final dotPaint = Paint()
        ..color = color
        ..style = PaintingStyle.fill;
      canvas.drawCircle(offset, 5, dotPaint);

      final strokePaint = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      canvas.drawCircle(offset, 5, strokePaint);

      // Текстовая метка
      final textSpan = TextSpan(
        text: label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          backgroundColor: Colors.black.withValues(alpha: 0.6),
        ),
      );
      final textPainter = TextPainter(
        text: textSpan,
        textDirection: TextDirection.ltr,
      )..layout();
      textPainter.paint(canvas, Offset(offset.dx + 8, offset.dy - 6));
    }

    // 2. Отрисовка ключевых зон:
    // Глаза
    drawMarker(features.leftEyePos, Colors.cyanAccent, 'Глаз L');
    drawMarker(features.rightEyePos, Colors.cyanAccent, 'Глаз R');

    // Нос
    drawMarker(features.nosePos, Colors.amberAccent, 'Нос');

    // Щёки
    drawMarker(features.leftCheekPos, Colors.purpleAccent, 'Щека L');
    drawMarker(features.rightCheekPos, Colors.purpleAccent, 'Щека R');

    // Рот
    drawMarker(features.mouthPos, Colors.redAccent, 'Рот');
  }

  @override
  bool shouldRepaint(covariant FaceLandmarksPainter oldDelegate) {
    return oldDelegate.features != features ||
        oldDelegate.previewSize != previewSize ||
        oldDelegate.isFrontCamera != isFrontCamera;
  }
}
