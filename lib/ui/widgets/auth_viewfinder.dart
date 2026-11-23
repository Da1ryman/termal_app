import 'package:flutter/material.dart';

import '../../app/vault_controller.dart';
import '../../core/theme.dart';
import '../../thermal/thermal_service.dart';
import '../../vision/face_identity_service.dart';
import 'camera_viewfinder.dart';
import 'fusion_view.dart';
import 'thermal_link_badge.dart';

/// Видоискатель двухэтапной проверки: в ожидании и на первом этапе —
/// тепловой поток, на втором — обычная камера с контуром лица.
///
/// Кадры приходят через [VaultController.pictures] и
/// [VaultController.observations]: на каждом кадре перестраивается только
/// сам видоискатель, а не весь экран.
class AuthViewfinder extends StatelessWidget {
  const AuthViewfinder({super.key, required this.controller});
  final VaultController controller;

  @override
  Widget build(BuildContext context) {
    if (controller.authStage == AuthStage.identifying) {
      return CameraViewfinder(
        controller: controller.camera.controller,
        observations: controller.observations,
        placeholder: CameraPlaceholder(error: controller.cameraError),
      );
    }
    final placeholder = ThermalPlaceholder(demo: controller.settings.demoMode);
    return RepaintBoundary(
      child: ValueListenableBuilder<ThermalPicture?>(
        valueListenable: controller.pictures,
        builder: (context, picture, _) => FusionView(
          picture: picture,
          paletteIndex: controller.settings.paletteIndex,
          smoothing: controller.settings.smoothing,
          showMarkers: false,
          interactive: false,
          placeholder: placeholder,
        ),
      ),
    );
  }
}

/// Блок подключения: индикаторы обычной камеры и тепловизора.
class AuthStatusRow extends StatelessWidget {
  const AuthStatusRow({super.key, required this.controller});
  final VaultController controller;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        ValueListenableBuilder<FaceObservation?>(
          valueListenable: controller.observations,
          builder: (context, observation, _) => CameraBadge(
            stage: controller.authStage,
            ready: controller.camera.isReady,
            error: controller.cameraError,
            observation: observation,
          ),
        ),
        ThermalLinkBadge(
          status: controller.linkStatus,
          demoMode: controller.settings.demoMode,
        ),
      ],
    );
  }
}

/// Индикатор обычной камеры — в пару к индикатору тепловизора.
class CameraBadge extends StatelessWidget {
  const CameraBadge({
    super.key,
    required this.stage,
    required this.ready,
    this.error,
    this.observation,
  });

  final AuthStage stage;
  final bool ready;
  final String? error;
  final FaceObservation? observation;

  @override
  Widget build(BuildContext context) {
    final (Color color, String label, bool busy) = switch (stage) {
      // Камера работает только на втором этапе — после проверки живости.
      AuthStage.identifying when !ready && error != null =>
        (AppColors.danger, 'Камера: $error', false),
      AuthStage.identifying when !ready => (AppColors.cold, 'Запуск камеры…', true),
      AuthStage.identifying when observation?.usable ?? false =>
        (AppColors.mint, 'Лицо в кадре', false),
      AuthStage.identifying =>
        (AppColors.textDim, observation?.hint ?? 'Ищем лицо', false),
      _ => (AppColors.textFaint, 'Камера — после проверки живости', false),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.32)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: busy
                ? CircularProgressIndicator(strokeWidth: 1.6, color: color)
                : Icon(Icons.photo_camera_outlined, size: 14, color: color),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Заглушка теплового видоискателя, пока тепловизор подключается.
class ThermalPlaceholder extends StatelessWidget {
  const ThermalPlaceholder({super.key, this.demo = false});

  /// Демо-источник: живого потока нет, кадр синтезируется при попытке.
  final bool demo;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.bgAlt,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.thermostat, size: 46, color: AppColors.ember),
            const SizedBox(height: 12),
            Text(
              demo ? 'Демо-источник тепловых кадров' : 'Подключаем тепловизор…',
              style: const TextStyle(fontSize: 13, color: AppColors.textDim),
            ),
            const SizedBox(height: 4),
            Text(
              demo
                  ? 'Кадр синтезируется при попытке'
                  : 'Держите лицо перед задней панелью',
              style: const TextStyle(fontSize: 11.5, color: AppColors.textFaint),
            ),
          ],
        ),
      ),
    );
  }
}
