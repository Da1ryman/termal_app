import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:thermal_app/data/models/bio_template.dart';
import 'package:thermal_app/thermal/recognition_service.dart';
import 'package:thermal_app/thermal/thermal_service.dart';

/// Калибровка: печатает распределения схожести «свой/чужой» и точку EER.
/// Служит и как регрессионный тест разделимости модели.
void main() {
  test('разделимость модели и точка равных ошибок', () {
    final service = RecognitionService();
    final thermal = ThermalService();

    final genuine = <double>[];
    final impostor = <double>[];

    for (var person = 0; person < 12; person++) {
      final seed = 1000 + person * 37;
      final templates = List.generate(
        5,
        (i) => BioTemplate(
          id: 'p$person-$i',
          createdAt: DateTime.now(),
          vector: service.extract(thermal.demoFrame(identitySeed: seed)).vector,
          ambient: 21,
        ),
      );

      for (var i = 0; i < 6; i++) {
        genuine.add(
          service.match(thermal.demoFrame(identitySeed: seed), templates, 0.5).score,
        );
      }
      for (var other = 0; other < 6; other++) {
        final otherSeed = 5000 + other * 91 + person;
        impostor.add(
          service
              .match(thermal.demoFrame(identitySeed: otherSeed), templates, 0.5)
              .score,
        );
      }
    }

    double mean(List<double> v) => v.reduce((a, b) => a + b) / v.length;
    double sd(List<double> v) {
      final m = mean(v);
      return sqrt(v.map((e) => (e - m) * (e - m)).reduce((a, b) => a + b) / v.length);
    }

    var bestT = 0.0;
    var bestGap = 2.0;
    var bestErr = 1.0;
    for (var i = 0; i <= 100; i++) {
      final t = i / 100;
      final far = impostor.where((s) => s >= t).length / impostor.length;
      final frr = genuine.where((s) => s < t).length / genuine.length;
      final gap = (far - frr).abs();
      if (gap < bestGap) {
        bestGap = gap;
        bestT = t;
        bestErr = (far + frr) / 2;
      }
    }

    // ignore: avoid_print
    print('свои:  среднее ${mean(genuine).toStringAsFixed(3)} '
        '± ${sd(genuine).toStringAsFixed(3)} '
        '[${genuine.reduce(min).toStringAsFixed(3)}; '
        '${genuine.reduce(max).toStringAsFixed(3)}]');
    // ignore: avoid_print
    print('чужие: среднее ${mean(impostor).toStringAsFixed(3)} '
        '± ${sd(impostor).toStringAsFixed(3)} '
        '[${impostor.reduce(min).toStringAsFixed(3)}; '
        '${impostor.reduce(max).toStringAsFixed(3)}]');
    // ignore: avoid_print
    print('EER ${(bestErr * 100).toStringAsFixed(1)}% при пороге '
        '${bestT.toStringAsFixed(2)}');

    expect(mean(genuine), greaterThan(mean(impostor) + 0.15),
        reason: 'распределения своих и чужих должны расходиться');
    expect(bestErr, lessThan(0.15), reason: 'EER модели слишком высок');
  });
}
