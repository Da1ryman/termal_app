import 'dart:math';

/// Способ входа. `password` и `thermal` остались для чтения старых журналов:
/// текущая версия открывает хранилище двумя этапами — лицо по обычной
/// камере, затем проверка живости по термограмме.
enum AuthMethod { password, thermal, faceThermal }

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
    this.experiment = 0,
  });

  final DateTime timestamp;
  final double score;
  final double threshold;
  final bool accepted;
  final int latencyMs;
  final double ambient;
  final double quality;
  final RecognitionLabel label;

  /// Номер эксперимента, в котором сделана попытка (0 — до экспериментов).
  final int experiment;

  RecognitionEvent relabel(RecognitionLabel newLabel) => RecognitionEvent(
        timestamp: timestamp,
        score: score,
        threshold: threshold,
        accepted: accepted,
        latencyMs: latencyMs,
        ambient: ambient,
        quality: quality,
        label: newLabel,
        experiment: experiment,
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
        'experiment': experiment,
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
        experiment: json['experiment'] as int? ?? 0,
      );
}

/// Сценарий серии попыток: что на самом деле происходит перед камерой.
/// Выставляется экспериментатором перед серией и служит «истиной»
/// при расчёте ошибок в отчёте.
enum ExperimentScenario { unset, owner, stranger, attack }

extension ExperimentScenarioInfo on ExperimentScenario {
  String get title => switch (this) {
        ExperimentScenario.unset => 'не задан',
        ExperimentScenario.owner => 'владелец',
        ExperimentScenario.stranger => 'чужой человек',
        ExperimentScenario.attack => 'атака: фото / экран',
      };

  String get description => switch (this) {
        ExperimentScenario.unset =>
          'Разметка автоматическая: принятая попытка — владелец; отклонённая, '
              'за которой в течение 3 минут не последовал удачный вход, — чужой.',
        ExperimentScenario.owner =>
          'Перед камерой живой владелец эталонов — участник опыта (или хозяин '
              'хранилища, если у опыта нет своих эталонов). Любой отказ — ложный.',
        ExperimentScenario.stranger =>
          'Перед камерой живой человек, которого нет в эталонах. '
              'Любой вход — ложный.',
        ExperimentScenario.attack =>
          'Камере предъявляют фото или экран с лицом владельца эталонов. '
              'Любой вход — пропущенная атака.',
      };
}

/// Итог попытки двухэтапного входа.
enum AttemptOutcome {
  accepted,
  noProfile,
  cameraError,
  noFace,
  notIdentified,
  sensorError,
  notLive,
  keyUnavailable,
}

extension AttemptOutcomeInfo on AttemptOutcome {
  /// Код для CSV.
  String get code => switch (this) {
        AttemptOutcome.accepted => 'accepted',
        AttemptOutcome.noProfile => 'no_profile',
        AttemptOutcome.cameraError => 'camera_error',
        AttemptOutcome.noFace => 'no_face',
        AttemptOutcome.notIdentified => 'not_identified',
        AttemptOutcome.sensorError => 'sensor_error',
        AttemptOutcome.notLive => 'not_live',
        AttemptOutcome.keyUnavailable => 'key_unavailable',
      };

  String get title => switch (this) {
        AttemptOutcome.accepted => 'вход разрешён',
        AttemptOutcome.noProfile => 'нет профиля лица',
        AttemptOutcome.cameraError => 'камера недоступна',
        AttemptOutcome.noFace => 'проба лица не собрана',
        AttemptOutcome.notIdentified => 'лицо не узнано',
        AttemptOutcome.sensorError => 'тепловизор недоступен',
        AttemptOutcome.notLive => 'живость не подтверждена',
        AttemptOutcome.keyUnavailable => 'ключ хранилища недоступен',
      };

  /// Отказ по технической причине — в ошибки распознавания не входит.
  bool get isTechnical =>
      this == AttemptOutcome.noProfile ||
      this == AttemptOutcome.cameraError ||
      this == AttemptOutcome.sensorError ||
      this == AttemptOutcome.keyUnavailable;
}

/// Где сделана попытка: на экране входа или в экспериментальном режиме
/// внутри открытой сессии.
enum AttemptMode { login, experiment }

extension AttemptModeInfo on AttemptMode {
  String get title => switch (this) {
        AttemptMode.login => 'вход',
        AttemptMode.experiment => 'эксперимент',
      };
}

/// С каким набором эталонов сравнивалось лицо.
enum TemplateSource { profile, experiment }

extension TemplateSourceInfo on TemplateSource {
  String get title => switch (this) {
        TemplateSource.profile => 'профиль',
        TemplateSource.experiment => 'эталоны опыта',
      };
}

/// Полная запись одной попытки входа — строка выгрузки эксперимента.
class AuthAttempt {
  AuthAttempt({
    required this.experiment,
    required this.attempt,
    required this.timestamp,
    required this.scenario,
    required this.outcome,
    required this.identityThreshold,
    this.mode = AttemptMode.login,
    this.templateSource = TemplateSource.profile,
    this.templateCount = 0,
    this.faceFound = false,
    this.framesSeen = 0,
    this.framesUsed = 0,
    this.faceSize = 0,
    this.yaw = 0,
    this.pitch = 0,
    this.roll = 0,
    this.identityScore,
    this.identityAccepted = false,
    this.identityMs = 0,
    this.livenessChecked = false,
    this.thermalSource = '',
    this.thermalFaceFound = false,
    this.thermalZones = const [],
    this.livenessPassed = false,
    this.livenessMs = 0,
    this.thermalMin,
    this.thermalMax,
    this.thermalAmbient,
    this.totalMs = 0,
    this.reason = '',
  });

