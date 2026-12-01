import 'dart:math';

import '../data/models/bio_template.dart';
import 'thermal_frame.dart';

/// Признаковое описание термограммы.
class ThermalSignature {
  ThermalSignature({
    required this.vector,
    required this.quality,
    required this.ambient,
    required this.roiFill,
    required this.contrast,
  });

  final List<double> vector;

  /// Пригодность кадра для распознавания, 0..1.
  final double quality;

  /// Фоновая (медианная) температура сцены, °C.
  final double ambient;

  final double roiFill;
  final double contrast;
}

/// Результат сравнения кадра с зарегистрированными шаблонами.
class RecognitionResult {
  RecognitionResult({
    required this.score,
    required this.accepted,
    required this.latencyMs,
    required this.signature,
    required this.threshold,
    required this.perTemplate,
  });

  final double score;
  final bool accepted;
  final int latencyMs;
  final ThermalSignature signature;
  final double threshold;

  /// Схожесть с каждым шаблоном по отдельности — видно в диагностике.
  final List<double> perTemplate;

  double get margin => score - threshold;
}

/// Модель распознавания владельца по тепловой сигнатуре.
///
/// Полностью локальная и детерминированная: тепловая карта приводится
/// к инвариантному виду (нормализация по фону), из области субъекта
/// извлекается вектор признаков, решение принимается по косинусной
/// близости к зарегистрированным шаблонам.
class RecognitionService {
  static const int _gridW = 32;
  static const int _gridH = 24;
  static const int _cellW = 16;
  static const int _cellH = 16;
  static const int _histBins = 12;

  /// Размерность вектора признаков: сетка + гистограмма + градиенты.
  static const int vectorDim = _cellW * _cellH + _histBins + 4;

  /// Максимум шаблонов в профиле: старые вытесняются новыми.
  static const int maxTemplates = 12;

  /// Извлечение признаков. Стоимость — O(пиксели), доли миллисекунды.
  ThermalSignature extract(ThermalFrame frame) {
    final grid = _downsample(frame, _gridW, _gridH);

    final stats = _meanStd(grid);
    final mean = stats[0];
    final std = stats[1] == 0 ? 1.0 : stats[1];

    // Область субъекта — связная «горячая» часть сцены.
    final threshold = mean + 0.6 * std;
    var minX = _gridW, minY = _gridH, maxX = -1, maxY = -1, hot = 0;
    for (var y = 0; y < _gridH; y++) {
      for (var x = 0; x < _gridW; x++) {
        if (grid[y * _gridW + x] > threshold) {
          hot++;
          if (x < minX) minX = x;
          if (y < minY) minY = y;
          if (x > maxX) maxX = x;
          if (y > maxY) maxY = y;
        }
      }
    }

    var roiFill = hot / (_gridW * _gridH);
    if (maxX < 0 || (maxX - minX) < 2 || (maxY - minY) < 2) {
      // Тёплого объекта в кадре нет — работаем по всей сцене с низким качеством.
      minX = 0;
      minY = 0;
      maxX = _gridW - 1;
      maxY = _gridH - 1;
      roiFill = 0;
    } else {
      // Небольшое расширение, чтобы захватить контур.
      minX = max(0, minX - 1);
      minY = max(0, minY - 1);
      maxX = min(_gridW - 1, maxX + 1);
      maxY = min(_gridH - 1, maxY + 1);
    }

    final roi = _resampleRegion(grid, minX, minY, maxX, maxY, _cellW, _cellH);

    // Z-нормализация делает вектор независимым от абсолютной температуры
    // и от температуры окружения.
    final roiStats = _meanStd(roi);
    final rMean = roiStats[0];
    final rStd = roiStats[1] == 0 ? 1.0 : roiStats[1];
    var norm = List<double>.generate(roi.length, (i) => (roi[i] - rMean) / rStd);

    // Высокочастотная фильтрация: вычитаем размытую копию. Общий «тёплый
    // силуэт» есть у всех и распознаванию не помогает — различает людей
    // именно мелкий рельеф (уголки глаз, нос, скулы). Без этого шага
    // косинусная близость двух разных людей остаётся почти единичной.
    final blurred = _boxBlur(norm, _cellW, _cellH);
    norm = List<double>.generate(norm.length, (i) => norm[i] - blurred[i]);
    final hpStats = _meanStd(norm);
    final hpStd = hpStats[1] == 0 ? 1.0 : hpStats[1];
    for (var i = 0; i < norm.length; i++) {
      norm[i] = (norm[i] - hpStats[0]) / hpStd;
    }

    // Гистограмма распределения тепла внутри области.
    final hist = List<double>.filled(_histBins, 0);
    for (final v in norm) {
      final t = ((v + 2.5) / 5.0 * _histBins).floor().clamp(0, _histBins - 1);
      hist[t] += 1;
    }
    for (var i = 0; i < hist.length; i++) {
      hist[i] = hist[i] / norm.length * 0.3;
    }

    // Градиентная энергия по квадрантам — форма теплового рельефа.
    final quads = List<double>.filled(4, 0);
    final quadCounts = List<int>.filled(4, 0);
    var gradSum = 0.0;
    for (var y = 0; y < _cellH; y++) {
      for (var x = 0; x < _cellW; x++) {
        final v = norm[y * _cellW + x];
        final gx = x + 1 < _cellW ? (norm[y * _cellW + x + 1] - v).abs() : 0.0;
        final gy = y + 1 < _cellH ? (norm[(y + 1) * _cellW + x] - v).abs() : 0.0;
        final g = gx + gy;
        gradSum += g;
        final q = (y < _cellH / 2 ? 0 : 2) + (x < _cellW / 2 ? 0 : 1);
        quads[q] += g;
        quadCounts[q]++;
      }
    }
    for (var i = 0; i < 4; i++) {
      quads[i] = quadCounts[i] == 0 ? 0 : quads[i] / quadCounts[i] * 0.2;
    }

    final vector = <double>[...norm, ...hist, ...quads];
    _l2Normalize(vector);

    final median = frame.medianTemp;
    final contrast = frame.maxTemp - median;
    final sharpness = gradSum / (_cellW * _cellH);

    // Качество: есть ли тёплый объект, разумного ли он размера и чёткий ли.
    final fillScore = roiFill == 0
        ? 0.0
        : (1 - ((roiFill - 0.22).abs() / 0.35)).clamp(0.0, 1.0).toDouble();
    final contrastScore = (contrast / 8.0).clamp(0.0, 1.0).toDouble();
    final sharpScore = (sharpness / 0.9).clamp(0.0, 1.0).toDouble();
    final quality =
        (0.45 * fillScore + 0.35 * contrastScore + 0.20 * sharpScore).clamp(0.0, 1.0);

    return ThermalSignature(
      vector: vector,
      quality: quality.toDouble(),
      ambient: median,
      roiFill: roiFill,
      contrast: contrast,
    );
  }

