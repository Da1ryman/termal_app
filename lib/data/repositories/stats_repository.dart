import '../models/stats.dart';
import '../vault_service.dart';

/// Сбор и агрегация статистики: входы, распознавания, использование разделов.
/// Всё пишется в зашифрованный контейнер stats.bin.
class StatsRepository {
  StatsRepository(this._vault);

  final VaultService _vault;
  static const String _entry = 'stats';
  static const int _maxEvents = 800;

  /// Окно, в течение которого успешный вход после отказа модели трактуется
  /// как ложный отказ: владелец переснял кадр и всё-таки вошёл.
  static const Duration _labelWindow = Duration(minutes: 3);

  final List<LoginEvent> _logins = [];
  final List<RecognitionEvent> _recognitions = [];
  UsageCounters counters = UsageCounters();
  DateTime? firstSeen;

  List<LoginEvent> get logins => List.unmodifiable(_logins);
  List<RecognitionEvent> get recognitions => List.unmodifiable(_recognitions);

  Future<void> load() async {
    _logins.clear();
    _recognitions.clear();
    counters = UsageCounters();
    final raw = await _vault.readJson(_entry);
    if (raw is Map) {
      final map = raw.cast<String, dynamic>();
      for (final e in (map['logins'] as List? ?? const [])) {
        try {
          _logins.add(LoginEvent.fromJson((e as Map).cast<String, dynamic>()));
        } catch (_) {}
      }
      for (final e in (map['recognitions'] as List? ?? const [])) {
        try {
          _recognitions
              .add(RecognitionEvent.fromJson((e as Map).cast<String, dynamic>()));
        } catch (_) {}
      }
      counters = UsageCounters.fromJson(
          (map['counters'] as Map?)?.cast<String, dynamic>() ?? const {});
      final fs = map['firstSeen'] as String?;
      firstSeen = fs == null ? null : DateTime.tryParse(fs);
    }
    firstSeen ??= _vault.createdAt ?? DateTime.now();
    _resolveLabels();
  }

  Future<void> save() async {
    _trim();
    await _vault.writeJson(_entry, {
      'logins': _logins.map((e) => e.toJson()).toList(),
      'recognitions': _recognitions.map((e) => e.toJson()).toList(),
      'counters': counters.toJson(),
      'firstSeen': firstSeen?.toIso8601String(),
    });
  }

  void _trim() {
    if (_logins.length > _maxEvents) {
      _logins.removeRange(0, _logins.length - _maxEvents);
    }
    if (_recognitions.length > _maxEvents) {
      _recognitions.removeRange(0, _recognitions.length - _maxEvents);
    }
  }

  Future<void> addLogin(LoginEvent event) async {
    _logins.add(event);
    _resolveLabels();
    await save();
  }

  Future<void> addRecognition(RecognitionEvent event) async {
    _recognitions.add(event);
    _resolveLabels();
    await save();
  }

  /// Владелец пометил принятое распознавание как чужое — это ложное принятие.
  Future<void> markAsImpostor(int index) async {
    if (index < 0 || index >= _recognitions.length) return;
    _recognitions[index] = _recognitions[index].relabel(RecognitionLabel.impostor);
    await save();
  }

  Future<void> markAsGenuine(int index) async {
    if (index < 0 || index >= _recognitions.length) return;
    _recognitions[index] = _recognitions[index].relabel(RecognitionLabel.genuine);
    await save();
  }

  Future<void> bump(void Function(UsageCounters c) mutate) async {
    mutate(counters);
    await save();
  }

  Future<void> reset() async {
    _logins.clear();
    _recognitions.clear();
    counters = UsageCounters();
    firstSeen = DateTime.now();
    await save();
  }

  /// Автоматическая разметка попыток распознавания.
  ///
  /// * Принято моделью -> владелец (пока он сам не отметит обратное).
  /// * Отклонено, но следом удачный вход -> ложный отказ (свой).
  /// * Отклонено и удачного входа не последовало -> чужой.
  void _resolveLabels() {
    final now = DateTime.now();
    for (var i = 0; i < _recognitions.length; i++) {
      final e = _recognitions[i];
      if (e.label != RecognitionLabel.unknown) continue;
      if (e.accepted) {
        _recognitions[i] = e.relabel(RecognitionLabel.genuine);
        continue;
      }
      final confirmed = _logins.any((l) =>
          l.success &&
          l.timestamp.isAfter(e.timestamp) &&
          l.timestamp.difference(e.timestamp) <= _labelWindow);
      if (confirmed) {
        _recognitions[i] = e.relabel(RecognitionLabel.genuine);
      } else if (now.difference(e.timestamp) > _labelWindow) {
        _recognitions[i] = e.relabel(RecognitionLabel.impostor);
      }
    }
  }

