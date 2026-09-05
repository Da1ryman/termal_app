import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../thermal/thermal_frame.dart';
import 'thermal_view.dart';

/// Совмещённый кадр: снизу — видимый диапазон (живой видоискатель или
/// сделанный снимок), сверху — термограмма с регулируемой прозрачностью.
///
/// Поля зрения объективов не совпадают (у Lepton 3.5 оно уже), поэтому
/// тепловой слой масштабируется коэффициентом [zoom] — его пользователь
/// подбирает один раз под своё устройство.
class FusionView extends StatelessWidget {
  const FusionView({
    super.key,
    this.frame,
    this.photo,
    this.preview,
    this.opacity = 0.65,
    this.zoom = 1.0,
    this.paletteIndex = 0,
    this.smoothing = true,
    this.showGrid = false,
    this.showMarkers = true,
    this.interactive = true,
    this.placeholder,
    this.borderRadius = 20,
  });

  final ThermalFrame? frame;
  final Uint8List? photo;

  /// Живой видоискатель камеры (когда снимок ещё не сделан).
  final CameraController? preview;

  final double opacity;
  final double zoom;
  final int paletteIndex;
  final bool smoothing;
  final bool showGrid;
  final bool showMarkers;
  final bool interactive;
  final Widget? placeholder;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final thermal = frame;
    final aspect = thermal == null || thermal.height == 0
        ? 4 / 3
        : thermal.width / thermal.height;

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: AspectRatio(
        aspectRatio: aspect,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _visibleLayer(),
            if (thermal != null)
              Opacity(
                // Без снимка видимого диапазона тепловой слой показывается
                // полностью — прозрачность имеет смысл только при совмещении.
                opacity: _hasVisible ? opacity.clamp(0.0, 1.0) : 1.0,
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

  bool get _hasVisible => photo != null || preview != null;

  Widget _visibleLayer() {
    final shot = photo;
    if (shot != null) {
      return Image.memory(
        shot,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => Container(color: AppColors.bgAlt),
      );
    }

    final camera = preview;
    if (camera != null && camera.value.isInitialized) {
      // Видоискатель растягивается по кадру термограммы, чтобы сцена
      // совпадала по границам, а не по соотношению сторон камеры.
      return FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: camera.value.previewSize?.height ?? 480,
          height: camera.value.previewSize?.width ?? 640,
          child: CameraPreview(camera),
        ),
      );
    }

    return placeholder ?? Container(color: AppColors.bgAlt);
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
    this.onCommit,
  });

  final double opacity;
  final double zoom;
  final ValueChanged<double> onOpacity;
  final ValueChanged<double> onZoom;
  final VoidCallback? onCommit;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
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
