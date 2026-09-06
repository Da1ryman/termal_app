import 'dart:math';
import 'dart:typed_data';

import '../core/app_logger.dart';
import 'thermal_frame.dart';

class ThermalException implements Exception {
  ThermalException(this.code, this.message, {this.details});
  final String code;
  final String message;
  final String? details;

  @override
  String toString() => message;
}

/// Доступ к тепловизору FLIR Lepton 3.5.
/// Физический вызов нативного слоя временно закомментирован для проверки основного функционала.
class ThermalService {
  // static const MethodChannel _channel = MethodChannel('com.example.thermal/channel');
  static const int demoWidth = 160;
  static const int demoHeight = 120;

  /// Снимок тепловизора (временно возвращает безопасный мок-кадр)
  Future<ThermalFrame> capture() async {
    // ВРЕМЕННО ЗАКОММЕНТИРОВАНО:
    // final result = await _channel.invokeMethod<List<dynamic>>('getThermalSnapshot');
    // if (result == null || result.isEmpty) throw ThermalException('EMPTY_FRAME', '...');
    // return ThermalFrame.fromFlat(...);
    AppLogger.step('THERMAL', 'Физический FLIR отключён: сгенерирован безопасный тестовый кадр');
    return demoFrame();
  }

  /// Синтетический кадр: фон + тепловой силуэт головы и плеч.
  /// [identitySeed] задаёт «личность» — форму и распределение тепла,
  /// [jitter] — естественный разброс между съёмками одного человека.
  ThermalFrame demoFrame({int identitySeed = 7, double jitter = 1.0}) {
    final rnd = Random(identitySeed);
    final noise = Random();

    final ambient = 21.5 + (rnd.nextDouble() - 0.5) * 0.8 + (noise.nextDouble() - 0.5) * 0.2 * jitter;
    // Базовая температура лица у контура: ~32.0°C – 33.0°C
    final skin = 33.3 + (rnd.nextDouble() - 0.5) * 0.4 + (noise.nextDouble() - 0.5) * 0.2 * jitter;

    final cx = demoWidth * (0.5 + (rnd.nextDouble() - 0.5) * 0.05) +
        (noise.nextDouble() - 0.5) * 2 * jitter;
    final cy = demoHeight * (0.44 + (rnd.nextDouble() - 0.5) * 0.05) +
        (noise.nextDouble() - 0.5) * 2 * jitter;
    final rx = demoWidth * (0.17 + rnd.nextDouble() * 0.04);
    final ry = demoHeight * (0.24 + rnd.nextDouble() * 0.05);

    // Анатомически выверенные зоны:
    // 1. Глаза (35.5 - 37.0°C)
    // 2. Нос (28.0 - 32.0°C)
    // 3. Рот и губы (34.5 - 35.5°C)
    // 4. Щёки (32.5 - 34.0°C)
    // 5. Лоб (34.5 - 36.5°C)
    final spots = <List<double>>[
      // Глаз L: +3.1°C -> ~36.4°C
      [cx - rx * 0.45, cy - ry * 0.25, rx * 0.20, 3.1 + (rnd.nextDouble() - 0.5) * 0.3],
      // Глаз R: +3.1°C -> ~36.4°C
      [cx + rx * 0.45, cy - ry * 0.25, rx * 0.20, 3.1 + (rnd.nextDouble() - 0.5) * 0.3],
      // Нос (кончик): -3.2°C -> ~30.1°C (прохладный хрящ)
      [cx, cy + ry * 0.15, rx * 0.20, -3.2 + (rnd.nextDouble() - 0.5) * 0.4],
      // Рот и губы: +1.6°C -> ~34.9°C
      [cx, cy + ry * 0.54, rx * 0.22, 1.6 + (rnd.nextDouble() - 0.5) * 0.3],
      // Щёки L & R: ~33.1°C
      [cx - rx * 0.52, cy + ry * 0.32, rx * 0.26, -0.2 + (rnd.nextDouble() - 0.5) * 0.3],
      [cx + rx * 0.52, cy + ry * 0.32, rx * 0.26, -0.2 + (rnd.nextDouble() - 0.5) * 0.3],
      // Лоб: +2.1°C -> ~35.4°C
      [cx, cy - ry * 0.55, rx * 0.32, 2.1 + (rnd.nextDouble() - 0.5) * 0.4],
    ];

    final data = Float32List(demoWidth * demoHeight);
    for (var y = 0; y < demoHeight; y++) {
      for (var x = 0; x < demoWidth; x++) {
        var t = ambient + (noise.nextDouble() - 0.5) * 0.35;

        final nx = (x - cx) / rx;
        final ny = (y - cy) / ry;
        final r = nx * nx + ny * ny;
        if (r < 1.4) {
          final falloff = exp(-r * 1.6);
          t = ambient + (skin - ambient) * falloff;
        }
        // Плечи.
        final sy = (y - demoHeight * 0.95) / (demoHeight * 0.34);
        final sx = (x - demoWidth * 0.5) / (demoWidth * 0.45);
        final sr = sx * sx + sy * sy;
        if (sr < 1.0) {
          t = max(t, ambient + (skin - 2.5 - ambient) * exp(-sr * 1.2));
        }

        for (final s in spots) {
          final dx = (x - s[0]) / s[2];
          final dy = (y - s[1]) / s[2];
          t += s[3] * exp(-(dx * dx + dy * dy) * 1.1);
        }
        data[y * demoWidth + x] = t;
      }
    }

    return ThermalFrame(
      data: data,
      width: demoWidth,
      height: demoHeight,
      capturedAt: DateTime.now(),
      source: 'demo',
    );
  }
}
