import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'thermal_frame.dart';

class ThermalException implements Exception {
  ThermalException(this.code, this.message, {this.details});
  final String code;
  final String message;
  final String? details;

  @override
  String toString() => message;
}

/// Доступ к тепловизору FLIR Lepton 3.5 через нативный MethodChannel
/// (см. android/app/src/main/kotlin/.../MainActivity.kt).
///
/// Демо-источник нужен для отладки интерфейса и модели на устройствах
/// без сенсора; он никогда не включается автоматически вместо реального.
class ThermalService {
  static const MethodChannel _channel = MethodChannel('com.example.thermal/channel');
  static const int demoWidth = 160;
  static const int demoHeight = 120;

  /// Снимок с физического сенсора.
  Future<ThermalFrame> capture() async {
    try {
      final result = await _channel.invokeMethod<List<dynamic>>('getThermalSnapshot');
      if (result == null || result.isEmpty) {
        throw ThermalException('EMPTY_FRAME', 'Сенсор вернул пустой кадр');
      }
      return ThermalFrame.fromFlat(
        result.map((e) => (e as num).toDouble()).toList(growable: false),
      );
    } on PlatformException catch (e) {
      throw ThermalException(
        e.code,
        _humanize(e.code, e.message),
        details: e.details?.toString(),
      );
    } on MissingPluginException {
      throw ThermalException(
        'NO_NATIVE',
        'Нативный слой тепловизора недоступен на этой платформе',
      );
    }
  }

  static String _humanize(String code, String? message) {
    switch (code) {
      case 'TIMEOUT':
        return 'Камера не обнаружена за 8 секунд. Проверьте, что MyFLIR Pro '
            'полностью выгружен из памяти.';
      case 'PERMISSION_DENIED':
        return 'Нет разрешения на камеру. Выдайте его и повторите попытку.';
      case 'DISCONNECT_ERROR':
        return 'Сенсор разорвал соединение: ${message ?? ''}';
      case 'CONNECT_ERROR':
        return 'Не удалось подключиться к сенсору: ${message ?? ''}';
      case 'PROCESS_ERROR':
        return 'Ошибка обработки кадра: ${message ?? ''}';
      default:
        return message ?? 'Неизвестная ошибка сенсора ($code)';
    }
  }

  /// Синтетический кадр: фон + тепловой силуэт головы и плеч.
  /// [identitySeed] задаёт «личность» — форму и распределение тепла,
  /// [jitter] — естественный разброс между съёмками одного человека.
  ThermalFrame demoFrame({int identitySeed = 7, double jitter = 1.0}) {
    final rnd = Random(identitySeed);
    final noise = Random();

    final ambient = 21.0 + rnd.nextDouble() * 2 + noise.nextDouble() * 0.4 * jitter;
    final skin = 33.5 + rnd.nextDouble() * 2.0 + (noise.nextDouble() - 0.5) * jitter;

    final cx = demoWidth * (0.5 + (rnd.nextDouble() - 0.5) * 0.08) +
        (noise.nextDouble() - 0.5) * 3 * jitter;
    final cy = demoHeight * (0.44 + (rnd.nextDouble() - 0.5) * 0.08) +
        (noise.nextDouble() - 0.5) * 3 * jitter;
    final rx = demoWidth * (0.17 + rnd.nextDouble() * 0.05);
    final ry = demoHeight * (0.24 + rnd.nextDouble() * 0.06);

    // Индивидуальные тёплые зоны: внутренние уголки глаз, нос, щёки.
    final spots = <List<double>>[
      [cx - rx * 0.45, cy - ry * 0.25, rx * 0.22, 2.2 + rnd.nextDouble()],
      [cx + rx * 0.45, cy - ry * 0.25, rx * 0.22, 2.2 + rnd.nextDouble()],
      [cx, cy + ry * 0.15, rx * 0.20, -1.4 - rnd.nextDouble()],
      [cx - rx * 0.55, cy + ry * 0.35, rx * 0.30, 0.8 + rnd.nextDouble() * 0.8],
      [cx + rx * 0.55, cy + ry * 0.35, rx * 0.30, 0.8 + rnd.nextDouble() * 0.8],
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
