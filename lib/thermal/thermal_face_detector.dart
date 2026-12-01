import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import '../core/app_logger.dart';
import 'face_features.dart';
import 'thermal_frame.dart';

/// Поиск лица и его анатомических зон **по одному тепловому кадру**.
///
/// Обычная камера здесь не участвует: у тепловизора есть всё нужное.
/// Лицо на термограмме — это связная тёплая область, внутри которой
/// проверяется относительный тепловой рисунок глаз и носа.
class ThermalFaceDetector {
  /// Доля перепада «фон → максимум», выше которой пиксель считается кожей.
  /// Это относительный порог сегментации, а не проверка температуры.
  static const double _skinLevel = 0.45;

  DetectedFaceFeatures detect(ThermalFrame frame) {
    if (frame.width < 16 || frame.height < 16 ||
        frame.data.length != frame.width * frame.height || !frame.avgTemp.isFinite) {
      return _fail('Кадр тепловизора пуст или слишком мал');
    }

    final ambient = frame.medianTemp;
    final warmSpan = frame.warmPercentile - ambient;
    if (warmSpan <= 0) return _fail('Тёплая область не найдена');
    final contrast = min(frame.maxTemp - ambient, warmSpan * 1.35);

    // Порог сегментации берётся относительно самого кадра: ни абсолютная
    // температура, ни величина перепада входом не ограничены.
    final threshold = ambient + contrast * _skinLevel;
    final regions = _warmRegions(frame, threshold);
    DetectedFaceFeatures? firstFailure;
    for (final region in regions) {
      final result = _analyzeRegion(frame, region, threshold, contrast);
      if (result.isValid) return result;
      firstFailure ??= result;
    }
    return firstFailure ?? _fail('Тёплая область лица не найдена: подойдите ближе');
  }

  DetectedFaceFeatures _analyzeRegion(ThermalFrame frame, _WarmRegion region,
      double threshold, double contrast) {
    final areaFraction = region.pixels / (frame.width * frame.height);
    if (areaFraction > 0.75) {
      return _fail('Тёплая область занимает почти весь кадр: отойдите дальше');
    }

    // Тёплая область — это голова вместе с шеей и плечами. Голову отделяем
    // по профилю ширины: у плеч он резко расширяется.
    final box = _headBox(frame, threshold, region);
    if (box == null) {
      return _fail('Не удалось отделить голову от плеч в кадре');
    }

    final aspect = box.width / box.height;
    if (aspect < 0.45 || aspect > 1.9) {
      return _fail(
        'Форма тёплой области не похожа на голову '
        '(соотношение сторон ${aspect.toStringAsFixed(2)})',
      );
    }

    // Зоны ищутся в анатомических окнах: точный максимум/минимум внутри окна
    // устойчивее к наклону головы, чем жёстко заданная точка.
    final forehead = _extremum(frame, box, 0.30, 0.70, 0.06, 0.26, hottest: true);
    final leftEye = _extremum(frame, box, 0.14, 0.46, 0.26, 0.46, hottest: true);
    final rightEye = _extremum(frame, box, 0.54, 0.86, 0.26, 0.46, hottest: true);
    final nose = _extremum(frame, box, 0.38, 0.62, 0.49, 0.65, hottest: false);
    final mouth = _extremum(frame, box, 0.34, 0.66, 0.70, 0.88, hottest: true);
    final leftCheek = _extremum(frame, box, 0.10, 0.34, 0.52, 0.78, hottest: true);
    final rightCheek = _extremum(frame, box, 0.66, 0.90, 0.52, 0.78, hottest: true);

    // Плоское тёплое пятно тоже имеет экстремумы во всех окнах.
    // Проверяем относительный рельеф на обеих сторонах лица.
    if (leftEye != null && rightEye != null && nose != null &&
        min(leftEye.temp, rightEye.temp) - nose.temp < max(0.3, contrast * 0.035)) {
      return _fail('На термограмме не различаются зоны глаз и носа');
    }
    final hasLeftEye = leftEye != null;
    final hasRightEye = rightEye != null;
    final hasNose = nose != null;
    final hasMouth = mouth != null;
    final hasLeftCheek = leftCheek != null;
    final hasRightCheek = rightCheek != null;

    final features = DetectedFaceFeatures(
      hasFace: true,
      hasLeftEye: hasLeftEye,
      hasRightEye: hasRightEye,
      hasNose: hasNose,
      hasLeftCheek: hasLeftCheek,
      hasRightCheek: hasRightCheek,
      hasMouth: hasMouth,
      boundingBox: box,
      leftEyePos: leftEye?.point,
      rightEyePos: rightEye?.point,
      nosePos: nose?.point,
      leftCheekPos: leftCheek?.point,
      rightCheekPos: rightCheek?.point,
      mouthPos: mouth?.point,
      faceContour: _ellipse(box.center, box.width / 2, box.height / 2, 28),
      leftEyeContour: leftEye == null
          ? const []
          : _ellipse(_toOffset(leftEye.point), box.width * 0.10,
              box.height * 0.045, 12),
      rightEyeContour: rightEye == null
          ? const []
          : _ellipse(_toOffset(rightEye.point), box.width * 0.10,
              box.height * 0.045, 12),
      noseBridgeContour: (nose == null || forehead == null)
          ? const []
          : [
              Point<int>(nose.point.x, (box.top + box.height * 0.32).round()),
              nose.point,
            ],
      noseBottomContour: nose == null
          ? const []
          : _ellipse(_toOffset(nose.point), box.width * 0.09,
              box.height * 0.035, 10),
      lipsContour: mouth == null
          ? const []
          : _ellipse(_toOffset(mouth.point), box.width * 0.15,
              box.height * 0.05, 14),
      failureReason: null,
      imageWidth: frame.width.toDouble(),
      imageHeight: frame.height.toDouble(),
    );

    if (features.isValid) {
      AppLogger.success(
        'FACE_THERMAL',
        'Лицо найдено по теплу: все точки на месте '
        '(${box.width.round()}x${box.height.round()} px)',
      );
      return features;
    }

    AppLogger.warn(
      'FACE_THERMAL',
      'Тепловой рисунок неполный: нет ${features.missingParts.join(", ")}',
    );
    return _withReason(
      features,
      'Тепловой рисунок лица неполный: не читаются '
      '${features.missingParts.join(", ")}. Смотрите прямо в тепловизор, '
      'снимите очки и уберите волосы со лба.',
    );
  }

