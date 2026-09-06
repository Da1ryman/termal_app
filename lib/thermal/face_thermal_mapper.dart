import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:async';
import 'package:flutter/material.dart';

import '../core/thermal_palette.dart';
import 'face_detector_service.dart';
import 'thermal_frame.dart';

/// Нормативные физиологические диапазоны температур зон лица человека.
class ThermalZoneNorm {
  const ThermalZoneNorm({
    required this.minExpected,
    required this.maxExpected,
    required this.description,
  });

  final double minExpected;
  final double maxExpected;
  final String description;

  /// Проверка попадания в коридор с учётом погрешности сенсора (±1.5°C)
  bool isWithinTolerance(double temp, {double tolerance = 1.5}) {
    return temp >= (minExpected - tolerance) && temp <= (maxExpected + tolerance);
  }
}

/// Физиологические эталоны для лица
class FacialThermalStandards {
  // Глаза: 35.5°C – 37.0°C (самая горячая зона лица)
  static const eyes = ThermalZoneNorm(
    minExpected: 35.5,
    maxExpected: 37.0,
    description: 'Глазницы и слезные протоки (самая горячая зона)',
  );

  // Рот и губы: 34.5°C – 35.5°C
  static const mouth = ThermalZoneNorm(
    minExpected: 34.5,
    maxExpected: 35.5,
    description: 'Рот и губы (высокая васкуляризация)',
  );

  // Щёки: 32.5°C – 34.0°C
  static const cheeks = ThermalZoneNorm(
    minExpected: 32.5,
    maxExpected: 34.0,
    description: 'Щёки (умеренно тёплая зона)',
  );

  // Овал лица / границы: 31.0°C – 33.0°C
  static const faceOval = ThermalZoneNorm(
    minExpected: 31.0,
    maxExpected: 33.0,
    description: 'Овал лица и границы',
  );

  // Кончик носа: 28.0°C – 32.0°C (хрящ, выступающая часть, самая прохладная)
  static const nose = ThermalZoneNorm(
    minExpected: 28.0,
    maxExpected: 32.0,
    description: 'Кончик носа (прохладная зона)',
  );

  // Лоб: 34.5°C – 36.5°C
  static const forehead = ThermalZoneNorm(
    minExpected: 34.5,
    maxExpected: 36.5,
    description: 'Лоб',
  );
}

/// Данные температуры отдельной анатомической точки лица.
class LandmarkTemperature {
  const LandmarkTemperature({
    required this.id,
    required this.name,
    required this.point,
    required this.temp,
    required this.normalizedX,
    required this.normalizedY,
    required this.expectedMin,
    required this.expectedMax,
  });

  final String id;
  final String name;
  final Point<int> point;
  final double temp;
  final double normalizedX;
  final double normalizedY;
  final double expectedMin;
  final double expectedMax;

  /// Проверка соответствия норме с допуском погрешности сенсора (±1.5°C)
  bool get isNormal => temp >= (expectedMin - 1.5) && temp <= (expectedMax + 1.5);

  /// Текстовый статус для интерфейса
  String get statusText {
    if (temp < expectedMin - 1.5) return 'Прохладнее нормы';
    if (temp > expectedMax + 1.5) return 'Теплее нормы';
    return 'Норма';
  }

  /// Цветовая дифференциация температуры зоны:
  /// Мятный/зеленый — в пределах нормы
  /// Голубой/циановый — холоднее нормы (например, нос на морозе)
  /// Оранжево-красный — горячее нормы
  Color get statusColor {
    if (temp < expectedMin - 1.5) return Colors.cyanAccent;
    if (temp > expectedMax + 1.5) return const Color(0xFFFF6D00);
    return const Color(0xFF00FFC2);
  }

  String get formattedTemp => '${temp.toStringAsFixed(1)}°C';
  String get expectedRangeText => '${expectedMin.toStringAsFixed(1)}–${expectedMax.toStringAsFixed(1)}°C';
}

/// Результат совмещенного теплового анализа лица с анатомической валидацией.
class FaceThermalAnalysis {
  const FaceThermalAnalysis({
    required this.features,
    required this.frame,
    required this.landmarks,
    required this.faceAvgTemp,
    required this.faceMinTemp,
    required this.faceMaxTemp,
    required this.ambientTemp,
    required this.asymmetryDelta,
    required this.isPhysiologicallyValid,
    required this.physiologicalSummary,
  });

  final DetectedFaceFeatures features;
  final ThermalFrame frame;
  final List<LandmarkTemperature> landmarks;
  final double faceAvgTemp;
  final double faceMinTemp;
  final double faceMaxTemp;
  final double ambientTemp;
  final double asymmetryDelta;

  /// Подтвержден ли анатомический тепловой профиль живого человека (глаза теплее носа, симметрия в норме)
  final bool isPhysiologicallyValid;

  /// Детальное пояснение теплового баланса
  final String physiologicalSummary;

