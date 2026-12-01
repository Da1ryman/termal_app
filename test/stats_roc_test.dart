import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:thermal_app/data/models/stats.dart';
import 'package:thermal_app/data/repositories/stats_repository.dart';
import 'package:thermal_app/data/vault_service.dart';

class _MemoryVault extends VaultService {
  @override
  Future<void> writeJson(String name, Object? value) async {}
}

void main() {
  test(
    'login aggregates handle empty history and intervening failures',
    () async {
      final stats = StatsRepository(_MemoryVault());
      expect(stats.lastLogin, isNull);
      expect(stats.previousLogin, isNull);
      expect(stats.avgUnlockMs, 0);
      expect(stats.avgAcceptedScore, 0);
      final first = DateTime(2026);
      await stats.batch(() async {
        for (var i = 0; i < 5; i++) {
          await stats.addLogin(
            LoginEvent(
              timestamp: first.add(Duration(minutes: i)),
              method: AuthMethod.faceThermal,
              success: i == 1 || i == 3,
              latencyMs: i * 10,
            ),
          );
        }
      });
      expect(stats.lastLogin, first.add(const Duration(minutes: 3)));
      expect(stats.previousLogin, first.add(const Duration(minutes: 1)));
      expect(stats.avgUnlockMs, 20);
    },
  );

  test(
    'ROC matches direct counting including ties and non-finite scores',
    () async {
      final random = Random(42);
      final genuine = [
        0.5,
        1.0,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        for (var i = 0; i <= 60; i++) 0.5 + 0.5 * i / 60,
        for (var i = 0; i < 200; i++) random.nextDouble(),
      ];
      final impostor = [...genuine.reversed, 0.75, 0.75];
      final stats = StatsRepository(_MemoryVault());
      await stats.batch(() async {
        for (final label in [
          RecognitionLabel.genuine,
          RecognitionLabel.impostor,
        ]) {
          for (final score
              in label == RecognitionLabel.genuine ? genuine : impostor) {
            await stats.addRecognition(
              RecognitionEvent(
                timestamp: DateTime(2026),
                score: score,
                threshold: 0.95,
                accepted: score >= 0.95,
                latencyMs: 1,
                ambient: 20,
                quality: 1,
                label: label,
              ),
            );
          }
        }
      });
      final metrics = stats.metrics(threshold: 0.95, templateCount: 3);
      expect(metrics.roc, hasLength(61));
      for (final point in metrics.roc) {
        expect(
          point.far,
          impostor.where((s) => s >= point.threshold).length / impostor.length,
        );
        expect(
          point.frr,
          genuine.where((s) => s < point.threshold).length / genuine.length,
        );
      }
      expect(
        StatsRepository(
          _MemoryVault(),
        ).metrics(threshold: 0.95, templateCount: 0).roc,
        isEmpty,
      );
    },
  );
}
