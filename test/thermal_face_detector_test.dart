import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:thermal_app/thermal/face_thermal_mapper.dart';
import 'package:thermal_app/thermal/thermal_face_detector.dart';
import 'package:thermal_app/thermal/thermal_frame.dart';
import 'package:thermal_app/thermal/thermal_service.dart';

ThermalFrame _uniform(double temp, {int w = 160, int h = 120}) => ThermalFrame(
      data: Float32List.fromList(List<double>.filled(w * h, temp)),
      width: w,
      height: h,
      capturedAt: DateTime.now(),
    );

/// Маленький горячий предмет — например, кружка в кадре.
ThermalFrame _hotSpot({
  double ambient = 22,
  double hot = 34,
  int w = 160,
  int h = 120,
}) {
  final data = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final inside = (x - 40).abs() < 6 && (y - 40).abs() < 6;
      data[y * w + x] = inside ? hot : ambient;
    }
  }
  return ThermalFrame(
    data: data,
    width: w,
    height: h,
    capturedAt: DateTime.now(),
  );
}

void main() {
  test('оптическое изображение относится только к своей паре кадров FLIR', () {
    final thermal = Uint8List.fromList([1, 2]);
    final visible = Uint8List.fromList([3, 4]);
    final payload = {'bytes': thermal, 'width': 160, 'height': 120};
    final paired = ThermalPicture.fromMap({...payload, 'visualBytes': visible});
    expect(paired.bytes, same(thermal));
    expect(paired.visualBytes, same(visible));
    expect(ThermalPicture.fromMap(payload).visualBytes, isNull);
    expect(ThermalPicture.fromMap({...payload, 'visualBytes': Uint8List(0)}).visualBytes, isNull);
  });

  final detector = ThermalFaceDetector();
  final thermal = ThermalService();

  group('ThermalFaceDetector', () {
    test('находит лицо и все зоны на тепловом кадре', () {
      final features = detector.detect(thermal.demoFrame());

      expect(features.hasFace, isTrue, reason: features.failureReason ?? '');
      expect(features.isValid, isTrue,
          reason: 'не найдены: ${features.missingParts.join(", ")}');
      expect(features.leftEyePos, isNotNull);
      expect(features.rightEyePos, isNotNull);
      expect(features.nosePos, isNotNull);
      expect(features.mouthPos, isNotNull);
      expect(features.imageWidth, ThermalService.demoWidth.toDouble());
      expect(features.imageHeight, ThermalService.demoHeight.toDouble());
    });

    test('зоны расположены анатомически верно', () {
      final f = detector.detect(thermal.demoFrame());
      final box = f.boundingBox!;

      // Левый глаз левее правого, оба выше носа, рот ниже носа.
      expect(f.leftEyePos!.x, lessThan(f.rightEyePos!.x));
      expect(f.leftEyePos!.y, lessThan(f.nosePos!.y));
      expect(f.mouthPos!.y, greaterThan(f.nosePos!.y));
      // Всё внутри найденной рамки лица.
      for (final p in [f.leftEyePos!, f.rightEyePos!, f.nosePos!, f.mouthPos!]) {
        expect(p.x, inInclusiveRange(box.left.round(), box.right.round()));
        expect(p.y, inInclusiveRange(box.top.round(), box.bottom.round()));
      }
    });

    test('нос холоднее глаз — тепловой рисунок лица соблюдён', () {
      final frame = thermal.demoFrame();
      final f = detector.detect(frame);

      final noseTemp = frame.at(f.nosePos!.x, f.nosePos!.y);
      final eyeTemp = frame.at(f.leftEyePos!.x, f.leftEyePos!.y);
      expect(noseTemp, lessThan(eyeTemp));
    });

    test('ровный фон без объекта лицом не считается', () {
      final f = detector.detect(_uniform(22));
      expect(f.hasFace, isFalse);
      expect(f.isValid, isFalse);
      expect(f.failureReason, isNotNull);
    });

    test('единичный горячий пиксель рядом с лицом не скрывает лицо', () {
      final face = thermal.demoFrame(jitter: 0);
      final data = Float32List.fromList(face.data)..[0] = 150;
      final frame = ThermalFrame(data: data, width: face.width,
          height: face.height, capturedAt: face.capturedAt);
      expect(detector.detect(frame).isValid, isTrue);
    });

    test('равномерно нагретая пластина размером с лицо отклоняется', () {
      final data = Float32List(160 * 120)..fillRange(0, 160 * 120, 22);
      for (var y = 30; y < 90; y++) {
        data.fillRange(y * 160 + 60, y * 160 + 100, 33);
      }
      final frame = ThermalFrame(data: data, width: 160, height: 120,
          capturedAt: DateTime.now());
      expect(detector.detect(frame).isValid, isFalse);
    });

    test('горячий предмет не проходит за лицо', () {
      final f = detector.detect(_hotSpot());
      expect(f.isValid, isFalse);
    });

    test('пустой кадр обрабатывается без исключения', () {
      final empty = ThermalFrame(
        data: Float32List(0),
        width: 0,
        height: 0,
        capturedAt: DateTime.now(),
      );
      final f = detector.detect(empty);
      expect(f.hasFace, isFalse);
      expect(f.failureReason, isNotNull);
    });
  });

  group('FaceThermalMapper на тепловых зонах', () {
    test('считает температуры зон прямо по кадру', () {
      final frame = thermal.demoFrame();
      final features = detector.detect(frame);
      final analysis = FaceThermalMapper.analyze(
        features: features,
        frame: frame,
        isFrontCamera: false,
      );

      expect(analysis.landmarks, isNotEmpty);
      expect(analysis.faceAvgTemp, greaterThan(analysis.ambientTemp));
      expect(analysis.faceMaxTemp, greaterThanOrEqualTo(analysis.faceAvgTemp));
      expect(analysis.physiologicalSummary, isNotEmpty);
    });
  });
}