  /// Коды зон, которые ищет тепловой детектор.
  static const List<String> zoneCodes = [
    'eyeL',
    'eyeR',
    'nose',
    'cheekL',
    'cheekR',
    'mouth',
  ];

  final int experiment;

  /// Порядковый номер внутри эксперимента, с 1.
  final int attempt;
  final DateTime timestamp;
  final ExperimentScenario scenario;
  final AttemptOutcome outcome;

  /// Экран входа или экспериментальный режим внутри сессии.
  final AttemptMode mode;

  /// С каким набором сравнивалось лицо: профиль владельца или эталоны опыта.
  final TemplateSource templateSource;
  final double identityThreshold;
  final int templateCount;

  // Этап 1: идентификация по обычной камере.
  final bool faceFound;
  final int framesSeen;
  final int framesUsed;
  final double faceSize;
  final double yaw;
  final double pitch;
  final double roll;
  final double? identityScore;
  final bool identityAccepted;
  final int identityMs;

  // Этап 2: живость по тепловизору.
  final bool livenessChecked;

  /// `sensor` — FLIR Lepton, `demo` — синтетический кадр.
  final String thermalSource;
  final bool thermalFaceFound;
  final List<String> thermalZones;
  final bool livenessPassed;
  final int livenessMs;
  final double? thermalMin;
  final double? thermalMax;
  final double? thermalAmbient;

  final int totalMs;
  final String reason;

  bool get success => outcome == AttemptOutcome.accepted;

  Map<String, dynamic> toJson() => {
        'experiment': experiment,
        'attempt': attempt,
        'ts': timestamp.toIso8601String(),
        'scenario': scenario.name,
        'outcome': outcome.name,
        'mode': mode.name,
        'templateSource': templateSource.name,
        'identityThreshold': identityThreshold,
        'templates': templateCount,
        'faceFound': faceFound,
        'framesSeen': framesSeen,
        'framesUsed': framesUsed,
        'faceSize': faceSize,
        'yaw': yaw,
        'pitch': pitch,
        'roll': roll,
        'identityScore': identityScore,
        'identityAccepted': identityAccepted,
        'identityMs': identityMs,
        'livenessChecked': livenessChecked,
        'thermalSource': thermalSource,
        'thermalFaceFound': thermalFaceFound,
        'thermalZones': thermalZones,
        'livenessPassed': livenessPassed,
        'livenessMs': livenessMs,
        'thermalMin': thermalMin,
        'thermalMax': thermalMax,
        'thermalAmbient': thermalAmbient,
        'totalMs': totalMs,
        'reason': reason,
      };

  factory AuthAttempt.fromJson(Map<String, dynamic> json) {
    double? d(String key) => (json[key] as num?)?.toDouble();
    return AuthAttempt(
      experiment: json['experiment'] as int? ?? 0,
      attempt: json['attempt'] as int? ?? 0,
      timestamp: DateTime.parse(json['ts'] as String),
      scenario: ExperimentScenario.values.firstWhere(
        (s) => s.name == json['scenario'],
        orElse: () => ExperimentScenario.unset,
      ),
      outcome: AttemptOutcome.values.firstWhere(
        (o) => o.name == json['outcome'],
        orElse: () => AttemptOutcome.notIdentified,
      ),
      mode: AttemptMode.values.firstWhere(
        (m) => m.name == json['mode'],
        orElse: () => AttemptMode.login,
      ),
      templateSource: TemplateSource.values.firstWhere(
        (s) => s.name == json['templateSource'],
        orElse: () => TemplateSource.profile,
      ),
      identityThreshold: d('identityThreshold') ?? 0,
      templateCount: json['templates'] as int? ?? 0,
      faceFound: json['faceFound'] as bool? ?? false,
      framesSeen: json['framesSeen'] as int? ?? 0,
      framesUsed: json['framesUsed'] as int? ?? 0,
      faceSize: d('faceSize') ?? 0,
      yaw: d('yaw') ?? 0,
      pitch: d('pitch') ?? 0,
      roll: d('roll') ?? 0,
      identityScore: d('identityScore'),
      identityAccepted: json['identityAccepted'] as bool? ?? false,
      identityMs: json['identityMs'] as int? ?? 0,
      livenessChecked: json['livenessChecked'] as bool? ?? false,
      thermalSource: json['thermalSource'] as String? ?? '',
      thermalFaceFound: json['thermalFaceFound'] as bool? ?? false,
      thermalZones: [
        for (final z in (json['thermalZones'] as List? ?? const [])) '$z',
      ],
      livenessPassed: json['livenessPassed'] as bool? ?? false,
      livenessMs: json['livenessMs'] as int? ?? 0,
      thermalMin: d('thermalMin'),
      thermalMax: d('thermalMax'),
      thermalAmbient: d('thermalAmbient'),
      totalMs: json['totalMs'] as int? ?? 0,
      reason: json['reason'] as String? ?? '',
    );
  }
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
