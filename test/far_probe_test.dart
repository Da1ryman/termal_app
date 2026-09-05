import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:thermal_app/data/models/bio_template.dart';
import 'package:thermal_app/thermal/recognition_service.dart';
import 'package:thermal_app/thermal/thermal_service.dart';

/// Разброс качества входа между профилями: важно не среднее по всем
/// регистрациям, а худшая регистрация — именно она портит опыт владельцу.
void main() {
  test('разброс принятия своих между профилями', () {
    final service = RecognitionService();
    final thermal = ThermalService();

    for (final count in [5, 8]) {
      for (final t in [0.95, 0.96]) {
        final ownerRates = <double>[];
        final alienRates = <double>[];

        for (var profile = 0; profile < 20; profile++) {
          final templates = List.generate(
            count,
            (i) => BioTemplate(
              id: 't$i',
              createdAt: DateTime.now(),
              vector: service.extract(thermal.demoFrame(identitySeed: 7)).vector,
              ambient: 21,
            ),
          );
          var accepted = 0;
          for (var i = 0; i < 20; i++) {
            if (service
                .match(thermal.demoFrame(identitySeed: 7), templates, t)
                .accepted) {
              accepted++;
            }
          }
          ownerRates.add(accepted / 20);

          var rejected = 0;
          for (var seed = 4200; seed < 4220; seed++) {
            if (!service
                .match(thermal.demoFrame(identitySeed: seed), templates, t)
                .accepted) {
              rejected++;
            }
          }
          alienRates.add(rejected / 20);
        }

        double mean(List<double> v) => v.reduce((a, b) => a + b) / v.length;
        // ignore: avoid_print
        print('эталонов $count, порог $t: свои '
            '${(mean(ownerRates) * 100).toStringAsFixed(0)}% '
            '(худший профиль ${(ownerRates.reduce(min) * 100).toStringAsFixed(0)}%), '
            'чужие отклонены ${(mean(alienRates) * 100).toStringAsFixed(0)}% '
            '(худший ${(alienRates.reduce(min) * 100).toStringAsFixed(0)}%)');
      }
    }
    expect(true, isTrue);
  });
}