  /// Косинусная близость двух L2-нормированных векторов.
  /// Отрицательная корреляция для решения бесполезна, поэтому шкала
  /// обрезается снизу нулём: 100% — совпадение, 0% — ничего общего.
  double similarity(List<double> a, List<double> b) {
    if (a.length != b.length || a.isEmpty) return 0;
    var dot = 0.0;
    for (var i = 0; i < a.length; i++) {
      dot += a[i] * b[i];
    }
    return dot.clamp(0.0, 1.0);
  }

  RecognitionResult match(
    ThermalFrame frame,
    List<BioTemplate> templates,
    double threshold,
  ) {
    final sw = Stopwatch()..start();
    final signature = extract(frame);
    final scores = templates.map((t) => similarity(signature.vector, t.vector)).toList();

    // Итог — лучшее из двух оценок:
    //  * среднее двух ближайших шаблонов (устойчивее чистого максимума);
    //  * близость к центроиду профиля — усреднение гасит шум отдельных
    //    эталонов. Без центроида «неудачная» регистрация отклоняла владельца
    //    в половине попыток (измерено на синтетическом наборе).
    double score;
    if (scores.isEmpty) {
      score = 0;
    } else {
      final sorted = [...scores]..sort((a, b) => b.compareTo(a));
      final top2 = sorted.length == 1 ? sorted[0] : (sorted[0] + sorted[1]) / 2;
      final centroid = _centroid(templates);
      final centroidScore =
          centroid == null ? 0.0 : similarity(signature.vector, centroid);
      score = max(top2, centroidScore);
    }
    sw.stop();

    // Качество кадра (заливка/перепад/резкость) остаётся справочной метрикой
    // в статистике: решение принимается только по схожести сигнатур.
    final accepted = templates.isNotEmpty && score >= threshold;

    return RecognitionResult(
      score: score,
      accepted: accepted,
      latencyMs: sw.elapsedMilliseconds,
      signature: signature,
      threshold: threshold,
      perTemplate: scores,
    );
  }

