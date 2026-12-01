import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../vision/face_identity_service.dart';

/// Видоискатель обычной камеры с контуром найденного лица поверх.
///
/// Контур берётся из [observations]: он перерисовывается на каждом кадре
/// камеры без перестройки виджетов.
class CameraViewfinder extends StatelessWidget {
  const CameraViewfinder({
    super.key,
    required this.controller,
    required this.observations,
    this.placeholder,
    this.borderRadius = 20,
  });

  final CameraController? controller;
  final ValueListenable<FaceObservation?> observations;
  final Widget? placeholder;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final ready = c != null && c.value.isInitialized;
    final preview = ready ? c.value.previewSize : null;
    // previewSize — в координатах сенсора (альбомная); телефон вертикален.
    final aspect = preview == null || preview.width == 0
        ? 3 / 4
        : preview.height / preview.width;

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: AspectRatio(
          aspectRatio: aspect,
          child: ready
              ? Stack(
                  fit: StackFit.expand,
                  children: [
                    CameraPreview(c),
                    CustomPaint(painter: _FacePainter(observations)),
                  ],
                )
              : (placeholder ?? Container(color: AppColors.bgAlt)),
        ),
      ),
    );
  }
}

class _FacePainter extends CustomPainter {
  _FacePainter(this.observations) : super(repaint: observations);
  final ValueListenable<FaceObservation?> observations;

  @override
  void paint(Canvas canvas, Size size) {
    final observation = observations.value;
    if (observation == null) return;
    final box = observation.box;
    final image = observation.imageSize;
    if (box == null || image == null || image.width == 0 || image.height == 0) {
      return;
    }
    final sx = size.width / image.width;
    final sy = size.height / image.height;
    final color = observation.usable ? AppColors.mint : AppColors.amber;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(box.left * sx, box.top * sy, box.right * sx, box.bottom * sy),
        const Radius.circular(14),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );

    final dot = Paint()..color = color.withValues(alpha: 0.85);
    for (final p in observation.contour) {
      canvas.drawCircle(Offset(p.dx * sx, p.dy * sy), 1.4, dot);
    }
  }

  @override
  bool shouldRepaint(_FacePainter old) => old.observations != observations;
}

/// Заглушка видоискателя, пока камера не запущена или недоступна.
class CameraPlaceholder extends StatelessWidget {
  const CameraPlaceholder({super.key, this.error});
  final String? error;

  @override
  Widget build(BuildContext context) {
    final failed = error != null;
    return Container(
      color: AppColors.bgAlt,
      padding: const EdgeInsets.all(20),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              failed ? Icons.no_photography_outlined : Icons.photo_camera_outlined,
              size: 44,
              color: failed ? AppColors.danger : AppColors.textFaint,
            ),
            const SizedBox(height: 10),
            Text(
              error ?? 'Камера запускается…',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.textDim,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Подсказка под видоискателем: что видит камера прямо сейчас.
class FaceHint extends StatelessWidget {
  const FaceHint({super.key, required this.observations});
  final ValueListenable<FaceObservation?> observations;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<FaceObservation?>(
      valueListenable: observations,
      builder: (context, observation, _) => _hint(observation),
    );
  }

  Widget _hint(FaceObservation? o) {
    final ok = o?.usable ?? false;
    final text = o == null
        ? 'Наведите тыловую камеру на лицо'
        : (o.hint ?? 'Лицо в кадре — можно продолжать');
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          ok ? Icons.check_circle_outline : Icons.center_focus_weak,
          size: 16,
          color: ok ? AppColors.mint : AppColors.textFaint,
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12.5, color: AppColors.textDim),
          ),
        ),
      ],
    );
  }
}