  // --- Вспомогательное ---

  DetectedFaceFeatures _fail(String reason) {
    AppLogger.warn('FACE_THERMAL', reason);
    return DetectedFaceFeatures(
      hasFace: false,
      hasLeftEye: false,
      hasRightEye: false,
      hasNose: false,
      hasLeftCheek: false,
      hasRightCheek: false,
      hasMouth: false,
      failureReason: reason,
    );
  }

  DetectedFaceFeatures _withReason(DetectedFaceFeatures f, String reason) =>
      DetectedFaceFeatures(
        hasFace: f.hasFace,
        hasLeftEye: f.hasLeftEye,
        hasRightEye: f.hasRightEye,
        hasNose: f.hasNose,
        hasLeftCheek: f.hasLeftCheek,
        hasRightCheek: f.hasRightCheek,
        hasMouth: f.hasMouth,
        boundingBox: f.boundingBox,
        leftEyePos: f.leftEyePos,
        rightEyePos: f.rightEyePos,
        nosePos: f.nosePos,
        leftCheekPos: f.leftCheekPos,
        rightCheekPos: f.rightCheekPos,
        mouthPos: f.mouthPos,
        faceContour: f.faceContour,
        leftEyeContour: f.leftEyeContour,
        rightEyeContour: f.rightEyeContour,
        noseBridgeContour: f.noseBridgeContour,
        noseBottomContour: f.noseBottomContour,
        lipsContour: f.lipsContour,
        failureReason: reason,
        imageWidth: f.imageWidth,
        imageHeight: f.imageHeight,
      );

  /// Рамка головы внутри тёплой области.
  ///
  /// По каждой строке считается ширина тёплого участка. У головы она почти
  /// постоянна, на уровне плеч скачком вырастает — там и проходит нижняя
  /// граница. Без этого шага рамкой становится «голова + плечи», и все
  /// анатомические окна уезжают вверх.
  Rect? _headBox(ThermalFrame frame, double threshold, _WarmRegion region) {
    final rows = region.maxY - region.minY + 1;
    if (rows <= 0) return null;
    final widths = Int32List(rows);
    final lefts = Int32List(rows);
    final rights = Int32List(rows);
    final data = frame.data;
    final w = frame.width;

    // Рамка области лежит внутри кадра, поэтому индексы считаем напрямую,
    // без зажима координат на каждом пикселе.
    for (var row = 0; row < rows; row++) {
      final base = (region.minY + row) * w;
      var left = -1;
      var right = -1;
      for (var x = region.minX; x <= region.maxX; x++) {
        if (data[base + x] >= threshold) {
          if (left < 0) left = x;
          right = x;
        }
      }
      widths[row] = left < 0 ? 0 : right - left + 1;
      lefts[row] = left;
      rights[row] = right;
    }

    // Голова расширяется книзу до скул, потом сужается на шее и снова
    // расширяется на плечах. Ищем самую широкую строку головы, а под ней —
    // перехват шеи: там и проходит нижняя граница лица.
    final upperLimit = min(rows, max(4, (rows * 0.55).round()));
    var headMax = 0;
    var headMaxRow = 0;
    for (var i = 0; i < upperLimit; i++) {
      if (widths[i] > headMax) {
        headMax = widths[i];
        headMaxRow = i;
      }
    }
    if (headMax == 0) return null;

    var bottom = widths.length - 1;
    var found = false;
    for (var i = headMaxRow + 1; i < widths.length; i++) {
      if (widths[i] <= headMax * 0.62) {
        bottom = i;
        found = true;
        break;
      }
    }
    if (!found) {
      for (var i = headMaxRow + 1; i < widths.length; i++) {
        if (widths[i] > headMax * 1.35) {
          bottom = i - 1;
          break;
        }
      }
    }
    if (bottom < 4) return null;

    var minX = frame.width;
    var maxX = -1;
    for (var i = 0; i <= bottom && i < lefts.length; i++) {
      if (lefts[i] < 0) continue;
      if (lefts[i] < minX) minX = lefts[i];
      if (rights[i] > maxX) maxX = rights[i];
    }
    if (maxX < minX) return null;

    return Rect.fromLTRB(
      minX.toDouble(),
      region.minY.toDouble(),
      (maxX + 1).toDouble(),
      (region.minY + bottom + 1).toDouble(),
    );
  }

