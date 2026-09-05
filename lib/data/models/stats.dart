import 'dart:math';

/// Способ входа. `password` остался только для чтения старых журналов:
/// текущая версия открывает хранилище исключительно распознаванием.
enum AuthMethod { password, thermal }

/// Событие входа (или попытки входа) в хранилище.
class LoginEvent {
  LoginEvent({
    required this.timestamp,
    required this.method,
    required this.success,
    required this.latencyMs,
    this.reason = '',
  });

  final DateTime timestamp;
  final AuthMethod method;
  final bool success;
  final int latencyMs;
  final String reason;

  Map<String, dynamic> toJson() => {
        'ts': timestamp.toIso8601String(),
        'method': method.name,
        'success': success,
        'latencyMs': latencyMs,
        'reason': reason,
      };

  factory LoginEvent.fromJson(Map<String, dynamic> json) => LoginEvent(
        timestamp: DateTime.parse(json['ts'] as String),
        method: AuthMethod.values.firstWhere(
          (m) => m.name == json['method'],
          orElse: () => AuthMethod.password,
        ),
        success: json['success'] as bool? ?? false,
        latencyMs: json['latencyMs'] as int? ?? 0,
        reason: json['reason'] as String? ?? '',
      );
}

/// Разметка попытки распознавания.
/// [genuine] — подтверждено, что это владелец (модель приняла, либо отклонила,
/// но следующая попытка сразу же прошла).
/// [impostor] — отклонено и подтверждения владельца не последовало.
enum RecognitionLabel { genuine, impostor, unknown }

/// Событие работы модели распознавания.
class RecognitionEvent {
  RecognitionEvent({
    required this.timestamp,
    required this.score,
    required this.threshold,
    required this.accepted,
    required this.latencyMs,
    required this.ambient,
    required this.quality,
    this.label = RecognitionLabel.unknown,
  });

  final DateTime timestamp;
  final double score;
  final double threshold;
  final bool accepted;
  final int latencyMs;
  final double ambient;
  final double quality;
  final RecognitionLabel label;

  RecognitionEvent relabel(RecognitionLabel newLabel) => RecognitionEvent(
        timestamp: timestamp,
        score: score,
        threshold: threshold,
        accepted: accepted,
        latencyMs: latencyMs,
        ambient: ambient,
        quality: quality,
        label: newLabel,
      );

  Map<String, dynamic> toJson() => {
        'ts': timestamp.toIso8601String(),
        'score': score,
        'threshold': threshold,
        'accepted': accepted,
        'latencyMs': latencyMs,
        'ambient': ambient,
        'quality': quality,
        'label': label.name,
      };

  factory RecognitionEvent.fromJson(Map<String, dynamic> json) =>
      RecognitionEvent(
        timestamp: DateTime.parse(json['ts'] as String),
        score: (json['score'] as num?)?.toDouble() ?? 0,
        threshold: (json['threshold'] as num?)?.toDouble() ?? 0,
        accepted: json['accepted'] as bool? ?? false,
        latencyMs: json['latencyMs'] as int? ?? 0,
        ambient: (json['ambient'] as num?)?.toDouble() ?? 0,
        quality: (json['quality'] as num?)?.toDouble() ?? 0,
        label: RecognitionLabel.values.firstWhere(
          (l) => l.name == json['label'],
          orElse: () => RecognitionLabel.unknown,
        ),
      );
}

/// Счётчики использования разделов хранилища.
class UsageCounters {
  UsageCounters({
    this.captures = 0,
    this.notesCreated = 0,
    this.filesAdded = 0,
    this.filesOpened = 0,
    this.exports = 0,
    this.autoLocks = 0,
  });

  int captures;
  int notesCreated;
  int filesAdded;
  int filesOpened;
  int exports;
  int autoLocks;

  Map<String, dynamic> toJson() => {
        'captures': captures,
        'notesCreated': notesCreated,
        'filesAdded': filesAdded,
        'filesOpened': filesOpened,
        'exports': exports,
        'autoLocks': autoLocks,
      };

