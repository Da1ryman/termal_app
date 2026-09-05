import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/app_logger.dart';
import '../../core/theme.dart';
import '../widgets/aurora_background.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';

/// Экран первичной настройки хранилища.
/// Позволяет задать пароль и войти в приложение без ожидания физического тепловизора.
class EnrollPage extends StatefulWidget {
  const EnrollPage({super.key});

  @override
  State<EnrollPage> createState() => _EnrollPageState();
}

class _EnrollPageState extends State<EnrollPage> {
  final TextEditingController _passCtrl = TextEditingController(text: '1234');
  final TextEditingController _confirmCtrl = TextEditingController(text: '1234');
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    AppLogger.step('UI', 'Открыт экран EnrollPage (первичная регистрация хранилища)');
    // Камера временно отключена:
    // context.read<VaultController>().startCamera();
  }

  @override
  void dispose() {
    _passCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _createVault() async {
    final p1 = _passCtrl.text.trim();
    final p2 = _confirmCtrl.text.trim();

    if (p1.isEmpty) {
      setState(() => _error = 'Введите пароль');
      return;
    }
    if (p1.length < 3) {
      setState(() => _error = 'Пароль должен быть не менее 3 символов');
      return;
    }
    if (p1 != p2) {
      setState(() => _error = 'Пароли не совпадают');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    final controller = context.read<VaultController>();
    AppLogger.step('ENROLL', 'Создание хранилища с паролем: $p1');
    try {
      await controller.enrollWithPassword(p1);
      AppLogger.success('ENROLL', 'Хранилище создано!');
    } catch (e) {
      AppLogger.err('ENROLL', 'Ошибка создания хранилища', e);
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AuroraBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Создание хранилища',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Задайте пароль для доступа к файлам и заметкам.\n'
                      'Камеры и шифрование временно отключены для проверки функционала.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: AppColors.textDim,
                      ),
                    ),
                    const SizedBox(height: 24),
                    GlassCard(
                      padding: const EdgeInsets.all(20),
                      accent: AppColors.mint,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            height: 100,
                            decoration: BoxDecoration(
                              color: AppColors.surfaceHi.withValues(alpha: 0.3),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: AppColors.stroke),
                            ),
                            child: const Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.shield_rounded,
                                      size: 40, color: AppColors.mint),
                                  SizedBox(height: 8),
                                  Text(
                                    'Первичная настройка',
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
                            controller: _passCtrl,
                            obscureText: true,
                            style: const TextStyle(color: AppColors.text, fontSize: 16),
                            decoration: InputDecoration(
                              labelText: 'Придумайте пароль',
                              hintText: 'Например, 1234',
                              prefixIcon: const Icon(Icons.key, color: AppColors.mint),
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
                                borderSide: const BorderSide(color: AppColors.mint, width: 1.5),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          TextField(
                            controller: _confirmCtrl,
                            obscureText: true,
                            style: const TextStyle(color: AppColors.text, fontSize: 16),
                            decoration: InputDecoration(
                              labelText: 'Подтвердите пароль',
                              hintText: 'Повторите пароль',
                              prefixIcon: const Icon(Icons.check_circle_outline, color: AppColors.mint),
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
                                borderSide: const BorderSide(color: AppColors.mint, width: 1.5),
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
                          const SizedBox(height: 22),
                          GradientButton(
                            label: _busy ? 'Создание…' : 'Создать хранилище и войти',
                            icon: Icons.login,
                            loading: _busy,
                            onPressed: _busy ? null : _createVault,
                          ),
                        ],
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
