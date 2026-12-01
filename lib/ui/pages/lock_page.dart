import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/theme.dart';
import '../widgets/auth_viewfinder.dart';
import '../widgets/aurora_background.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';

/// Вход в хранилище. Начальный экран минимальный: видоискатель, состояние
/// подключения и кнопка входа.
///
/// Вход идёт в два этапа: сначала тепловизор по контуру лица проверяет, что
/// перед камерой живой человек, затем обычная камера узнаёт владельца по
/// видеопотоку. Видоискатель показывает тот поток, что сейчас в работе.
class LockPage extends StatefulWidget {
  const LockPage({super.key});

  @override
  State<LockPage> createState() => _LockPageState();
}

class _LockPageState extends State<LockPage> with SingleTickerProviderStateMixin {
  bool _busy = false;
  String? _error;
  LoginOutcome? _outcome;

  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  /// Ссылка берётся заранее: в dispose() обращаться к предкам уже нельзя.
  late final VaultController _controller;

  @override
  void initState() {
    super.initState();
    _controller = context.read<VaultController>();
    // Тепловизор держим подключённым заранее: живость проверяется первой,
    // а подключение модуля — самая долгая часть входа.
    WidgetsBinding.instance.addPostFrameCallback((_) => _controller.startPreview());
  }

  @override
  void dispose() {
    _controller.stopPreview();
    _shake.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final controller = context.read<VaultController>();
    setState(() {
      _busy = true;
      _error = null;
      _outcome = null;
    });

    final outcome = await controller.login();
    if (!mounted) return;

    if (outcome.success) return; // экран сменится сам

    setState(() {
      _busy = false;
      _outcome = outcome;
      _error = outcome.message;
    });
    _shake.forward(from: 0);
  }

  /// Сброс профиля с экрана входа: эталоны стираются и приложение
  /// возвращается к регистрации. Файлы и заметки при этом остаются.
  Future<void> _resetProfile() async {
    final controller = context.read<VaultController>();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Сбросить профиль лица?'),
        content: const Text(
          'Сохранённые эталоны лица будут удалены, и приложение перейдёт '
          'к повторной регистрации. Файлы, заметки и статистика останутся '
          'на месте.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Сбросить',
                style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() {
      _busy = true;
      _error = null;
      _outcome = null;
    });
    await controller.resetProfile();
    if (!mounted) return;
    setState(() => _busy = false);
  }

  String _buttonLabel(AuthStage stage) {
    if (!_busy) return 'Войти';
    return switch (stage) {
      AuthStage.identifying => 'Идентификация…',
      AuthStage.dual => 'Проверяем живость и лицо…',
      AuthStage.liveness => 'Проверка живости…',
      AuthStage.idle => 'Вход…',
    };
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();

    return Scaffold(
      body: AuroraBackground(
        intensity: 0.8,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
            child: Center(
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
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      GlassCard(
                        padding: const EdgeInsets.all(12),
                        child: AuthViewfinder(controller: controller),
                      ),
                      const SizedBox(height: 14),
                      AuthStatusRow(controller: controller),
                      if (_error != null) ...[
                        const SizedBox(height: 14),
                        _ErrorNote(
                          message: _error!,
                          failure: _outcome?.failure,
                        ),
                      ],
                      const SizedBox(height: 16),
                      GradientButton(
                        label: _buttonLabel(controller.authStage),
                        icon: Icons.face_retouching_natural,
                        loading: _busy,
                        onPressed: _busy ? null : _scan,
                      ),
                      const SizedBox(height: 6),
                      TextButton.icon(
                        onPressed: _busy ? null : _resetProfile,
                        icon: const Icon(Icons.restart_alt, size: 18),
                        label: const Text('Сбросить профиль'),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.textDim,
                        ),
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

class _ErrorNote extends StatelessWidget {
  const _ErrorNote({required this.message, this.failure});

  final String message;
  final LoginFailure? failure;

  @override
  Widget build(BuildContext context) {
    final hint = switch (failure) {
      LoginFailure.cameraError =>
        'Разрешите приложению доступ к камере и закройте другие приложения, '
            'которые её используют.',
      LoginFailure.faceMissing =>
        'Смотрите прямо в тыловую камеру с расстояния 30–50 см: лицо должно '
            'занимать заметную часть кадра.',
      LoginFailure.notRecognized =>
        'Геометрия лица не совпала с профилем. Снимите очки и головной убор '
            'и повторите при освещении, похожем на то, что было при регистрации.',
      LoginFailure.notLive =>
        'Тепловизор не увидел живое лицо. Держите телефон так, чтобы лицо '
            'было перед задней панелью, на расстоянии 30–50 см.',
      LoginFailure.sensorError =>
        'Проверьте, что MyFLIR Pro выгружен из памяти: он монопольно '
            'занимает модуль Lepton.',
      LoginFailure.noProfile =>
        'Нажмите «Сбросить профиль» и снимите эталоны лица заново.',
      _ => null,
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.danger.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline, size: 17, color: AppColors.danger),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  message,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.danger,
                    height: 1.35,
                  ),
                ),
                if (hint != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    hint,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textFaint,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
