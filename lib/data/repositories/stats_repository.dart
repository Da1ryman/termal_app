import 'dart:collection';

import '../models/stats.dart';
import '../vault_service.dart';

/// Сбор и агрегация статистики: входы, распознавания, использование разделов.
/// Всё пишется в зашифрованный контейнер stats.bin.
class StatsRepository {
  StatsRepository(this._vault);

  final VaultService _vault;
  static const String _entry = 'stats';
  static const int _maxEvents = 800;

  /// Попытки входа — сырьё для выгрузки экспериментов, их храним дольше.
  static const int _maxAttempts = 5000;

  /// Окно, в течение которого успешный вход после отказа модели трактуется
  /// как ложный отказ: владелец переснял кадр и всё-таки вошёл.
  static const Duration _labelWindow = Duration(minutes: 3);

  final List<LoginEvent> _logins = [];
  final List<RecognitionEvent> _recognitions = [];
  final List<AuthAttempt> _attempts = [];
  UsageCounters counters = UsageCounters();
  DateTime? firstSeen;

  // Представления без копирования: попыток бывают тысячи, а читают их
  // при каждой перестройке экранов.
  late final List<LoginEvent> logins = UnmodifiableListView(_logins);
  late final List<RecognitionEvent> recognitions = UnmodifiableListView(
    _recognitions,
  );
  late final List<AuthAttempt> attempts = UnmodifiableListView(_attempts);

  /// Попытки по номерам опытов. Строится лениво и сбрасывается при любом
  /// изменении списка попыток.
  Map<int, List<AuthAttempt>>? _byExperiment;

  Map<int, List<AuthAttempt>> get _attemptIndex => _byExperiment ??= () {
    final map = <int, List<AuthAttempt>>{};
    for (final a in _attempts) {
      (map[a.experiment] ??= []).add(a);
    }
    return map;
  }();

  void _attemptsChanged() => _byExperiment = null;

  /// Вложенные [batch]: сохранения внутри откладываются до выхода из
  /// внешнего, и на диск уходит одна запись вместо нескольких.
  int _batchDepth = 0;
  bool _dirty = false;

