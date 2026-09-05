import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'app/vault_controller.dart';
import 'core/app_logger.dart';
import 'core/theme.dart';
import 'ui/pages/enroll_page.dart';
import 'ui/pages/home_shell.dart';
import 'ui/pages/lock_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLogger.step('MAIN', 'Старт приложения Thermal Vault (режим проверки основного функционала)');
  await initializeDateFormatting('ru');

  final controller = VaultController();
  await controller.init();

  runApp(
    ChangeNotifierProvider<VaultController>.value(
      value: controller,
      child: const ThermalVaultApp(),
    ),
  );
}

class ThermalVaultApp extends StatelessWidget {
  const ThermalVaultApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Thermal Vault',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(),
      themeMode: ThemeMode.dark,
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const _Gate(),
    );
  }
}

/// Маршрутизация по состоянию замка + автоблокировка при уходе в фон.
class _Gate extends StatefulWidget {
  const _Gate();

  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> with WidgetsBindingObserver {
  DateTime? _backgroundedAt;

  @override
  void initState() {
    super.initState();
    AppLogger.step('GATE', 'Инициализация навигационного шлюза _Gate');
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppLogger.step('LIFECYCLE', 'Смена состояния приложения: $state');
    final controller = context.read<VaultController>();
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _backgroundedAt = DateTime.now();
      AppLogger.step('LIFECYCLE', 'Приложение свёрнуто, фиксация времени ухода');
    } else if (state == AppLifecycleState.resumed) {
      final since = _backgroundedAt;
      _backgroundedAt = null;
      if (since == null || !controller.isUnlocked) return;
      final away = DateTime.now().difference(since).inSeconds;
      AppLogger.step('LIFECYCLE', 'Приложение развёрнуто (прошло $away сек, лимит ${controller.settings.autoLockSeconds} сек)');
      if (away >= controller.settings.autoLockSeconds) {
        controller.lock(auto: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.select<VaultController, AppLockState>((c) => c.state);
    AppLogger.step('GATE', 'Переключение экрана на состояние: $state');

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 320),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.02), end: Offset.zero)
              .animate(animation),
          child: child,
        ),
      ),
      child: switch (state) {
        AppLockState.loading => const _Splash(),
        AppLockState.needsEnrollment => const EnrollPage(key: ValueKey('enroll')),
        AppLockState.locked => const LockPage(key: ValueKey('lock')),
        AppLockState.unlocked => const HomeShell(key: ValueKey('home')),
      },
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: CircularProgressIndicator(color: AppColors.ember),
      ),
    );
  }
}