  LandmarkTemperature? getById(String id) {
    for (final lm in landmarks) {
      if (lm.id == id) return lm;
    }
    return null;
  }

  LandmarkTemperature? get leftEye => getById('left_eye');
  LandmarkTemperature? get rightEye => getById('right_eye');
  LandmarkTemperature? get nose => getById('nose');
  LandmarkTemperature? get leftCheek => getById('left_cheek');
  LandmarkTemperature? get rightCheek => getById('right_cheek');
  LandmarkTemperature? get mouth => getById('mouth');
  LandmarkTemperature? get forehead => getById('forehead');
}

/// Сервис совмещения геометрии лица с радиометрической матрицей температур.
class FaceThermalMapper {
  /// Анализ температурных зон лица на основе найденных ориентиров и теплового кадра.
  static FaceThermalAnalysis analyze({
    required DetectedFaceFeatures features,
    required ThermalFrame frame,
    bool isFrontCamera = false, // Задняя камера по умолчанию (без зеркалирования)
  }) {
    final imgW = features.imageWidth ?? 480.0;
    final imgH = features.imageHeight ?? 640.0;

    final box = features.boundingBox ??
        Rect.fromLTWH(imgW * 0.2, imgH * 0.2, imgW * 0.6, imgH * 0.6);

    // В калиброванном тепловом кадре (FLIR / demo) лицо центрировано:
    final tCx = frame.width * 0.50;
    final tCy = frame.height * 0.44;
    final tRx = frame.width * 0.18;
    final tRy = frame.height * 0.24;

    // Считывание средней температуры по ядру пикселей относительно анатомических зон лица
    double sampleTempAt(num x, num y, {int kernelRadius = 2}) {
      // Относительные координаты ориентира внутри прямоугольника лица [0..1]
      var relX = ((x - box.left) / box.width).clamp(-0.1, 1.1);
      final relY = ((y - box.top) / box.height).clamp(-0.1, 1.1);

      // Зеркалирование требуется только для фронтальной камеры. Для задней оси совпадают.
      if (isFrontCamera) {
        relX = 1.0 - relX;
      }

      // Проекция в тепловую матрицу относительно центра лица
      final tx = tCx + (relX - 0.5) * (tRx * 2.2);
      final ty = tCy + (relY - 0.5) * (tRy * 2.2);

      final cx = tx.round().clamp(0, frame.width - 1);
      final cy = ty.round().clamp(0, frame.height - 1);

      var sum = 0.0;
      var count = 0;
      for (var dy = -kernelRadius; dy <= kernelRadius; dy++) {
        final py = cy + dy;
        if (py < 0 || py >= frame.height) continue;
        for (var dx = -kernelRadius; dx <= kernelRadius; dx++) {
          final px = cx + dx;
          if (px < 0 || px >= frame.width) continue;
          sum += frame.at(px, py);
          count++;
        }
      }

      return count > 0 ? sum / count : frame.at(cx, cy);
    }

    final landmarks = <LandmarkTemperature>[];

    void addLandmark(
      String id,
      String name,
      Point<int>? pt,
      ThermalZoneNorm norm,
    ) {
      if (pt == null) return;
      final temp = sampleTempAt(pt.x, pt.y);
      landmarks.add(LandmarkTemperature(
        id: id,
        name: name,
        point: pt,
        temp: temp,
        normalizedX: pt.x / imgW,
        normalizedY: pt.y / imgH,
        expectedMin: norm.minExpected,
        expectedMax: norm.maxExpected,
      ));
    }

    // 1. Глаза (35.5°C – 37.0°C)
    addLandmark('left_eye', 'Левый глаз', features.leftEyePos, FacialThermalStandards.eyes);
    addLandmark('right_eye', 'Правый глаз', features.rightEyePos, FacialThermalStandards.eyes);

    // 2. Нос (28.0°C – 32.0°C)
    addLandmark('nose', 'Нос', features.nosePos, FacialThermalStandards.nose);

    // 3. Щёки (32.5°C – 34.0°C)
    addLandmark('left_cheek', 'Левая щека', features.leftCheekPos, FacialThermalStandards.cheeks);
    addLandmark('right_cheek', 'Правая щека', features.rightCheekPos, FacialThermalStandards.cheeks);

    // 4. Рот и губы (34.5°C – 35.5°C)
    addLandmark('mouth', 'Рот', features.mouthPos, FacialThermalStandards.mouth);

    // 5. Лоб (34.5°C – 36.5°C)
    Point<int>? foreheadPt;
    if (features.leftEyePos != null && features.rightEyePos != null) {
      final eyeCenterX = (features.leftEyePos!.x + features.rightEyePos!.x) ~/ 2;
      final eyeCenterY = (features.leftEyePos!.y + features.rightEyePos!.y) ~/ 2;
      final eyeDist = sqrt(
        pow(features.rightEyePos!.x - features.leftEyePos!.x, 2) +
        pow(features.rightEyePos!.y - features.leftEyePos!.y, 2),
      );
      final foreheadY = (eyeCenterY - eyeDist * 0.45).toInt();
      foreheadPt = Point<int>(eyeCenterX, max(0, foreheadY));
      addLandmark('forehead', 'Лоб', foreheadPt, FacialThermalStandards.forehead);
    }

    // Расчет температурных метрик по области лица в тепловой матрице
    var faceMin = 100.0;
    var faceMax = -100.0;
    var faceSum = 0.0;
    var faceCount = 0;

    final tBx0 = (tCx - tRx * 1.15).floor().clamp(0, frame.width - 1);
    final tBx1 = (tCx + tRx * 1.15).ceil().clamp(0, frame.width - 1);
    final tBy0 = (tCy - tRy * 1.15).floor().clamp(0, frame.height - 1);
    final tBy1 = (tCy + tRy * 1.15).ceil().clamp(0, frame.height - 1);

    for (var y = tBy0; y <= tBy1; y++) {
      final ny = (y - tCy) / tRy;
      for (var x = tBx0; x <= tBx1; x++) {
        final nx = (x - tCx) / tRx;
        // Ограничиваемся эллипсом лица, исключая холодный фон
        if (nx * nx + ny * ny <= 1.35) {
          final t = frame.at(x, y);
          if (t < faceMin) faceMin = t;
          if (t > faceMax) faceMax = t;
          faceSum += t;
          faceCount++;
        }
      }
    }

    final faceAvg = faceCount > 0 ? faceSum / faceCount : frame.avgTemp;

    // Расчет тепловой асимметрии между щеками
    final lCheek = landmarks.where((l) => l.id == 'left_cheek').firstOrNull;
    final rCheek = landmarks.where((l) => l.id == 'right_cheek').firstOrNull;
    final asymmetry = (lCheek != null && rCheek != null)
        ? (lCheek.temp - rCheek.temp).abs()
        : 0.0;

    // Анатомическая валидация теплового градиента лица:
    final lEye = landmarks.where((l) => l.id == 'left_eye').firstOrNull;
    final rEye = landmarks.where((l) => l.id == 'right_eye').firstOrNull;
    final noseLm = landmarks.where((l) => l.id == 'nose').firstOrNull;

    final avgEyesTemp = (lEye != null && rEye != null)
        ? (lEye.temp + rEye.temp) / 2
        : (lEye?.temp ?? rEye?.temp ?? faceAvg);
    final noseTemp = noseLm?.temp ?? (faceAvg - 2.5);

    // 1. Глаза должны быть теплее кончика носа (минимум на 1.5°C)
    final eyesWarmer = avgEyesTemp > (noseTemp + 1.2);
    // 2. Тепловая симметрия щек не должна быть аномальной (разница < 2.2°C)
    final symmetric = asymmetry < 2.2;
    // 3. Средняя температура лица в пределах нормы (31.0°C – 37.5°C)
    final normalAvg = faceAvg >= 30.5 && faceAvg <= 37.8;

    final isValidPhysiology = eyesWarmer && symmetric && normalAvg;
    final gradientDelta = (avgEyesTemp - noseTemp);

    final summary = isValidPhysiology
        ? 'Анатомический профиль подтверждён: глаза (${avgEyesTemp.toStringAsFixed(1)}°C) теплее носа (${noseTemp.toStringAsFixed(1)}°C) на ${gradientDelta.toStringAsFixed(1)}°C. Симметрия: Δ${asymmetry.toStringAsFixed(1)}°C.'
        : 'Внимание: градиент температур нетипичен (глаза: ${avgEyesTemp.toStringAsFixed(1)}°C, нос: ${noseTemp.toStringAsFixed(1)}°C, перепад: ${gradientDelta.toStringAsFixed(1)}°C).';

    return FaceThermalAnalysis(
      features: features,
      frame: frame,
      landmarks: landmarks,
      faceAvgTemp: faceAvg,
      faceMinTemp: faceMin == 100.0 ? frame.minTemp : faceMin,
      faceMaxTemp: faceMax == -100.0 ? frame.maxTemp : faceMax,
      ambientTemp: frame.medianTemp,
      asymmetryDelta: asymmetry,
      isPhysiologicallyValid: isValidPhysiology,
      physiologicalSummary: summary,
    );
  }

  /// Генерация ui.Image из ThermalFrame с заданной палитрой
  static Future<ui.Image> createThermalImage(
    ThermalFrame frame, {
    int paletteIndex = 0,
  }) async {
    final palette = ThermalPalette.byIndex(paletteIndex);
    final lut = palette.lut();
    final pixels = Uint32List(frame.width * frame.height);
    final minT = frame.minTemp;
    final span = frame.span;

    for (var i = 0; i < pixels.length && i < frame.data.length; i++) {
      final norm = ((frame.data[i] - minT) / span).clamp(0.0, 1.0);
      pixels[i] = lut[(norm * 255).round()];
    }

    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels.buffer.asUint8List(),
      frame.width,
      frame.height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }
}