  Future<void> load() async {
    _logins.clear();
    _recognitions.clear();
    _attempts.clear();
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
          _recognitions.add(
            RecognitionEvent.fromJson((e as Map).cast<String, dynamic>()),
          );
        } catch (_) {}
      }
      for (final e in (map['attempts'] as List? ?? const [])) {
        try {
          _attempts.add(
            AuthAttempt.fromJson((e as Map).cast<String, dynamic>()),
          );
        } catch (_) {}
      }
      counters = UsageCounters.fromJson(
        (map['counters'] as Map?)?.cast<String, dynamic>() ?? const {},
      );
      final fs = map['firstSeen'] as String?;
      firstSeen = fs == null ? null : DateTime.tryParse(fs);
    }
    firstSeen ??= _vault.createdAt ?? DateTime.now();
    _attemptsChanged();
    _resolveLabels();
  }

  /// Выполняет [body], откладывая сохранения внутри до его конца.
  Future<T> batch<T>(Future<T> Function() body) async {
    _batchDepth++;
    try {
      return await body();
    } finally {
      _batchDepth--;
      if (_batchDepth == 0 && _dirty) await save();
    }
  }

  Future<void> save() async {
    if (_batchDepth > 0) {
      _dirty = true;
      return;
    }
    _dirty = false;
    _trim();
    await _vault.writeJson(_entry, {
      'logins': _logins.map((e) => e.toJson()).toList(),
      'recognitions': _recognitions.map((e) => e.toJson()).toList(),
      'attempts': _attempts.map((e) => e.toJson()).toList(),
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
    if (_attempts.length > _maxAttempts) {
      _attempts.removeRange(0, _attempts.length - _maxAttempts);
      _attemptsChanged();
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

  Future<void> addAttempt(AuthAttempt attempt) async {
    _attempts.add(attempt);
    final index = _byExperiment;
    if (index != null) (index[attempt.experiment] ??= []).add(attempt);
    await save();
  }

  /// Попытки одного эксперимента в порядке записи.
  List<AuthAttempt> attemptsFor(int experiment) =>
      List.of(_attemptIndex[experiment] ?? const <AuthAttempt>[]);

  /// Число попыток опыта и сколько из них закончились входом — без копии
  /// списка (для строк истории).
  ({int total, int accepted}) attemptSummary(int experiment) {
    final list = _attemptIndex[experiment] ?? const <AuthAttempt>[];
    var accepted = 0;
    for (final a in list) {
      if (a.success) accepted++;
    }
    return (total: list.length, accepted: accepted);
  }

  /// Номера опытов, по которым есть попытки.
  Iterable<int> get attemptedExperiments => _attemptIndex.keys;

  /// Время первой записанной попытки опыта.
  DateTime? firstAttemptAt(int experiment) {
    final list = _attemptIndex[experiment];
    return list == null || list.isEmpty ? null : list.first.timestamp;
  }

  /// Номер следующей попытки внутри эксперимента.
  int nextAttemptNo(int experiment) {
    var last = 0;
    for (final a in _attemptIndex[experiment] ?? const <AuthAttempt>[]) {
      if (a.attempt > last) last = a.attempt;
    }
    return last + 1;
  }

  /// Владелец пометил принятое распознавание как чужое — это ложное принятие.
  Future<void> markAsImpostor(int index) async {
    if (index < 0 || index >= _recognitions.length) return;
    _recognitions[index] = _recognitions[index].relabel(
      RecognitionLabel.impostor,
    );
    await save();
  }

  Future<void> markAsGenuine(int index) async {
    if (index < 0 || index >= _recognitions.length) return;
    _recognitions[index] = _recognitions[index].relabel(
      RecognitionLabel.genuine,
    );
    await save();
  }

  Future<void> bump(void Function(UsageCounters c) mutate) async {
    mutate(counters);
    await save();
  }

  Future<void> reset() async {
    _logins.clear();
    _recognitions.clear();
    _attempts.clear();
    _attemptsChanged();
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
    // Моменты удачных входов по возрастанию: «был ли вход в окне после
    // отказа» — двоичный поиск, а не обход всех входов на каждый отказ.
    List<int>? successes;
    for (var i = 0; i < _recognitions.length; i++) {
      final e = _recognitions[i];
      if (e.label != RecognitionLabel.unknown) continue;
      if (e.accepted) {
        _recognitions[i] = e.relabel(RecognitionLabel.genuine);
        continue;
      }
      successes ??= [
        for (final l in _logins)
          if (l.success) l.timestamp.microsecondsSinceEpoch,
      ]..sort();
      final confirmed = _hasSuccessIn(
        successes,
        e.timestamp.microsecondsSinceEpoch,
        _labelWindow.inMicroseconds,
      );
      if (confirmed) {
        _recognitions[i] = e.relabel(RecognitionLabel.genuine);
      } else if (now.difference(e.timestamp) > _labelWindow) {
        _recognitions[i] = e.relabel(RecognitionLabel.impostor);
      }
    }
  }

  /// Есть ли в отсортированном [times] момент в полуинтервале
  /// `(from, from + window]`.
  static bool _hasSuccessIn(List<int> times, int from, int window) {
    var lo = 0;
    var hi = times.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (times[mid] <= from) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < times.length && times[lo] - from <= window;
  }

  // --- Агрегаты по входам ---

  int get totalLogins => _logins.length;
  int get successfulLogins => _logins.where((l) => l.success).length;
  int get failedLogins => _logins.where((l) => !l.success).length;

  double get loginSuccessRate =>
      _logins.isEmpty ? 0 : successfulLogins / _logins.length;

  /// Успешные входы по распознаванию — любым способом, кроме старого пароля.
  int get recognizedLogins =>
      _logins.where((l) => l.success && l.method != AuthMethod.password).length;

  DateTime? get lastLogin {
    for (var i = _logins.length - 1; i >= 0; i--) {
      if (_logins[i].success) return _logins[i].timestamp;
    }
    return null;
  }

  DateTime? get previousLogin {
    var found = false;
    for (var i = _logins.length - 1; i >= 0; i--) {
      if (!_logins[i].success) continue;
      if (found) return _logins[i].timestamp;
      found = true;
    }
    return null;
  }

  /// Средняя схожесть по принятым моделью попыткам — насколько уверенно
  /// владелец проходит вход.
  double get avgAcceptedScore {
    var sum = 0.0;
    var count = 0;
    for (final event in _recognitions) {
      if (!event.accepted) continue;
      sum += event.score;
      count++;
    }
    return count == 0 ? 0 : sum / count;
  }

  double get avgUnlockMs {
    var sum = 0;
    var count = 0;
    for (final event in _logins) {
      if (!event.success) continue;
      sum += event.latencyMs;
      count++;
    }
    return count == 0 ? 0 : sum / count;
  }

  /// Количество успешных входов по дням за последние [days] суток.
  List<int> loginsPerDay(int days) {
    final today = DateTime.now();
    final start = DateTime(
      today.year,
      today.month,
      today.day,
    ).subtract(Duration(days: days - 1));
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

  ModelMetrics metrics({
    required double threshold,
    required int templateCount,
  }) {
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
    // Каждый набор сортируем один раз и двигаем границы вместе с порогом:
    // O(n log n + steps) вместо полного обхода на каждом шаге.
    // NaN не участвует ни в >=, ни в <; знаменатель сохраняем исходным.
    final sortedGenuine = genuine.where((s) => !s.isNaN).toList()..sort();
    final sortedImpostor = impostor.where((s) => !s.isNaN).toList()..sort();
    var genuineBelow = 0;
    var impostorBelow = 0;
    final points = <RocPoint>[];
    for (var i = 0; i <= steps; i++) {
      final t = from + (to - from) * i / steps;
      while (genuineBelow < sortedGenuine.length &&
          sortedGenuine[genuineBelow] < t) {
        genuineBelow++;
      }
      while (impostorBelow < sortedImpostor.length &&
          sortedImpostor[impostorBelow] < t) {
        impostorBelow++;
      }
      final far = (sortedImpostor.length - impostorBelow) / impostor.length;
      final frr = genuineBelow / genuine.length;
      points.add(RocPoint(t, far, frr));
    }
    return points;
  }

  void clearMemory() {
    _logins.clear();
    _recognitions.clear();
    _attempts.clear();
    _attemptsChanged();
    // Отложенное сохранение пустого состояния затёрло бы данные на диске.
    _dirty = false;
    counters = UsageCounters();
  }
}
