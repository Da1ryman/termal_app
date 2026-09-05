import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:thermal_app/data/models/bio_template.dart';
import 'package:thermal_app/thermal/recognition_service.dart';
import 'package:thermal_app/thermal/thermal_frame.dart';
import 'package:thermal_app/thermal/thermal_service.dart';

/// Проверки модели распознавания на синтетических «личностях»:
/// один и тот же seed = один человек с естественным разбросом съёмок,
/// разные seed = разные люди.
void main() {
  final service = RecognitionService();
  final thermal = ThermalService();

  List<BioTemplate> enroll(int seed, int count) => List.generate(
        count,
        (i) => BioTemplate(
          id: 'tpl-$seed-$i',
          createdAt: DateTime.now(),
          vector: service.extract(thermal.demoFrame(identitySeed: seed)).vector,
          ambient: 21,
        ),
      );

  group('RecognitionService', () {
    test('вектор признаков имеет заявленную размерность и норму 1', () {
      final signature = service.extract(thermal.demoFrame());
      expect(signature.vector.length, RecognitionService.vectorDim);

      final norm = signature.vector.fold<double>(0, (s, v) => s + v * v);
      expect(norm, closeTo(1.0, 1e-6));
    });

    test('кадр с человеком получает приемлемое качество', () {
      final signature = service.extract(thermal.demoFrame());
      expect(signature.quality, greaterThan(0.25));
      expect(signature.roiFill, greaterThan(0));
    });

    test('свой распознаётся, чужой отклоняется', () {
      final templates = enroll(7, 5);

      // Отдельный кадр своего иногда не проходит порог (FRR ~14% на пяти
      // эталонах), поэтому проверяется доля принятых, а не один снимок.
      var accepted = 0;
      for (var i = 0; i < 10; i++) {
        if (service
            .match(thermal.demoFrame(identitySeed: 7), templates, 0.96)
            .accepted) {
          accepted++;
        }
      }
      expect(accepted, greaterThanOrEqualTo(6),
          reason: 'из 10 своих принято $accepted');

      // FAR модели не равен нулю: на измерениях чужие отклоняются в 90–94%
      // случаев, поэтому проверяется доля отказов, а не каждый снимок.
      var rejected = 0;
      for (var seed = 100; seed < 112; seed++) {
        final other =
            service.match(thermal.demoFrame(identitySeed: seed), templates, 0.96);
        if (!other.accepted) rejected++;
      }
      expect(rejected, greaterThanOrEqualTo(7),
          reason: 'из 12 чужих отклонено $rejected');
    });

    test('схожесть со своим выше, чем с чужим', () {
      final templates = enroll(21, 4);
      final own = service.match(thermal.demoFrame(identitySeed: 21), templates, 0.96);
      final alien = service.match(thermal.demoFrame(identitySeed: 555), templates, 0.96);
      expect(own.score, greaterThan(alien.score));
    });

    test('без шаблонов решение всегда отрицательное', () {
      final result = service.match(thermal.demoFrame(), const [], 0.96);
      expect(result.accepted, isFalse);
      expect(result.score, 0);
    });
  });

  group('ThermalFrame', () {
    test('бинарная сериализация сохраняет кадр', () {
      final frame = thermal.demoFrame();
      final restored = ThermalFrame.tryParse(frame.toBytes());

      expect(restored, isNotNull);
      expect(restored!.width, frame.width);
      expect(restored.height, frame.height);
      expect(restored.data.length, frame.data.length);
      expect(restored.maxTemp, closeTo(frame.maxTemp, 1e-4));
    });

    test('плоский список 640x480 разбирается как кадр FLIR', () {
      final frame = ThermalFrame.fromFlat(List<double>.filled(307200, 25));
      expect(frame.width, 640);
      expect(frame.height, 480);
      expect(frame.avgTemp, 25);
    });

    test('мусорные байты не разбираются', () {
      expect(ThermalFrame.tryParse(Uint8List.fromList([1, 2, 3, 4, 5])), isNull);
    });
  });
}