  /// Усреднённый вектор профиля. Пересчитывается на каждое сравнение:
  /// шаблонов не больше [maxTemplates], это доли миллисекунды.
  List<double>? _centroid(List<BioTemplate> templates) {
    if (templates.isEmpty) return null;
    final dim = templates.first.vector.length;
    final acc = List<double>.filled(dim, 0);
    for (final t in templates) {
      if (t.vector.length != dim) continue;
      for (var i = 0; i < dim; i++) {
        acc[i] += t.vector[i];
      }
    }
    for (var i = 0; i < dim; i++) {
      acc[i] /= templates.length;
    }
    _l2Normalize(acc);
    return acc;
  }

  // --- Вспомогательные преобразования ---

  List<double> _downsample(ThermalFrame frame, int gw, int gh) {
    final out = List<double>.filled(gw * gh, 0);
    if (frame.width == 0 || frame.height == 0) return out;
    final cellW = frame.width / gw;
    final cellH = frame.height / gh;
    for (var gy = 0; gy < gh; gy++) {
      final y0 = (gy * cellH).floor();
      final y1 = max(y0 + 1, ((gy + 1) * cellH).floor());
      for (var gx = 0; gx < gw; gx++) {
        final x0 = (gx * cellW).floor();
        final x1 = max(x0 + 1, ((gx + 1) * cellW).floor());
        var sum = 0.0;
        var n = 0;
        for (var y = y0; y < y1 && y < frame.height; y++) {
          final rowBase = y * frame.width;
          for (var x = x0; x < x1 && x < frame.width; x++) {
            sum += frame.data[rowBase + x];
            n++;
          }
        }
        out[gy * gw + gx] = n == 0 ? 0 : sum / n;
      }
    }
    return out;
  }

  List<double> _resampleRegion(
    List<double> grid,
    int minX,
    int minY,
    int maxX,
    int maxY,
    int outW,
    int outH,
  ) {
    final out = List<double>.filled(outW * outH, 0);
    final w = maxX - minX + 1;
    final h = maxY - minY + 1;
    for (var oy = 0; oy < outH; oy++) {
      final sy = minY + (oy * h / outH);
      for (var ox = 0; ox < outW; ox++) {
        final sx = minX + (ox * w / outW);
        out[oy * outW + ox] = _bilinear(grid, sx, sy);
      }
    }
    return out;
  }

  double _bilinear(List<double> grid, double x, double y) {
    final x0 = x.floor().clamp(0, _gridW - 1);
    final y0 = y.floor().clamp(0, _gridH - 1);
    final x1 = (x0 + 1).clamp(0, _gridW - 1);
    final y1 = (y0 + 1).clamp(0, _gridH - 1);
    final fx = x - x0;
    final fy = y - y0;
    final a = grid[y0 * _gridW + x0];
    final b = grid[y0 * _gridW + x1];
    final c = grid[y1 * _gridW + x0];
    final d = grid[y1 * _gridW + x1];
    return a * (1 - fx) * (1 - fy) + b * fx * (1 - fy) + c * (1 - fx) * fy + d * fx * fy;
  }

  /// Размытие 3x3 — используется как низкочастотная составляющая.
  List<double> _boxBlur(List<double> src, int w, int h) {
    final out = List<double>.filled(src.length, 0);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var sum = 0.0;
        var n = 0;
        for (var dy = -1; dy <= 1; dy++) {
          final yy = y + dy;
          if (yy < 0 || yy >= h) continue;
          for (var dx = -1; dx <= 1; dx++) {
            final xx = x + dx;
            if (xx < 0 || xx >= w) continue;
            sum += src[yy * w + xx];
            n++;
          }
        }
        out[y * w + x] = sum / n;
      }
    }
    return out;
  }

  List<double> _meanStd(List<double> v) {
    if (v.isEmpty) return [0, 0];
    var sum = 0.0;
    for (final e in v) {
      sum += e;
    }
    final mean = sum / v.length;
    var acc = 0.0;
    for (final e in v) {
      final d = e - mean;
      acc += d * d;
    }
    return [mean, sqrt(acc / v.length)];
  }

  void _l2Normalize(List<double> v) {
    var sum = 0.0;
    for (final e in v) {
      sum += e * e;
    }
    final norm = sqrt(sum);
    if (norm == 0) return;
    for (var i = 0; i < v.length; i++) {
      v[i] = v[i] / norm;
    }
  }
}
