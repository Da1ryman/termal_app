import 'dart:math';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:thermal_app/data/models/bio_template.dart';
import 'package:thermal_app/vision/face_geometry.dart';
import 'package:thermal_app/vision/face_identity_service.dart';

/// Усреднённое лицо в условных единицах: центр — переносица.
const Map<String, Offset> _base = {
  'eyeL.l': Offset(-45, -20),
  'eyeL.r': Offset(-15, -20),
  'eyeL.t': Offset(-30, -27),
  'eyeL.b': Offset(-30, -14),
  'eyeR.l': Offset(15, -20),
  'eyeR.r': Offset(45, -20),
  'eyeR.t': Offset(30, -27),
  'eyeR.b': Offset(30, -14),
  'browL.l': Offset(-55, -40),
  'browL.r': Offset(-12, -42),
  'browR.l': Offset(12, -42),
  'browR.r': Offset(55, -40),
  'nose.bridge': Offset(0, -22),
  'nose.tip': Offset(0, 15),
  'nose.l': Offset(-14, 20),
  'nose.r': Offset(14, 20),
  'mouth.l': Offset(-25, 45),
  'mouth.r': Offset(25, 45),
  'lip.top': Offset(0, 38),
  'lip.bottom': Offset(0, 55),
  'face.top': Offset(0, -95),
  'face.chin': Offset(0, 95),
  'face.l': Offset(-70, -10),
  'face.r': Offset(70, -10),
  'jaw.l': Offset(-60, 45),
  'jaw.r': Offset(60, 45),
};

/// Синтетическое лицо: базовые пропорции, индивидуальные сдвиги точек
/// человека [identity] и дрожание контура между кадрами [noise].
Map<String, Offset> _face(
  int identity, {
  double noise = 0,
  int seed = 0,
  double scale = 1,
  double angle = 0,
  Offset shift = Offset.zero,
}) {
  final person = Random(identity);
  final jitter = Random(seed);
  final c = cos(angle);
  final s = sin(angle);
  return {
    for (final e in _base.entries)
      e.key: () {
        final own = Offset(
          (person.nextDouble() - 0.5) * 8,
          (person.nextDouble() - 0.5) * 8,
        );
        final shake = Offset(
          (jitter.nextDouble() - 0.5) * 2 * noise,
          (jitter.nextDouble() - 0.5) * 2 * noise,
        );
        final p = (e.value + own + shake) * scale;
        return Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c) + shift;
      }(),
  };
}

List<double> _descriptor(Map<String, Offset> points) =>
    FaceGeometry.descriptor(points)!;

/// Проба как в приложении: медиана по пяти кадрам с дрожанием контура.
List<double> _probe(int identity, int seed) => FaceGeometry.median([
      for (var k = 0; k < 5; k++)
        _descriptor(_face(identity, noise: 1.0, seed: seed * 10 + k)),
    ]);

BioTemplate _template(List<double> vector, int i) => BioTemplate(
      id: 't$i',
      createdAt: DateTime(2026, 9, 14),
      vector: vector,
      ambient: 0,
      label: FaceGeometry.templateLabel,
    );

void main() {
  group('FaceGeometry', () {
    test('одинаково выбирает точки на прямом и наклонённом контуре', () {
      List<double> fromContours(bool tilted) {
        final contours = <FaceContourType, FaceContour>{};
        for (final type in FaceContourType.values) {
          final x = type == FaceContourType.leftEye ? -25 : 25;
          final y = type.index * 3;
          final points = [
            Point(x - 10, y + 1), Point(x + 2, y - 5),
            Point(x + 11, y - 1), Point(x - 2, y + 4),
          ];
          final transformed = [
            for (final p in points)
              if (tilted) Point(4 * p.x - 3 * p.y, 3 * p.x + 4 * p.y)
              else Point(5 * p.x, 5 * p.y),
          ];
          contours[type] = FaceContour(type: type, points: transformed);
        }
        final face = Face(boundingBox: Rect.zero, landmarks: {}, contours: contours);
        return _descriptor(FaceIdentityService.keyPoints(face)!);
      }

      expect(FaceGeometry.similarity(fromContours(false), fromContours(true)),
          closeTo(1, 1e-9));
    });
    test('вектор нужной длины и не зависит от масштаба, сдвига и наклона', () {
      final a = _descriptor(_face(1));
      final b = _descriptor(
        _face(1, scale: 2.4, angle: 0.35, shift: const Offset(120, -40)),
      );
      expect(a.length, FaceGeometry.vectorDim);
      expect(FaceGeometry.similarity(a, b), closeTo(1.0, 1e-9));
    });

    test('без одной точки дескриптора нет', () {
      final points = Map.of(_face(1))..remove('nose.tip');
      expect(FaceGeometry.descriptor(points), isNull);
    });

    test('медиана гасит один выброс', () {
      final a = _descriptor(_face(1));
      final outlier = _descriptor(_face(9));
      final m = FaceGeometry.median([a, a, outlier]);
      for (var i = 0; i < a.length; i++) {
        expect(m[i], a[i]);
      }
    });

    test('владелец ближе к своему профилю, чем любой из чужих', () {
      final templates = [for (var s = 0; s < 5; s++) _template(_probe(1, s), s)];
      final owner = FaceGeometry.match(_probe(1, 99), templates, 0.9);
      var bestStranger = 0.0;
      for (var id = 2; id <= 30; id++) {
        bestStranger =
            max(bestStranger, FaceGeometry.match(_probe(id, 99), templates, 0.9).score);
      }
      expect(owner.score, greaterThan(bestStranger));
    });

    test('решение принимается по порогу', () {
      final templates = [for (var s = 0; s < 5; s++) _template(_probe(1, s), s)];
      final probe = _probe(1, 42);
      final score = FaceGeometry.match(probe, templates, 0).score;
      expect(FaceGeometry.match(probe, templates, score - 0.001).accepted, isTrue);
      expect(FaceGeometry.match(probe, templates, score + 0.001).accepted, isFalse);
      expect(FaceGeometry.match(probe, const [], 0).accepted, isFalse);
    });
  });
}
