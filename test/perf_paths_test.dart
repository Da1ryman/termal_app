import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:thermal_app/core/thermal_palette.dart';
import 'package:thermal_app/data/models/stats.dart';
import 'package:thermal_app/data/repositories/stats_repository.dart';
import 'package:thermal_app/data/vault_service.dart';
import 'package:thermal_app/thermal/thermal_frame.dart';

class _TempPathProvider extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _TempPathProvider(this.dir);
  final String dir;

  @override
  Future<String?> getApplicationDocumentsPath() async => dir;
}

ThermalFrame _frame(Float32List data, int w, int h) => ThermalFrame(
      data: data,
      width: w,
      height: h,
      capturedAt: DateTime(2026),
    );

AuthAttempt _attempt(int experiment, int no, {bool ok = true}) => AuthAttempt(
      mode: AttemptMode.experiment,
      experiment: experiment,
      attempt: no,
      timestamp: DateTime(2026, 1, 1, 0, 0, no),
      scenario: ExperimentScenario.owner,
      outcome: ok ? AttemptOutcome.accepted : AttemptOutcome.notLive,
      identityThreshold: 0.95,
      templateCount: 5,
      templateSource: TemplateSource.profile,
      faceFound: true,
      framesSeen: 5,
      framesUsed: 5,
      faceSize: 0.3,
      yaw: 0,
      pitch: 0,
      roll: 0,
      identityMs: 10,
      livenessChecked: true,
      thermalSource: 'demo',
      thermalFaceFound: true,
      thermalZones: const [],
      livenessPassed: ok,
      livenessMs: 10,
      totalMs: 20,
      reason: '',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ThermalFrame', () {
    test('медиана выбором совпадает с медианой сортировкой', () {
      final rnd = Random(3);
      for (final n in [1, 2, 3, 10, 101, 1000, 19200]) {
        final data = Float32List.fromList(
          // Есть и повторы: на кадрах много одинаковых значений.
          List.generate(n, (_) => (rnd.nextInt(400) / 10) + 15),
        );
        final sorted = Float32List.fromList(data)..sort();
        final frame = _frame(data, n, 1);
        expect(frame.medianTemp, sorted[n ~/ 2], reason: 'n=$n');
        // Сам кадр выбор не трогает.
        expect(frame.data, orderedEquals(data));
      }
    });

    test('min/max/avg и положения экстремумов за один проход', () {
      final data = Float32List.fromList([5, 1, 9, 1, 9, 3]);
      final frame = _frame(data, 3, 2);
      expect(frame.minTemp, 1);
      expect(frame.maxTemp, 9);
      expect(frame.minIndex, 1, reason: 'первый из равных минимумов');
      expect(frame.maxIndex, 2, reason: 'первый из равных максимумов');
      expect(frame.avgTemp, closeTo(28 / 6, 1e-9));
    });

    test('сериализация туда и обратно сохраняет пиксели', () {
      final rnd = Random(1);
      final data = Float32List.fromList(List.generate(12, (_) => rnd.nextDouble() * 40));
      final frame = _frame(data, 4, 3);
      final parsed = ThermalFrame.tryParse(frame.toBytes())!;
      expect(parsed.data, orderedEquals(data));
      expect(parsed.width, 4);
      expect(parsed.height, 3);
    });
  });

  test('палитра раскрашивает так же, как прежняя формула', () {
    final rnd = Random(5);
    final data = Float32List.fromList(List.generate(5000, (_) => rnd.nextDouble() * 20 + 20));
    final frame = _frame(data, 100, 50);
    for (final palette in ThermalPalette.all) {
      final lut = palette.lut();
      final pixels = palette.colorize(data, 5000, frame.minTemp, frame.span);
      var mismatches = 0;
      for (var i = 0; i < data.length; i++) {
        final norm = ((data[i] - frame.minTemp) / frame.span).clamp(0.0, 1.0);
        if (pixels[i] != lut[(norm * 255).round()]) mismatches++;
      }
      // Допустимы лишь редкие расхождения на границе округления.
      expect(mismatches, lessThan(5), reason: palette.name);
    }
  });

  group('Хранилище', () {
    late Directory temp;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('thermal_perf_test');
      PathProviderPlatform.instance = _TempPathProvider(temp.path);
    });

    tearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } on FileSystemException {
        // временный каталог уберёт система
      }
    });

    test('параллельные записи раздела сливаются, на диске последняя', () async {
      final vault = VaultService();
      await vault.init();
      await vault.createVault();

      await Future.wait([
        for (var i = 0; i < 20; i++) vault.writeJson('probe', {'n': i}),
      ]);
      expect(await vault.readJson('probe'), {'n': 19});
      expect(File('${vault.root.path}/probe.json.tmp').existsSync(), isFalse);
    });

    test('пакет статистики пишет один раз и попадает на диск', () async {
      final vault = VaultService();
      await vault.init();
      await vault.createVault();
      final stats = StatsRepository(vault);
      await stats.load();

      await stats.batch(() async {
        await stats.addAttempt(_attempt(1, 1));
        await stats.addAttempt(_attempt(1, 2, ok: false));
        await stats.addAttempt(_attempt(2, 1));
        // Внутри пакета на диск ещё ничего не ушло.
        expect(await vault.readJson('stats'), isNull);
      });

      final reloaded = StatsRepository(vault);
      await reloaded.load();
      expect(reloaded.attempts.length, 3);
      expect(reloaded.attemptSummary(1), (total: 2, accepted: 1));
      expect(reloaded.nextAttemptNo(1), 3);
      expect(reloaded.nextAttemptNo(3), 1);
      expect(reloaded.attemptedExperiments.toSet(), {1, 2});
    });
  });
}
