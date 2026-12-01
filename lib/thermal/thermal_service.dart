import 'dart:math';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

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

/// Доступ к тепловизору FLIR Lepton 3.5 через нативный слой
/// (android/app/src/main/kotlin/.../MainActivity.kt, метод getThermalSnapshot).
///
/// Кадр видоискателя: изображение, уже отрисованное FLIR SDK.
class ThermalPicture {
  const ThermalPicture({
    required this.bytes,
    required this.width,
    required this.height,
    required this.hasTemperatures,
    this.visualBytes,
  });

  /// JPEG-кадр.
  final Uint8List bytes;
  /// JPEG видимого диапазона, если SDK приложил его к этому же кадру.
  final Uint8List? visualBytes;
  final int width;
  final int height;

  /// Были ли у этого кадра пригодные температуры. Если нет — показывать
  /// картинку можно, а измерять по ней нельзя.
  final bool hasTemperatures;

  double get aspectRatio => height == 0 ? 3 / 4 : width / height;

  factory ThermalPicture.fromMap(Map<dynamic, dynamic> map) {
    final bytes = map['bytes'];
    if (bytes is! Uint8List) {
      throw ThermalException('BAD_FRAME', 'Кадр видоискателя без изображения');
    }
    return ThermalPicture(
      bytes: bytes,
      visualBytes: switch (map['visualBytes']) {
        Uint8List data when data.isNotEmpty => data,
        _ => null,
      },
      width: (map['width'] as num?)?.toInt() ?? 0,
      height: (map['height'] as num?)?.toInt() ?? 0,
      hasTemperatures: map['hasTemperatures'] as bool? ?? false,
    );
  }
}

/// Этап подключения к тепловизору.
enum ThermalLinkStage {
  idle,
  searching,
  found,
  connecting,
  subscribing,
  retrying,
  live,
  error,
}

/// Состояние связи с сенсором для индикатора в интерфейсе.
class ThermalLinkStatus {
  const ThermalLinkStatus(this.stage, {this.device, this.message});

  final ThermalLinkStage stage;

  /// Имя найденного модуля, например «BL9000 Pro».
  final String? device;
  final String? message;

  static const ThermalLinkStatus idle = ThermalLinkStatus(ThermalLinkStage.idle);

  bool get isLive => stage == ThermalLinkStage.live;
  bool get isBusy =>
      stage == ThermalLinkStage.searching ||
      stage == ThermalLinkStage.found ||
      stage == ThermalLinkStage.connecting ||
      stage == ThermalLinkStage.subscribing ||
      stage == ThermalLinkStage.retrying;

  /// Короткая подпись для индикатора.
  String get label {
    switch (stage) {
      case ThermalLinkStage.idle:
        return 'Сенсор не опрашивается';
      case ThermalLinkStage.searching:
        return 'Поиск тепловизора…';
      case ThermalLinkStage.found:
        return 'Модуль найден${device == null ? '' : ': $device'}';
      case ThermalLinkStage.connecting:
        return 'Подключение к модулю…';
      case ThermalLinkStage.subscribing:
        return 'Запуск потока кадров…';
      case ThermalLinkStage.retrying:
        return message ?? 'Повторное подключение…';
      case ThermalLinkStage.live:
        return 'Поток идёт${device == null ? '' : ' · $device'}';
      case ThermalLinkStage.error:
        return message ?? 'Нет связи с тепловизором';
    }
  }

  factory ThermalLinkStatus.fromMap(Map<dynamic, dynamic> map) {
    final raw = map['stage'] as String? ?? 'idle';
    final stage = ThermalLinkStage.values.firstWhere(
      (s) => s.name == raw,
      orElse: () => ThermalLinkStage.idle,
    );
    final rawMessage = map['message'] as String?;
    return ThermalLinkStatus(
      stage,
      device: map['device'] as String?,
      message: stage == ThermalLinkStage.error && rawMessage != null
          ? ThermalService.describe(rawMessage)
          : rawMessage,
    );
  }
}

class ThermalService {
  bool get isSupported => !kIsWeb && Platform.isAndroid;
  static const MethodChannel _channel =
      MethodChannel('com.example.thermal/channel');
  static const EventChannel _frameChannel =
      EventChannel('com.example.thermal/frames');

  static const int demoWidth = 160;
  static const int demoHeight = 120;

  Stream<dynamic>? _events;

  /// Общий поток событий сенсора: кадры видоискателя и смена статуса связи.
  /// Соединение с тепловизором держится, пока на него кто-то подписан.
  Stream<dynamic> get _rawEvents =>
      _events ??= _frameChannel.receiveBroadcastStream().asBroadcastStream();

  /// Живой видоискатель: готовые кадры тепловизора, ~10 к/с.
  ///
  /// Картинку отдаёт сам FLIR SDK (`ThermalImage.getImage()`), а не палитра
  /// поверх температур: радиометрия на этом модуле часто приходит пустой,
  /// изображение при этом нормальное.
  Stream<ThermalPicture> get preview => _rawEvents
      .where((e) => e is Map && e['event'] != 'status')
      .map((e) => ThermalPicture.fromMap(e as Map));

