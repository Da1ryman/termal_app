import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/app_logger.dart';
import '../../core/theme.dart';
import '../widgets/aurora_background.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';

/// Экран разблокировки хранилища.
/// Поддерживает прямой ввод пароля, а также тестовый вход по термограмме.
/// Камера временно отключена для проверки основного функционала.
class LockPage extends StatefulWidget {
  const LockPage({super.key});

  @override
  State<LockPage> createState() => _LockPageState();
}

class _LockPageState extends State<LockPage> with SingleTickerProviderStateMixin {
  final TextEditingController _passwordController = TextEditingController();
  bool _busy = false;
  String? _error;

  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void initState() {
    super.initState();
    AppLogger.step('UI', 'Открыт экран LockPage (ожидание ввода пароля)');
    // Камера временно закомментирована:
    // WidgetsBinding.instance.addPostFrameCallback((_) => _startCamera());
  }

  @override
  void dispose() {
    _passwordController.dispose();
    _shake.dispose();
    super.dispose();
  }

  Future<void> _submitPassword() async {
    final pass = _passwordController.text.trim();
    if (pass.isEmpty) {
      setState(() => _error = 'Введите пароль');
      _shake.forward(from: 0);
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    final controller = context.read<VaultController>();
    AppLogger.step('LOCK', 'Пользователь нажал Войти', 'пароль: ***');
    final success = await controller.passwordLogin(pass);

    if (!mounted) return;
    if (!success) {
      setState(() {
        _busy = false;
        _error = 'Неверный пароль. Попробуйте еще раз.';
      });
      _shake.forward(from: 0);
    }
  }

  Future<void> _testThermalLogin() async {
    setState(() {
      _busy = true;
      _error = null;
    });

    final controller = context.read<VaultController>();
    AppLogger.step('LOCK', 'Пользователь запустил тестовый тепловой вход');
    final outcome = await controller.thermalLogin();

    if (!mounted) return;
    if (!outcome.success) {
      setState(() {
        _busy = false;
        _error = outcome.message ?? 'Ошибка входа';
      });
      _shake.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AuroraBackground(
        intensity: 0.8,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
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
                          const Icon(Icons.shield_outlined,
                              size: 24, color: AppColors.amber),
                          const SizedBox(width: 10),
                          const Text(
                            'Thermal Vault',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                              color: AppColors.text,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Шифрование отключено для проверки. Введите пароль для входа.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textDim,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 24),
                      GlassCard(
                        padding: const EdgeInsets.all(20),
                        accent: AppColors.amber,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Container(
                              height: 110,
                              decoration: BoxDecoration(
                                color: AppColors.surfaceHi.withValues(alpha: 0.3),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: AppColors.stroke),
                              ),
                              child: const Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.lock_clock_outlined,
                                        size: 42, color: AppColors.amber),
                                    SizedBox(height: 8),
                                    Text(
                                      'Хранилище заблокировано',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textDim,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 20),
                            TextField(
                              controller: _passwordController,
                              obscureText: true,
                              autofocus: true,
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => _submitPassword(),
                              style: const TextStyle(color: AppColors.text, fontSize: 16),
                              decoration: InputDecoration(
                                labelText: 'Пароль',
                                hintText: 'Введите пароль хранилища',
                                prefixIcon: const Icon(Icons.password_outlined, color: AppColors.amber),
                                filled: true,
                                fillColor: AppColors.bgAlt,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: const BorderSide(color: AppColors.stroke),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: const BorderSide(color: AppColors.stroke),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: const BorderSide(color: AppColors.amber, width: 1.5),
                                ),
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
                            const SizedBox(height: 20),
                            GradientButton(
                              label: _busy ? 'Проверка…' : 'Войти в хранилище',
                              icon: Icons.lock_open,
                              loading: _busy,
                              onPressed: _busy ? null : _submitPassword,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextButton.icon(
                        onPressed: _busy ? null : _testThermalLogin,
                        icon: const Icon(Icons.thermostat_outlined, size: 16, color: AppColors.cold),
                        label: const Text(
                          'Тестовый вход по термограмме (мок)',
                          style: TextStyle(fontSize: 12.5, color: AppColors.cold),
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Камеры временно отключены для проверки базовых функций',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11, color: AppColors.textFaint),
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
