import 'dart:async';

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

/// Единственный вход: термограмма, совмещённая с камерой.
/// Камера показывает, куда наведено устройство; решение принимает
/// модель по тепловому кадру.
class LockPage extends StatefulWidget {
  const LockPage({super.key});

  @override
  State<LockPage> createState() => _LockPageState();
}

class _LockPageState extends State<LockPage> with SingleTickerProviderStateMixin {
  bool _scanning = false;
  bool _cameraReady = false;
  String? _error;
  RecognitionResult? _result;
  Timer? _ticker;

  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _startCamera());
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && context.read<VaultController>().vault.lockout.isLocked) {
        setState(() {});
      }
    });
  }

  Future<void> _startCamera() async {
    final ok = await context.read<VaultController>().startCamera();
    if (mounted) setState(() => _cameraReady = ok);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _shake.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final controller = context.read<VaultController>();
    setState(() {
      _scanning = true;
      _error = null;
      _result = null;
    });

    final outcome = await controller.thermalLogin();
    if (!mounted) return;

    if (outcome.success) return; // экран сменится сам

    setState(() {
      _scanning = false;
      _result = outcome.result;
      _error = outcome.message;
    });
    if (outcome.failure == LoginFailure.notRecognized) {
      _shake.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final lockout = controller.vault.lockout;
    final blocked = lockout.isLocked;
    final result = _result;

    return Scaffold(
      body: AuroraBackground(
        intensity: 0.8,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: AnimatedBuilder(
                  animation: _shake,
                  builder: (context, child) {
                    final dx = _shake.isAnimating
                        ? 10 *
                            (1 - _shake.value) *
                            ((_shake.value * 24).floor().isEven ? 1 : -1)
                        : 0.0;
                    return Transform.translate(offset: Offset(dx, 0), child: child);
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.shield_moon_outlined,
                              size: 20, color: AppColors.amber),
                          const SizedBox(width: 10),
                          const Text(
                            'Thermal Vault',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                              color: AppColors.text,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _scanning
                            ? 'Снимаем тепловой портрет…'
                            : 'Наведите камеру на себя и подтвердите личность',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textDim,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 16),
                      GlassCard(
                        padding: const EdgeInsets.all(12),
                        accent: result == null
                            ? AppColors.cold
                            : (result.accepted ? AppColors.mint : AppColors.danger),
                        highlighted: result != null,
                        child: Column(
                          children: [
                            Stack(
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
                                  placeholder: _ScanPlaceholder(
                                    cameraReady: _cameraReady,
                                  ),
                                ),
                                if (_scanning)
                                  const Positioned.fill(
                                    child: IgnorePointer(child: _ScanSweep()),
                                  ),
                              ],
                            ),
                            if (result != null) ...[
                              const SizedBox(height: 14),
                              _ScoreBar(result: result),
                            ],
                          ],
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            const Icon(Icons.error_outline,
                                size: 16, color: AppColors.danger),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _error!,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppColors.danger,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (blocked) ...[
                        const SizedBox(height: 14),
                        _LockoutBanner(remaining: lockout.remaining),
                      ],
                      const SizedBox(height: 16),
                      GradientButton(
                        label: blocked
                            ? 'Вход заблокирован'
                            : (_scanning ? 'Сканирование…' : 'Войти по термограмме'),
                        icon: Icons.face_retouching_natural,
                        loading: _scanning,
                        onPressed: blocked || _scanning ? null : _scan,
                      ),
                      const SizedBox(height: 16),
                      _Footer(
                        attempts: lockout.failedAttempts,
                        cameraReady: _cameraReady,
                        protection: controller.vault.protectionDescription,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScanPlaceholder extends StatelessWidget {
  const _ScanPlaceholder({required this.cameraReady});
  final bool cameraReady;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.bgAlt,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              cameraReady ? Icons.center_focus_weak : Icons.videocam_off_outlined,
              size: 44,
              color: AppColors.textFaint,
            ),
            const SizedBox(height: 10),
            Text(
              cameraReady
                  ? 'Видоискатель запускается…'
                  : 'Камера недоступна — вход только по теплу',
              style: const TextStyle(fontSize: 12.5, color: AppColors.textFaint),
            ),
          ],
        ),
      ),
    );
  }
}

/// Полоса сканирования поверх видоискателя.
class _ScanSweep extends StatefulWidget {
  const _ScanSweep();

  @override
  State<_ScanSweep> createState() => _ScanSweepState();
}

class _ScanSweepState extends State<_ScanSweep>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Align(
        alignment: Alignment(0, _c.value * 2 - 1),
        child: Container(
          height: 2.5,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                AppColors.cold.withValues(alpha: 0),
                AppColors.cold,
                AppColors.cold.withValues(alpha: 0),
              ],
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.cold.withValues(alpha: 0.5),
                blurRadius: 12,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Полоска схожести с отметкой порога — видно, насколько близко решение.
class _ScoreBar extends StatelessWidget {
  const _ScoreBar({required this.result});
  final RecognitionResult result;

  @override
  Widget build(BuildContext context) {
    final ok = result.accepted;
    final color = ok ? AppColors.mint : AppColors.danger;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(ok ? Icons.check_circle : Icons.cancel, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                ok ? 'Владелец подтверждён' : 'Совпадение не найдено',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ),
            Text(
              Fmt.percent(result.score),
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.text,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, c) {
            final w = c.maxWidth;
            return SizedBox(
              height: 20,
              child: Stack(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      height: 8,
                      width: w,
                      decoration: BoxDecoration(
                        color: AppColors.surfaceHi,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: result.score.clamp(0.0, 1.0)),
                      duration: const Duration(milliseconds: 600),
                      curve: Curves.easeOutCubic,
                      builder: (context, t, _) => Container(
                        height: 8,
                        width: w * t,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [color.withValues(alpha: 0.5), color],
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: (w * result.threshold - 1).clamp(0.0, w - 2),
                    top: 0,
                    bottom: 0,
                    child: Container(width: 2, color: AppColors.amber),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Pill('порог ${Fmt.percent(result.threshold, digits: 0)}',
                color: AppColors.amber),
            const SizedBox(width: 8),
            Pill('качество ${Fmt.percent(result.signature.quality, digits: 0)}',
                color: AppColors.cold),
            const Spacer(),
            Text(
              '${result.latencyMs} мс',
              style: const TextStyle(fontSize: 11.5, color: AppColors.textFaint),
            ),
          ],
        ),
      ],
    );
  }
}

class _LockoutBanner extends StatelessWidget {
  const _LockoutBanner({required this.remaining});
  final Duration remaining;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.danger.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          const Icon(Icons.timer_outlined, size: 17, color: AppColors.danger),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Следующая попытка через ${Fmt.duration(remaining)}',
              style: const TextStyle(fontSize: 12.5, color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.attempts,
    required this.cameraReady,
    required this.protection,
  });

  final int attempts;
  final bool cameraReady;
  final String protection;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            Pill(
              cameraReady ? 'камера + тепло' : 'только тепло',
              color: cameraReady ? AppColors.cold : AppColors.textFaint,
              icon: Icons.camera_outlined,
            ),
            if (attempts > 0)
              Pill(
                'неудачных подряд: $attempts',
                color: AppColors.amber,
                icon: Icons.warning_amber_rounded,
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Ключ хранилища: $protection',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 11, color: AppColors.textFaint),
        ),
      ],
    );
  }
}