  /// Состояние связи с тепловизором — для индикатора на экране.
  Stream<ThermalLinkStatus> get link => _rawEvents
      .where((e) => e is Map && e['event'] == 'status')
      .map((e) => ThermalLinkStatus.fromMap(e as Map));

  /// Явно поднять соединение (например, при входе на экран с видоискателем).
  /// Возвращает false, если сенсор не отозвался.
  Future<bool> startStream() async {
    try {
      return await _channel.invokeMethod<bool>('startThermalStream') ?? false;
    } on PlatformException catch (e) {
      AppLogger.err('THERMAL', _humanize(e.code, e.message), e.details);
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> stopStream() async {
    try {
      await _channel.invokeMethod<void>('stopThermalStream');
    } catch (_) {
      // Отключение — операция «на всякий случай», её отказ не важен.
    }
  }

  /// Снимок с физического сенсора в полном разрешении.
  Future<ThermalFrame> capture() async {
    AppLogger.step('THERMAL', 'Запрос кадра у FLIR Lepton...');
    try {
      final result = await _channel
          .invokeMapMethod<String, dynamic>('getThermalSnapshot');
      if (result == null) {
        throw ThermalException('EMPTY_FRAME', 'Сенсор вернул пустой кадр');
      }
      final frame = _decode(result);
      AppLogger.success(
        'THERMAL',
        'Кадр получен: ${frame.width}x${frame.height}, '
        '${frame.minTemp.toStringAsFixed(1)}..${frame.maxTemp.toStringAsFixed(1)} °C',
      );
      return frame;
    } on PlatformException catch (e) {
      final message = _humanize(e.code, e.message);
      AppLogger.err('THERMAL', message, e.details);
      throw ThermalException(e.code, message, details: e.details?.toString());
    } on MissingPluginException {
      const message =
          'Нативный слой тепловизора недоступен на этой платформе. '
          'Приложение рассчитано на устройство со встроенным FLIR Lepton.';
      AppLogger.err('THERMAL', message, 'MissingPluginException');
      throw ThermalException('NO_NATIVE', message);
    }
  }

  /// Разбор кадра из нативного слоя: {width, height, data}.
  /// `data` приходит как Float64List (снимок) или Float32List (видоискатель).
  static ThermalFrame _decode(dynamic event, {String source = 'sensor'}) {
    if (event is! Map) {
      throw ThermalException('BAD_FRAME', 'Неожиданный формат кадра: $event');
    }
    final width = (event['width'] as num?)?.toInt() ?? 0;
    final height = (event['height'] as num?)?.toInt() ?? 0;
    final raw = event['data'];

    final Float32List data;
    if (raw is Float32List) {
      data = raw;
    } else if (raw is Float64List) {
      data = Float32List(raw.length);
      for (var i = 0; i < raw.length; i++) {
        data[i] = raw[i];
      }
    } else if (raw is List) {
      data = Float32List(raw.length);
      for (var i = 0; i < raw.length; i++) {
        data[i] = (raw[i] as num).toDouble();
      }
    } else {
      throw ThermalException('BAD_FRAME', 'Кадр без данных');
    }

    if (data.isEmpty || width <= 0 || height <= 0 ||
        data.length < width * height) {
      throw ThermalException(
        'EMPTY_FRAME',
        'Сенсор вернул некорректный кадр (${width}x$height, ${data.length})',
      );
    }

    return ThermalFrame(
      data: data,
      width: width,
      height: height,
      capturedAt: DateTime.now(),
      source: source,
    );
  }

  /// Сообщение об ошибке из нативного слоя уже человекочитаемо —
  /// метод оставлен точкой расширения для будущих кодов.
  static String describe(String message) => message;

  static String _humanize(String code, String? message) {
    switch (code) {
      case 'TIMEOUT':
        return 'Камера не ответила. Убедитесь, что штатное приложение '
            'MyFLIR Pro полностью выгружено из памяти — оно монопольно '
            'держит шину связи с модулем Lepton.';
      case 'PERMISSION_DENIED':
        return 'Нет разрешения на камеру: выдайте его в системном диалоге '
            'и повторите попытку.';
      case 'DISCONNECT_ERROR':
        return 'Сенсор разорвал соединение: ${message ?? ''}';
      case 'CONNECT_ERROR':
        return 'Не удалось подключиться к сенсору: ${message ?? ''}';
      case 'SCAN_ERROR':
        return 'Не удалось начать поиск сенсора: ${message ?? ''}';
      case 'PROCESS_ERROR':
        return 'Ошибка обработки кадра: ${message ?? ''}';
      default:
        return message ?? 'Неизвестная ошибка тепловизора ($code)';
    }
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