  // --- Агрегаты по входам ---

  int get totalLogins => _logins.length;
  int get successfulLogins => _logins.where((l) => l.success).length;
  int get failedLogins => _logins.where((l) => !l.success).length;

  double get loginSuccessRate =>
      _logins.isEmpty ? 0 : successfulLogins / _logins.length;

  int get thermalLogins =>
      _logins.where((l) => l.success && l.method == AuthMethod.thermal).length;

  DateTime? get lastLogin {
    final ok = _logins.where((l) => l.success).toList();
    return ok.isEmpty ? null : ok.last.timestamp;
  }

  DateTime? get previousLogin {
    final ok = _logins.where((l) => l.success).toList();
    return ok.length < 2 ? null : ok[ok.length - 2].timestamp;
  }

  /// Средняя схожесть по принятым моделью попыткам — насколько уверенно
  /// владелец проходит вход.
  double get avgAcceptedScore {
    final ok = _recognitions.where((r) => r.accepted).toList();
    if (ok.isEmpty) return 0;
    return ok.map((r) => r.score).reduce((a, b) => a + b) / ok.length;
  }

  double get avgUnlockMs {
    final ok = _logins.where((l) => l.success).toList();
    if (ok.isEmpty) return 0;
    return ok.map((l) => l.latencyMs).reduce((a, b) => a + b) / ok.length;
  }

  /// Количество успешных входов по дням за последние [days] суток.
  List<int> loginsPerDay(int days) {
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day)
        .subtract(Duration(days: days - 1));
    final buckets = List<int>.filled(days, 0);
    for (final l in _logins) {
      if (!l.success) continue;
      final d = DateTime(l.timestamp.year, l.timestamp.month, l.timestamp.day);
      final idx = d.difference(start).inDays;
      if (idx >= 0 && idx < days) buckets[idx]++;
    }
    return buckets;
  }

  /// Распределение входов по часам суток (24 корзины).
  List<int> loginsByHour() {
    final buckets = List<int>.filled(24, 0);
    for (final l in _logins) {
      if (l.success) buckets[l.timestamp.hour]++;
    }
    return buckets;
  }

  /// Число дней подряд с хотя бы одним входом, включая сегодня.
  int get activeStreak {
    final days = loginsPerDay(30);
    var streak = 0;
    for (var i = days.length - 1; i >= 0; i--) {
      if (days[i] > 0) {
        streak++;
      } else if (i != days.length - 1) {
        break;
      }
    }
    return streak;
  }

  // --- Метрики модели ---

  ModelMetrics metrics({required double threshold, required int templateCount}) {
    var tp = 0, fp = 0, tn = 0, fn = 0;
    final genuine = <double>[];
    final impostor = <double>[];
    final latencies = <int>[];

    for (final e in _recognitions) {
      latencies.add(e.latencyMs);
      switch (e.label) {
        case RecognitionLabel.genuine:
          genuine.add(e.score);
          if (e.accepted) {
            tp++;
          } else {
            fn++;
          }
        case RecognitionLabel.impostor:
          impostor.add(e.score);
          if (e.accepted) {
            fp++;
          } else {
            tn++;
          }
        case RecognitionLabel.unknown:
          break;
      }
    }

    return ModelMetrics(
      total: _recognitions.length,
      truePositive: tp,
      falsePositive: fp,
      trueNegative: tn,
      falseNegative: fn,
      genuineScores: genuine,
      impostorScores: impostor,
      latencies: latencies,
      threshold: threshold,
      templateCount: templateCount,
      vectorDim: 160,
      roc: _sweep(genuine, impostor),
    );
  }

  /// Перебор порога: как менялись бы FAR и FRR на накопленных попытках.
  List<RocPoint> _sweep(List<double> genuine, List<double> impostor) {
    if (genuine.isEmpty || impostor.isEmpty) return const [];
    const steps = 60;
    const from = 0.5;
    const to = 1.0;
    final points = <RocPoint>[];
    for (var i = 0; i <= steps; i++) {
      final t = from + (to - from) * i / steps;
      final far = impostor.where((s) => s >= t).length / impostor.length;
      final frr = genuine.where((s) => s < t).length / genuine.length;
      points.add(RocPoint(t, far, frr));
    }
    return points;
  }

  void clearMemory() {
    _logins.clear();
    _recognitions.clear();
    counters = UsageCounters();
  }
}
