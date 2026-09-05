import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../thermal/recognition_service.dart';
import '../widgets/aurora_background.dart';
import '../widgets/fusion_view.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';

/// Первый запуск: вместо пароля владелец регистрирует тепловой профиль.
/// Нужно несколько эталонов — модель усредняет их и терпимее относится
/// к ракурсу и температуре помещения.
class EnrollPage extends StatefulWidget {
  const EnrollPage({super.key});

  @override
  State<EnrollPage> createState() => _EnrollPageState();
}

class _EnrollPageState extends State<EnrollPage> {
  /// Пять эталонов — измеренный минимум, при котором владельца
  /// перестаёт отклонять собственная модель.
  static const int requiredSamples = 5;

  bool _busy = false;
  bool _cameraReady = false;
  String? _error;
  String? _hint;
  double _lastQuality = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepare());
  }

  Future<void> _prepare() async {
    final controller = context.read<VaultController>();
    await controller.beginEnrollment();
    final ok = await controller.startCamera();
    if (mounted) setState(() => _cameraReady = ok);
  }

  Future<void> _capture() async {
    final controller = context.read<VaultController>();
    setState(() {
      _busy = true;
      _error = null;
      _hint = null;
    });
    try {
      final capture = await controller.captureAndRemember();
      final signature = controller.recognizer.extract(capture.frame);
      _lastQuality = signature.quality;

      if (signature.quality < 0.35) {
        setState(() {
          _busy = false;
          _hint = 'Кадр не годится для эталона (качество '
              '${Fmt.percent(signature.quality, digits: 0)}). Подойдите ближе, '
              'уберите из кадра горячие предметы и повторите.';
        });
        return;
      }

      await controller.enrollFrame(capture.frame);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _hint = controller.bio.count >= requiredSamples
            ? 'Эталонов достаточно. Можно открывать хранилище.'
            : 'Эталон принят. Слегка поменяйте ракурс и снимите ещё.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  Future<void> _finish() async {
    final controller = context.read<VaultController>();
    await controller.finishEnrollment();
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final samples = controller.bio.count;
    final enough = samples >= requiredSamples;

    return Scaffold(
      body: AuroraBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Тепловой профиль',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 25,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Пароля в приложении нет: хранилище открывает только '
                      'ваша тепловая сигнатура. Снимите пять эталонов — '
                      'камера помогает навестись, распознавание идёт по теплу.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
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
                          FusionView(
                            frame: controller.lastFrame,
                            photo: controller.lastPhoto,
                            preview: controller.lastFrame == null
                                ? controller.camera.controller
                                : null,
                            opacity: controller.settings.fusionOpacity,
                            zoom: controller.settings.thermalZoom,
                            paletteIndex: controller.settings.paletteIndex,
                            smoothing: controller.settings.smoothing,
                            showMarkers: false,
                            interactive: false,
                            placeholder: const _Aim(),
                          ),
                          const SizedBox(height: 14),
                          _SampleDots(
                            done: samples.clamp(0, requiredSamples),
                            total: requiredSamples,
                            extra: samples > requiredSamples
                                ? samples - requiredSamples
                                : 0,
                          ),
                          if (_lastQuality > 0) ...[
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Pill(
                                  'качество кадра '
                                  '${Fmt.percent(_lastQuality, digits: 0)}',
                                  color: _lastQuality >= 0.35
                                      ? AppColors.mint
                                      : AppColors.amber,
                                  icon: Icons.blur_on,
                                ),
                                const SizedBox(width: 8),
                                Pill(
                                  _cameraReady ? 'камера + тепло' : 'только тепло',
                                  color: _cameraReady
                                      ? AppColors.cold
                                      : AppColors.textFaint,
                                  icon: Icons.camera_outlined,
                                ),
                              ],
                            ),
                          ],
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
                      const SizedBox(height: 10),
                      _DemoSwitch(controller: controller),
                    ],
                    const SizedBox(height: 18),
                    GradientButton(
                      label: samples == 0 ? 'Снять эталон' : 'Снять ещё эталон',
                      icon: Icons.camera_outlined,
                      loading: _busy,
                      onPressed: _busy ? null : _capture,
                    ),
                    if (enough) ...[
                      const SizedBox(height: 12),
                      OutlineButton(
                        label: 'Открыть хранилище',
                        icon: Icons.lock_open_rounded,
                        color: AppColors.mint,
                        onPressed: _finish,
                      ),
                    ],
                    const SizedBox(height: 18),
                    const _KeyNotice(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Aim extends StatelessWidget {
  const _Aim();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.bgAlt,
      child: const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.center_focus_weak, size: 44, color: AppColors.textFaint),
            SizedBox(height: 10),
            Text(
              'Лицо в кадре, 30–50 см от устройства',
              style: TextStyle(fontSize: 12.5, color: AppColors.textFaint),
            ),
          ],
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
            margin: const EdgeInsets.symmetric(horizontal: 5),
            width: filled ? 34 : 12,
            height: 12,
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

/// Если тепловизора нет (другое устройство, эмулятор), профиль можно
/// зарегистрировать на синтетических кадрах — но только здесь, до создания
/// профиля: на экране входа такой переключатель был бы дырой в защите.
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
            child: Text(
              'Демо-источник кадров',
              style: TextStyle(fontSize: 13, color: AppColors.textDim),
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

class _KeyNotice extends StatelessWidget {
  const _KeyNotice();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    return Column(
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            const Pill('AES-256-GCM', color: AppColors.mint, icon: Icons.lock),
            Pill(
              controller.vault.deviceKey.isHardwareBacked
                  ? 'Ключ в железе'
                  : 'Ключ на устройстве',
              color: controller.vault.deviceKey.isHardwareBacked
                  ? AppColors.cold
                  : AppColors.amber,
              icon: Icons.memory,
            ),
            const Pill('Только офлайн', color: AppColors.amber, icon: Icons.wifi_off),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Ключ шифрования заворачивает само устройство '
          '(${controller.vault.deviceKey.description}), а распознавание решает, '
          'отдавать ли его приложению. Пароля для восстановления нет: '
          'при сбросе профиля или потере устройства данные не вернуть — '
          '${RecognitionService.maxTemplates > 0 ? 'держите важное в копии' : ''}.',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 11.5,
            color: AppColors.textFaint,
            height: 1.45,
          ),
        ),
      ],
    );
  }
}