  /// Области достаточной площади, начиная с самой крупной.
  List<_WarmRegion> _warmRegions(ThermalFrame frame, double threshold) {
    final w = frame.width;
    final h = frame.height;
    final n = w * h;
    final data = frame.data;
    // Тёплые и ещё не посещённые пиксели: 1, всё остальное — 0. Порог
    // сравнивается один раз на пиксель, а не при каждом заходе соседа.
    final open = Uint8List(n);
    for (var i = 0; i < n; i++) {
      if (data[i] >= threshold) open[i] = 1;
    }
    final regions = <_WarmRegion>[];
    // Каждый пиксель попадает в стек не больше одного раза.
    final stack = Int32List(n);

    for (var start = 0; start < n; start++) {
      if (open[start] == 0) continue;

      var pixels = 0;
      var sum = 0.0;
      var minX = w, minY = h, maxX = -1, maxY = -1;

      var top = 0;
      stack[top++] = start;
      open[start] = 0;

      while (top > 0) {
        final idx = stack[--top];
        final y = idx ~/ w;
        final x = idx - y * w;

        pixels++;
        sum += data[idx];
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;

        if (x > 0 && open[idx - 1] != 0) {
          open[idx - 1] = 0;
          stack[top++] = idx - 1;
        }
        if (x < w - 1 && open[idx + 1] != 0) {
          open[idx + 1] = 0;
          stack[top++] = idx + 1;
        }
        if (y > 0 && open[idx - w] != 0) {
          open[idx - w] = 0;
          stack[top++] = idx - w;
        }
        if (y < h - 1 && open[idx + w] != 0) {
          open[idx + w] = 0;
          stack[top++] = idx + w;
        }
      }

      if (pixels >= n * 0.02) {
        regions.add(_WarmRegion(pixels, sum, minX, minY, maxX, maxY));
      }
    }
    return regions..sort((a, b) => b.pixels.compareTo(a.pixels));
  }

  /// Самая горячая (или холодная) точка внутри окна, заданного долями рамки.
  _ZonePoint? _extremum(
    ThermalFrame frame,
    Rect box,
    double x0,
    double x1,
    double y0,
    double y1, {
    required bool hottest,
  }) {
    final left = (box.left + box.width * x0).round().clamp(0, frame.width - 1);
    final right = (box.left + box.width * x1).round().clamp(0, frame.width - 1);
    final top = (box.top + box.height * y0).round().clamp(0, frame.height - 1);
    final bottom = (box.top + box.height * y1).round().clamp(0, frame.height - 1);
    if (right <= left || bottom <= top) return null;

    final data = frame.data;
    final w = frame.width;
    var bestX = left;
    var bestY = top;
    double bestT = data[top * w + left];

    // Окно уже зажато в границы кадра — индексируем без проверок.
    for (var y = top; y <= bottom; y++) {
      final base = y * w;
      for (var x = left; x <= right; x++) {
        final t = data[base + x];
        if (hottest ? t > bestT : t < bestT) {
          bestT = t;
          bestX = x;
          bestY = y;
        }
      }
    }
    return _ZonePoint(Point<int>(bestX, bestY), bestT);
  }

  List<Point<int>> _ellipse(Offset center, double rx, double ry, int steps) {
    return List<Point<int>>.generate(steps, (i) {
      final a = 2 * pi * i / steps;
      return Point<int>(
        (center.dx + rx * cos(a)).round(),
        (center.dy + ry * sin(a)).round(),
      );
    });
  }

  Offset _toOffset(Point<int> p) => Offset(p.x.toDouble(), p.y.toDouble());
}

class _WarmRegion {
  const _WarmRegion(
      this.pixels, this.sum, this.minX, this.minY, this.maxX, this.maxY);
  final int pixels;
  final double sum;
  final int minX;
  final int minY;
  final int maxX;
  final int maxY;
}

class _ZonePoint {
  const _ZonePoint(this.point, this.temp);
  final Point<int> point;
  final double temp;
}
