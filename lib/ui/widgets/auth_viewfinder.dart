import 'package:flutter/material.dart';

import '../../app/vault_controller.dart';
import '../../core/theme.dart';
import '../../thermal/thermal_service.dart';
import '../../vision/face_identity_service.dart';
import 'camera_viewfinder.dart';
import 'live_picture.dart';
import 'thermal_link_badge.dart';

/// Нажатие на малое окно меняет видоискатели местами.
class AuthViewfinder extends StatefulWidget {
  const AuthViewfinder({super.key, required this.controller});
  final VaultController controller;

  @override
  State<AuthViewfinder> createState() => _AuthViewfinderState();
}

class _AuthViewfinderState extends State<AuthViewfinder> {
  bool _opticalMain = false;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return AspectRatio(
      aspectRatio: 4 / 3,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ValueListenableBuilder<ThermalPicture?>(
          valueListenable: controller.pictures,
          builder: (context, picture, _) {
            Widget pane(bool optical, {required bool small}) {
              final title = optical ? 'Обычная камера' : 'Тепловизор';
              final bytes = optical ? picture?.visualBytes : picture?.bytes;
              final Widget feed;
              if (optical && controller.demoMode && controller.camera.isReady) {
                feed = CameraViewfinder(
                  controller: controller.camera.controller,
                  observations: controller.observations,
                  borderRadius: 0,
                );
              } else if (bytes != null) {
                feed = LivePicture(bytes: bytes, fit: BoxFit.contain);
              } else {
                feed = Center(
                  child: Icon(
                    optical
                        ? Icons.videocam_off_outlined
                        : Icons.thermostat_outlined,
                    color: AppColors.textFaint,
                  ),
                );
              }
              return ColoredBox(
                key: ValueKey(title),
                color: AppColors.bgAlt,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    feed,
                    Positioned(
                      left: 4,
                      bottom: 4,
                      right: 4,
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: small ? 11 : 13,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }

            final action = _opticalMain
                ? 'Увеличить тепловизор'
                : 'Увеличить обычную камеру';
            return Stack(
              fit: StackFit.expand,
              children: [
                pane(_opticalMain, small: false),
                Positioned.fill(
                  top: 8,
                  right: 8,
                  child: Align(
                    alignment: Alignment.topRight,
                    child: FractionallySizedBox(
                      widthFactor: 0.37,
                      child: AspectRatio(
                        aspectRatio: 4 / 3,
                        child: Semantics(
                          button: true,
                          label: action,
                          child: GestureDetector(
                            onTap: () =>
                                setState(() => _opticalMain = !_opticalMain),
                            child: Container(
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                color: Colors.white70,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(7),
                                child: pane(!_opticalMain, small: true),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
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
            ready:
                controller.camera.isReady ||
                controller.lastPicture?.visualBytes != null,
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
      AuthStage.identifying when !ready && error != null => (
        AppColors.danger,
        'Камера: $error',
        false,
      ),
      AuthStage.identifying when !ready => (
        AppColors.cold,
        'Запуск камеры…',
        true,
      ),
      AuthStage.dual || AuthStage.identifying
          when observation?.usable ?? false =>
        (AppColors.mint, 'Лицо в кадре', false),
      AuthStage.dual || AuthStage.identifying => (
        AppColors.textDim,
        observation?.hint ?? 'Ищем лицо',
        false,
      ),
      _ when ready => (AppColors.mint, 'Видеопоток подключён', false),
      _ => (AppColors.textFaint, 'Ожидание камеры', false),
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
