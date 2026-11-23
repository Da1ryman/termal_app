import 'dart:math';
import 'dart:ui';

import '../data/models/bio_template.dart';

/// Геометрический дескриптор лица по контурным точкам ML Kit.
///
/// Лицо описывается набором из [names] ключевых точек (уголки глаз, брови,
/// нос, губы, овал). Вектор признаков — все попарные расстояния между ними,
/// делённые на межзрачковое расстояние: так он не зависит ни от масштаба
/// (дальности до камеры), ни от наклона головы в плоскости кадра.
///
/// Сравнение — через среднюю относительную разницу пропорций:
/// `схожесть = 1 − mean(|a − b| / ((a + b) / 2))`. У одного человека
/// пропорции почти совпадают (схожесть ~0.97–0.99), у разных людей
/// расходятся на единицы процентов.
class FaceGeometry {
  /// Имена ключевых точек. Порядок фиксирован: он задаёт раскладку вектора.
  /// `L`/`R` — левый и правый глаз/бровь в терминах ML Kit, `.l`/`.r` —
  /// крайняя левая и правая точка контура в кадре.
  static const List<String> names = [
    'eyeL.l', 'eyeL.r', 'eyeL.t', 'eyeL.b',
    'eyeR.l', 'eyeR.r', 'eyeR.t', 'eyeR.b',
    'browL.l', 'browL.r', 'browR.l', 'browR.r',
    'nose.bridge', 'nose.tip', 'nose.l', 'nose.r',
    'mouth.l', 'mouth.r', 'lip.top', 'lip.bottom',
    'face.top', 'face.chin', 'face.l', 'face.r', 'jaw.l', 'jaw.r',
  ];

  /// Размерность вектора: число пар точек.
  static final int vectorDim = names.length * (names.length - 1) ~/ 2;

  /// Максимум эталонов лица в профиле: старые вытесняются новыми.
  static const int maxTemplates = 12;

  /// Метка эталонов лица в [BioTemplate.label].
  static const String templateLabel = 'face';

  /// Дескриптор по ключевым точкам. `null`, если какой-то точки нет
  /// или глаза вырождены в одну точку.
  static List<double>? descriptor(Map<String, Offset> points) {
    final pts = <Offset>[];
    for (final name in names) {
      final p = points[name];
      if (p == null) return null;
      pts.add(p);
    }
    final leftEye = _mid(points['eyeL.l']!, points['eyeL.r']!);
    final rightEye = _mid(points['eyeR.l']!, points['eyeR.r']!);
    final iod = (rightEye - leftEye).distance;
    if (iod < 1) return null;

    final out = <double>[];
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        out.add((pts[i] - pts[j]).distance / iod);
      }
    }
    return out;
  }

  /// Схожесть двух дескрипторов, 0..1.
  static double similarity(List<double> a, List<double> b) {
    if (a.length != b.length || a.isEmpty) return 0;
    var sum = 0.0;
    for (var i = 0; i < a.length; i++) {
      final mean = (a[i] + b[i]) / 2;
      sum += mean <= 1e-9 ? 0 : (a[i] - b[i]).abs() / mean;
    }
    return (1 - sum / a.length).clamp(0.0, 1.0);
  }

  /// Поэлементная медиана нескольких дескрипторов: один кадр с дрожащим
  /// контуром не портит итог, как испортил бы его при усреднении.
  static List<double> median(List<List<double>> vectors) {
    if (vectors.isEmpty) return const [];
    final dim = vectors.first.length;
    final out = List<double>.filled(dim, 0);
    final column = List<double>.filled(vectors.length, 0);
    for (var i = 0; i < dim; i++) {
      for (var k = 0; k < vectors.length; k++) {
        column[k] = vectors[k][i];
      }
      column.sort();
      final mid = column.length ~/ 2;
      out[i] = column.length.isOdd
          ? column[mid]
          : (column[mid - 1] + column[mid]) / 2;
    }
    return out;
  }

  /// Сравнение пробы с эталонами профиля.
  ///
  /// Итог — лучшее из двух оценок: среднее двух ближайших эталонов
  /// (устойчивее чистого максимума) и схожесть с усреднённым эталоном.
  static IdentityMatch match(
    List<double> probe,
    List<BioTemplate> templates,
    double threshold,
  ) {
    final sw = Stopwatch()..start();
    final usable = templates.where((t) => t.vector.length == probe.length).toList();
    final scores = usable.map((t) => similarity(probe, t.vector)).toList();

    var score = 0.0;
    if (scores.isNotEmpty) {
      final sorted = [...scores]..sort((a, b) => b.compareTo(a));
      final top2 = sorted.length == 1 ? sorted[0] : (sorted[0] + sorted[1]) / 2;
      final centroid = _centroid(usable);
      final centroidScore = centroid == null ? 0.0 : similarity(probe, centroid);
      score = max(top2, centroidScore);
    }
    sw.stop();

    return IdentityMatch(
      score: score,
      threshold: threshold,
      accepted: scores.isNotEmpty && score >= threshold,
      perTemplate: scores,
      latencyMs: sw.elapsedMilliseconds,
    );
  }

  static List<double>? _centroid(List<BioTemplate> templates) {
    if (templates.isEmpty) return null;
    final dim = templates.first.vector.length;
    final acc = List<double>.filled(dim, 0);
    for (final t in templates) {
      for (var i = 0; i < dim; i++) {
        acc[i] += t.vector[i];
      }
    }
    for (var i = 0; i < dim; i++) {
      acc[i] /= templates.length;
    }
    return acc;
  }

  static Offset _mid(Offset a, Offset b) => Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
}

/// Результат сравнения пробы лица с профилем.
class IdentityMatch {
  const IdentityMatch({
    required this.score,
    required this.threshold,
    required this.accepted,
    required this.perTemplate,
    required this.latencyMs,
  });

  final double score;
  final double threshold;
  final bool accepted;
  final List<double> perTemplate;
  final int latencyMs;

  double get margin => score - threshold;
}
