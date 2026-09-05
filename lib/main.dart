import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'app/vault_controller.dart';
import 'core/theme.dart';
import 'ui/pages/enroll_page.dart';
import 'ui/pages/home_shell.dart';
import 'ui/pages/lock_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = context.read<VaultController>();
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _backgroundedAt = DateTime.now();
      // Камеру нельзя удерживать в фоне: система всё равно отберёт её,
      // а видоискатель после возврата останется чёрным.
      controller.stopCamera();
    } else if (state == AppLifecycleState.resumed) {
      final since = _backgroundedAt;
      _backgroundedAt = null;
      if (since == null || !controller.isUnlocked) return;
      final away = DateTime.now().difference(since).inSeconds;
      if (away >= controller.settings.autoLockSeconds) {
        controller.lock(auto: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.select<VaultController, AppLockState>((c) => c.state);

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
