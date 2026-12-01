import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:thermal_app/app/vault_controller.dart';
import 'package:thermal_app/core/theme.dart';
import 'package:thermal_app/ui/pages/enroll_page.dart';
import 'package:thermal_app/ui/pages/home_shell.dart';
import 'package:thermal_app/ui/pages/lock_page.dart';
import 'package:thermal_app/data/models/experiment.dart';
import 'package:thermal_app/ui/pages/experiment_page.dart';
import 'package:thermal_app/ui/pages/new_experiment_page.dart';

class _TempPathProvider extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _TempPathProvider(this.dir);
  final String dir;

  @override
  Future<String?> getApplicationDocumentsPath() async => dir;
}

/// Дымовые проверки интерфейса: экраны собираются без исключений
/// и переполнений вёрстки на экране телефона. Камеры и тепловизора в
/// тестовой среде нет — интерфейс обязан это переживать.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;

  setUpAll(() async {
    await initializeDateFormatting('ru');
  });

  setUp(() {
    temp = Directory.systemTemp.createTempSync('thermal_ui_test');
    PathProviderPlatform.instance = _TempPathProvider(temp.path);
  });

  tearDown(() {
    // Экран регистрации может ещё дописывать контейнер в фоне: на Windows
    // занятый файл удалить нельзя, и это не повод валить тест.
    try {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    } on FileSystemException {
      // временный каталог уберёт система
    }
  });

  /// Готовит контроллер вне фейкового event loop.
  Future<VaultController> prepare(
    WidgetTester tester, {
    bool createVault = false,
  }) async {
    late VaultController controller;
    await tester.runAsync(() async {
      controller = VaultController();
      await controller.init();
      if (createVault) {
        await controller.vault.createVault();
      }
    });
    return controller;
  }

  Future<void> pump(WidgetTester tester, Widget page, VaultController c) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ChangeNotifierProvider<VaultController>.value(
        value: c,
        child: MaterialApp(theme: AppTheme.build(), home: page),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('регистрация профиля собирается и создаёт хранилище',
      (tester) async {
    final c = await prepare(tester);
    expect(c.state, AppLockState.needsEnrollment);

    await pump(tester, const EnrollPage(), c);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Профиль лица'), findsOneWidget);
    expect(find.text('Снять эталон'), findsOneWidget);
  });

  testWidgets('экран входа предлагает вход по лицу', (tester) async {
    final c = await prepare(tester, createVault: true);
    c.vault.lock();
    c.state = AppLockState.locked;

    await pump(tester, const LockPage(), c);

    expect(find.text('Войти'), findsOneWidget);
    final thermal = find.byKey(const ValueKey('Тепловизор'));
    final visible = find.byKey(const ValueKey('Обычная камера'));
    final large = tester.getRect(thermal);
    final small = tester.getRect(visible);
    expect(large.contains(small.center), isTrue);
    expect(large.width, greaterThan(small.width));
    await tester.tap(visible);
    await tester.pump();
    expect(tester.getRect(visible), large);
    expect(tester.getRect(thermal), small);
    await tester.tap(thermal);
    await tester.pump();
    expect(tester.getRect(thermal), large);
    expect(c.previewActive, isTrue);
    expect(find.text('Сбросить профиль'), findsOneWidget);
  });

  testWidgets('разделы приложения открываются на пустом хранилище',
      (tester) async {
    final c = await prepare(tester, createVault: true);
    c.state = AppLockState.unlocked;
    c.sessionStarted = DateTime.now();

    await pump(tester, const HomeShell(), c);

    // Первая вкладка — история опытов.
    expect(find.text('Новый опыт'), findsOneWidget);
    expect(find.textContaining('Опытов пока нет'), findsOneWidget);

    await tester.tap(find.text('Файлы'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Хранилище пустое'), findsOneWidget);

    await tester.tap(find.text('Заметки'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Заметок пока нет'), findsOneWidget);

    await tester.tap(find.text('Настройки'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Входы в хранилище'.toUpperCase()), findsOneWidget);

    await tester.tap(find.text('Модель'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Матрица ошибок'.toUpperCase()), findsOneWidget);
    expect(find.text('FAR'), findsOneWidget);

    await tester.tap(find.text('Защита'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Лицо + термограмма'), findsOneWidget);

    // Раздел камер лежит ниже — прокручиваем, заодно проверяя вёрстку.
    await tester.drag(find.text('Лицо + термограмма'), const Offset(0, -420));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Камера видимого диапазона'), findsOneWidget);
  });

  testWidgets('опыт: создание и страница попыток собираются', (tester) async {
    final c = await prepare(tester, createVault: true);
    c.state = AppLockState.unlocked;
    c.sessionStarted = DateTime.now();

    await pump(tester, const NewExperimentPage(), c);
    expect(find.text('Новый опыт'), findsOneWidget);
    expect(find.text('Снять эталон'), findsOneWidget);

    late Experiment e;
    await tester.runAsync(() async {
      e = await c.createExperiment(name: 'участник 1');
    });
    expect(e.number, 1);

    await pump(tester, ExperimentPage(number: e.number), c);
    expect(find.text('Опыт № 1 · участник 1'), findsOneWidget);
    expect(find.text('Сделать попытку'), findsOneWidget);
    expect(find.text('Добавить эталон'), findsOneWidget);
  });
}
