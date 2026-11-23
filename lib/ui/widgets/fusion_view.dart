import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../thermal/face_features.dart';
import '../../thermal/face_thermal_mapper.dart';
import '../../thermal/thermal_frame.dart';
import '../../thermal/thermal_service.dart';
import 'face_thermal_overlay.dart';
import 'live_picture.dart';
import 'thermal_view.dart';

/// Показ теплового кадра: либо целиком, либо спроецированным на контуры лица.
///
/// Камеры видимого диапазона в приложении нет — источник изображения ровно
/// один, тепловизор, поэтому «совмещение» здесь означает наложение
/// термограммы на найденные по ней же анатомические зоны.
class FusionView extends StatelessWidget {
  const FusionView({
    super.key,
    this.frame,
    this.faceFeatures,
    this.faceAnalysis,
    this.maskToFace = false,
    this.opacity = 1.0,
    this.zoom = 1.0,
    this.paletteIndex = 0,
    this.smoothing = true,
    this.showGrid = false,
    this.showMarkers = true,
    this.interactive = true,
    this.placeholder,
    this.picture,
    this.borderRadius = 20,
  });

  final ThermalFrame? frame;

  /// Зоны лица, найденные по тепловому кадру.
  final DetectedFaceFeatures? faceFeatures;
  final FaceThermalAnalysis? faceAnalysis;

  /// Показывать только область лица (маску), а не весь кадр.
  final bool maskToFace;

  final double opacity;
  final double zoom;
  final int paletteIndex;
  final bool smoothing;
  final bool showGrid;
  final bool showMarkers;
  final bool interactive;
  final Widget? placeholder;

  /// Живой кадр тепловизора. Показывается под тепловым слоем и заменяет
  /// заглушку, пока снимок ещё не сделан.
  final ThermalPicture? picture;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final thermal = frame;
    final live = picture;
    final aspect = thermal != null && thermal.height != 0
        ? thermal.width / thermal.height
        : (live != null ? live.aspectRatio : 4 / 3);

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: AspectRatio(
        aspectRatio: aspect,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (live != null)
              Positioned.fill(child: LivePicture(bytes: live.bytes))
            else
              placeholder ?? Container(color: AppColors.bgAlt),
            if (thermal != null)
              if (maskToFace && faceFeatures != null && faceFeatures!.hasFace)
                Positioned.fill(
                  child: FaceThermalOverlayView(
                    features: faceFeatures!,
                    thermalFrame: thermal,
                    analysis: faceAnalysis,
                    opacity: opacity.clamp(0.0, 1.0),
                    paletteIndex: paletteIndex,
                    maskMode: ThermalFaceMaskMode.faceMask,
                    isFrontCamera: false,
                  ),
                )
              else
                Opacity(
                  opacity: opacity.clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: zoom,
                    child: ThermalView(
                      frame: thermal,
                      paletteIndex: paletteIndex,
                      smoothing: smoothing,
                      showGrid: showGrid,
                      showMarkers: showMarkers,
                      interactive: interactive,
                      borderRadius: 0,
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// Компактный регулятор совмещения: прозрачность теплового слоя и его масштаб.
class FusionControls extends StatelessWidget {
  const FusionControls({
    super.key,
    required this.opacity,
    required this.zoom,
    required this.onOpacity,
    required this.onZoom,
    this.hasFace = false,
    this.maskToFace = false,
    this.onToggleMask,
    this.onCommit,
  });

  final double opacity;
  final double zoom;
  final ValueChanged<double> onOpacity;
  final ValueChanged<double> onZoom;
  final bool hasFace;
  final bool maskToFace;
  final ValueChanged<bool>? onToggleMask;
  final VoidCallback? onCommit;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (hasFace) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.surfaceHi.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.stroke),
            ),
            child: Row(
              children: [
                const Icon(Icons.face_retouching_natural, size: 18, color: AppColors.mint),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Маска по контуру лица',
                    style: TextStyle(fontSize: 12.5, color: AppColors.text),
                  ),
                ),
                Switch.adaptive(
                  value: maskToFace,
                  activeTrackColor: AppColors.mint,
                  onChanged: (val) {
                    onToggleMask?.call(val);
                    onCommit?.call();
                  },
                ),
              ],
            ),
          ),
        ],
        _row(
          icon: Icons.opacity,
          label: 'Тепло',
          value: '${(opacity * 100).round()}%',
          slider: Slider(
            value: opacity.clamp(0.0, 1.0),
            onChanged: onOpacity,
            onChangeEnd: (_) => onCommit?.call(),
          ),
        ),
        _row(
          icon: Icons.zoom_out_map,
          label: 'Масштаб',
          value: '×${zoom.toStringAsFixed(2)}',
          slider: Slider(
            value: zoom.clamp(0.6, 1.6),
            min: 0.6,
            max: 1.6,
            divisions: 40,
            onChanged: onZoom,
            onChangeEnd: (_) => onCommit?.call(),
          ),
        ),
      ],
    );
  }

  Widget _row({
    required IconData icon,
    required String label,
    required String value,
    required Widget slider,
  }) {
    return Row(
      children: [
        Icon(icon, size: 16, color: AppColors.textFaint),
        const SizedBox(width: 8),
        SizedBox(
          width: 62,
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, color: AppColors.textDim),
          ),
        ),
        Expanded(child: slider),
        SizedBox(
          width: 44,
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.amber,
            ),
          ),
        ),
      ],
    );
  }
}