  factory UsageCounters.fromJson(Map<String, dynamic> json) => UsageCounters(
        captures: json['captures'] as int? ?? 0,
        notesCreated: json['notesCreated'] as int? ?? 0,
        filesAdded: json['filesAdded'] as int? ?? 0,
        filesOpened: json['filesOpened'] as int? ?? 0,
        exports: json['exports'] as int? ?? 0,
        autoLocks: json['autoLocks'] as int? ?? 0,
      );
}

/// Точка ROC/DET-кривой при переборе порога.
class RocPoint {
  const RocPoint(this.threshold, this.far, this.frr);
  final double threshold;
  final double far;
  final double frr;
}

/// Агрегированные метрики модели распознавания.
class ModelMetrics {
  ModelMetrics({
    required this.total,
    required this.truePositive,
    required this.falsePositive,
    required this.trueNegative,
    required this.falseNegative,
    required this.genuineScores,
    required this.impostorScores,
    required this.latencies,
    required this.threshold,
    required this.templateCount,
    required this.vectorDim,
    required this.roc,
  });

  final int total;
  final int truePositive;
  final int falsePositive;
  final int trueNegative;
  final int falseNegative;
  final List<double> genuineScores;
  final List<double> impostorScores;
  final List<int> latencies;
  final double threshold;
  final int templateCount;
  final int vectorDim;
  final List<RocPoint> roc;

  int get labeled =>
      truePositive + falsePositive + trueNegative + falseNegative;

  /// Доля верных решений среди размеченных попыток.
  double get accuracy =>
      labeled == 0 ? 0 : (truePositive + trueNegative) / labeled;

  double get precision => (truePositive + falsePositive) == 0
      ? 0
      : truePositive / (truePositive + falsePositive);

  double get recall => (truePositive + falseNegative) == 0
      ? 0
      : truePositive / (truePositive + falseNegative);

  double get f1 => (precision + recall) == 0
      ? 0
      : 2 * precision * recall / (precision + recall);

  /// False Acceptance Rate — доля чужих, принятых как свои.
  double get far => (falsePositive + trueNegative) == 0
      ? 0
      : falsePositive / (falsePositive + trueNegative);

  /// False Rejection Rate — доля своих, отклонённых моделью.
  double get frr => (falseNegative + truePositive) == 0
      ? 0
      : falseNegative / (falseNegative + truePositive);

  RocPoint? get _eerPoint {
    if (roc.isEmpty) return null;
    var best = roc.first;
    var bestGap = (best.far - best.frr).abs();
    for (final p in roc) {
      final gap = (p.far - p.frr).abs();
      if (gap < bestGap) {
        bestGap = gap;
        best = p;
      }
    }
    return best;
  }

  /// Equal Error Rate — точка, где FAR и FRR сходятся.
  double get eer {
    final p = _eerPoint;
    return p == null ? 0 : (p.far + p.frr) / 2;
  }

  /// Порог, соответствующий EER — подсказка для калибровки.
  double get eerThreshold => _eerPoint?.threshold ?? threshold;

  double get meanGenuine => _mean(genuineScores);
  double get meanImpostor => _mean(impostorScores);

  /// d-prime — насколько далеко разнесены распределения своих и чужих.
  double get separation {
    if (genuineScores.length < 2 || impostorScores.length < 2) return 0;
    final vg = _variance(genuineScores);
    final vi = _variance(impostorScores);
    final denom = sqrt((vg + vi) / 2);
    if (denom == 0) return 0;
    return (meanGenuine - meanImpostor) / denom;
  }

  double get meanLatency => latencies.isEmpty
      ? 0
      : latencies.reduce((a, b) => a + b) / latencies.length;

  double get p95Latency {
    if (latencies.isEmpty) return 0;
    final sorted = [...latencies]..sort();
    final idx = ((sorted.length - 1) * 0.95).round();
    return sorted[idx].toDouble();
  }

  static double _mean(List<double> v) =>
      v.isEmpty ? 0 : v.reduce((a, b) => a + b) / v.length;

  static double _variance(List<double> v) {
    if (v.length < 2) return 0;
    final m = _mean(v);
    return v.map((e) => (e - m) * (e - m)).reduce((a, b) => a + b) /
        (v.length - 1);
  }
}
