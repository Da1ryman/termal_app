import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/app_logger.dart';
import '../../core/theme.dart';
import '../widgets/aurora_background.dart';
import '../widgets/camera_viewfinder.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';

/// Первый запуск: владелец регистрирует профиль лица.
///
/// Эталоны снимаются по видеопотоку обычной камеры — той же, что потом
/// идентифицирует при входе. Тепловизор здесь не нужен: он проверяет
/// живость уже на входе.
class EnrollPage extends StatefulWidget {
  const EnrollPage({super.key});

  @override
  State<EnrollPage> createState() => _EnrollPageState();
}

class _EnrollPageState extends State<EnrollPage> {
  bool _busy = false;
  String? _error;
  String? _hint;

  /// Ссылка берётся заранее: в dispose() обращаться к предкам уже нельзя.
  late final VaultController _controller;

  @override
  void initState() {
    super.initState();
    _controller = context.read<VaultController>();
    AppLogger.step('UI', 'Экран регистрации профиля лица');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _controller.beginEnrollment();
      _controller.startCamera();
    });
  }

  @override
  void dispose() {
    _controller.stopCamera();
    super.dispose();
  }

  Future<void> _capture() async {
    final controller = context.read<VaultController>();
    setState(() {
      _busy = true;
      _error = null;
      _hint = null;
    });

    try {
      final probe = await controller.enrollFace();
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (!probe.ok) {
          _hint = probe.failureReason;
        } else if (controller.bio.faceCount >= VaultController.requiredSamples) {
          _hint = 'Эталонов достаточно — можно открывать хранилище.';
        } else {
          _hint = 'Эталон принят. Слегка измените положение головы, оставаясь '
              'в анфас, и снимите ещё.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final samples = controller.bio.faceCount;
    final enough = samples >= VaultController.requiredSamples;

    return Scaffold(
      body: AuroraBackground(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Профиль лица',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 25,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Хранилище открывается в два этапа: тепловизор '
                      'подтверждает, что перед ним живой человек, затем обычная '
                      'камера узнаёт вас по лицу. Снимите '
                      '${VaultController.requiredSamples} '
                      'эталонов тыловой камерой — смотрите прямо в объектив '
                      'с расстояния 30–50 см.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: AppColors.textDim,
                      ),
                    ),
                    const SizedBox(height: 18),
                    GlassCard(
                      padding: const EdgeInsets.all(12),
                      accent: enough ? AppColors.mint : AppColors.cold,
                      highlighted: enough,
                      child: Column(
                        children: [
                          CameraViewfinder(
                            controller: controller.camera.controller,
                            observations: controller.observations,
                            placeholder:
                                CameraPlaceholder(error: controller.cameraError),
                          ),
                          const SizedBox(height: 12),
                          FaceHint(observations: controller.observations),
                          const SizedBox(height: 14),
                          _SampleDots(
                            done: samples.clamp(0, VaultController.requiredSamples),
                            total: VaultController.requiredSamples,
                            extra: samples > VaultController.requiredSamples
                                ? samples - VaultController.requiredSamples
                                : 0,
                          ),
                        ],
                      ),
                    ),
                    if (_hint != null) ...[
                      const SizedBox(height: 14),
                      _Note(text: _hint!, color: AppColors.cold),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      _Note(text: _error!, color: AppColors.danger),
                    ],
                    const SizedBox(height: 18),
                    GradientButton(
                      label: samples == 0 ? 'Снять эталон' : 'Снять ещё эталон',
                      icon: Icons.face_retouching_natural,
                      loading: _busy,
                      onPressed: _busy ? null : _capture,
                    ),
                    if (enough) ...[
                      const SizedBox(height: 12),
                      OutlineButton(
                        label: 'Открыть хранилище',
                        icon: Icons.lock_open_rounded,
                        color: AppColors.mint,
                        onPressed: () => controller.finishEnrollment(),
                      ),
                    ],
                    const SizedBox(height: 14),
                    _DemoSwitch(controller: controller),
                    const SizedBox(height: 18),
                    const Text(
                      'Эталоны — это векторы пропорций лица, а не снимки: '
                      'изображения в профиле не сохраняются.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textFaint,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SampleDots extends StatelessWidget {
  const _SampleDots({required this.done, required this.total, this.extra = 0});

  final int done;
  final int total;
  final int extra;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ...List.generate(total, (i) {
          final filled = i < done;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            margin: const EdgeInsets.symmetric(horizontal: 4),
            width: filled ? 28 : 11,
            height: 11,
            decoration: BoxDecoration(
              color: filled ? AppColors.mint : AppColors.surfaceHi,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: filled ? AppColors.mint : AppColors.stroke,
              ),
            ),
          );
        }),
        if (extra > 0) ...[
          const SizedBox(width: 8),
          Text(
            '+$extra',
            style: const TextStyle(fontSize: 12, color: AppColors.mint),
          ),
        ],
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 16, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12.5, color: color, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

/// Если тепловизора нет (эмулятор, другое устройство), живость на входе
/// можно проверять по синтетическим кадрам. Переключатель доступен только
/// здесь, до создания профиля: на экране входа он был бы дырой в защите.
class _DemoSwitch extends StatelessWidget {
  const _DemoSwitch({required this.controller});
  final VaultController controller;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Демо-источник тепловых кадров',
                  style: TextStyle(fontSize: 13, color: AppColors.textDim),
                ),
                SizedBox(height: 2),
                Text(
                  'Для проверки живости без тепловизора',
                  style: TextStyle(fontSize: 11, color: AppColors.textFaint),
                ),
              ],
            ),
          ),
          Switch(
            value: controller.settings.demoMode,
            onChanged: (v) {
              controller.settings.demoMode = v;
              controller.saveSettings();
            },
          ),
        ],
      ),
    );
  }
}
