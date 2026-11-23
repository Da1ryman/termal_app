import 'dart:math';

import '../models/stats.dart';

/// Истинная метка попытки, по которой считаются ошибки.
enum GroundTruth { genuine, impostor, attack }

/// Одна метрика отчёта: значение и подробное описание.
class ReportMetric {
  const ReportMetric({
    required this.id,
    required this.group,
    required this.name,
    required this.value,
    required this.formula,
    required this.description,
  });

  final String id;
  final String group;
  final String name;
  final String value;
  final String formula;
  final String description;
}

/// Точка перебора порога идентификации.
typedef SweepPoint = ({double threshold, double far, double frr});

/// Столбец CSV: имя, описание для отчёта и способ получить значение.
class ReportColumn {
  const ReportColumn(this.name, this.description, this.value);
  final String name;
  final String description;
  final String Function(AuthAttempt a, ExperimentReport r) value;
}

/// Выгрузка эксперимента: построчный CSV с попытками и Markdown-отчёт
/// с номером эксперимента, значениями и подробным описанием каждой метрики.
class ExperimentReport {
  ExperimentReport({
    required this.experiment,
    this.name = '',
    required List<AuthAttempt> attempts,
    required this.generatedAt,
    required this.identityThreshold,
    required this.templateCount,
    this.experimentTemplateCount = 0,
    this.device = '',
    this.thermalDevice = '',
  }) : attempts = List.unmodifiable(
            [...attempts]..sort((a, b) => a.timestamp.compareTo(b.timestamp)));

  final int experiment;

  /// Название опыта (может быть пустым).
  final String name;
  final List<AuthAttempt> attempts;
  final DateTime generatedAt;
  final double identityThreshold;
  final int templateCount;

  /// Эталонов в наборе опыта (0 — попытки шли по профилю владельца).
  final int experimentTemplateCount;
  final String device;
  final String thermalDevice;

  /// Окно автоматической разметки: отказ, за которым в пределах окна
  /// последовал удачный вход, считается ложным отказом владельцу.
  static const Duration labelWindow = Duration(minutes: 3);

  static const Map<String, String> zoneNames = {
    'eyeL': 'левый глаз',
    'eyeR': 'правый глаз',
    'nose': 'нос',
    'cheekL': 'левая щека',
    'cheekR': 'правая щека',
    'mouth': 'рот',
  };

  String get csvFileName => 'experiment_${experiment}_attempts.csv';
  String get markdownFileName => 'experiment_${experiment}_report.md';

  late final Map<AuthAttempt, GroundTruth> _truth = {
    for (final a in attempts) a: _resolveTruth(a),
  };

  GroundTruth truthOf(AuthAttempt a) => _truth[a] ?? _resolveTruth(a);

  GroundTruth _resolveTruth(AuthAttempt a) {
    switch (a.scenario) {
      case ExperimentScenario.owner:
        return GroundTruth.genuine;
      case ExperimentScenario.stranger:
        return GroundTruth.impostor;
      case ExperimentScenario.attack:
        return GroundTruth.attack;
      case ExperimentScenario.unset:
        if (a.success) return GroundTruth.genuine;
        final confirmed = attempts.any((b) =>
            b.success &&
            b.timestamp.isAfter(a.timestamp) &&
            b.timestamp.difference(a.timestamp) <= labelWindow);
        return confirmed ? GroundTruth.genuine : GroundTruth.impostor;
    }
  }

  // --- CSV ---

  static final List<ReportColumn> columns = [
    ReportColumn('experiment', 'Номер эксперимента.', (a, r) => '${a.experiment}'),
    ReportColumn('attempt', 'Порядковый номер попытки внутри эксперимента, с 1.',
        (a, r) => '${a.attempt}'),
    ReportColumn('timestamp',
        'Время начала попытки, ISO 8601, локальное время устройства.',
        (a, r) => a.timestamp.toIso8601String()),
    ReportColumn(
        'scenario',
        'Сценарий серии, выставленный экспериментатором: unset — не задан, '
            'owner — владелец, stranger — чужой человек, attack — фото/экран.',
        (a, r) => a.scenario.name),
    ReportColumn(
        'mode',
        'Где сделана попытка: login — экран входа, experiment — вкладка '
            '«Опыты» внутри открытой сессии.',
        (a, r) => a.mode.name),
    ReportColumn(
        'ground_truth',
        'Истинная метка, по которой считаются ошибки: genuine — владелец, '
            'impostor — чужой, attack — атака предъявлением. Берётся из '
            'сценария; при unset — автоматическая разметка.',
        (a, r) => r.truthOf(a).name),
    ReportColumn(
        'outcome',
        'Итог попытки: accepted, no_profile, camera_error, no_face, '
            'not_identified, sensor_error, not_live, key_unavailable.',
        (a, r) => a.outcome.code),
    ReportColumn('success', 'Вход разрешён: 1 — да, 0 — нет.', (a, r) => _b(a.success)),
    ReportColumn('templates',
        'Эталонов в наборе, с которым сравнивалось лицо, на момент попытки.',
        (a, r) => '${a.templateCount}'),
    ReportColumn(
        'template_source',
        'С каким набором сравнивалось лицо: profile — профиль владельца '
            'хранилища, experiment — эталоны участника опыта.',
        (a, r) => a.templateSource.name),
    ReportColumn('face_found',
        'ML Kit нашёл лицо хотя бы в одном кадре видеопотока: 1 / 0.',
        (a, r) => _b(a.faceFound)),
    ReportColumn('frames_seen',
        'Кадров видеопотока разобрано за время сбора пробы.',
        (a, r) => '${a.framesSeen}'),
    ReportColumn(
        'frames_used',
        'Из них пригодных для идентификации: анфас, лицо достаточно '
            'крупное, контур полный.',
        (a, r) => '${a.framesUsed}'),
    ReportColumn('face_size',
        'Средняя ширина лица относительно ширины кадра, 0..1.',
        (a, r) => _f(a.faceSize, 3)),
    ReportColumn('yaw_deg', 'Средний поворот головы влево-вправо, градусы.',
        (a, r) => _f(a.yaw, 1)),
    ReportColumn('pitch_deg', 'Средний кивок головы вверх-вниз, градусы.',
        (a, r) => _f(a.pitch, 1)),
    ReportColumn('roll_deg', 'Средний наклон головы к плечу, градусы.',
        (a, r) => _f(a.roll, 1)),
    ReportColumn(
        'identity_score',
        'Схожесть геометрии лица с профилем, 0..1. Пусто — до '
            'идентификации не дошло (живость не подтверждена) или проба '
            'не собрана (лица нет, кадры непригодны).',
        (a, r) => _f(a.identityScore, 4)),
    ReportColumn('identity_threshold', 'Порог идентификации на момент попытки.',
        (a, r) => _f(a.identityThreshold, 4)),
    ReportColumn('identity_accepted', 'Идентификация пройдена: 1 / 0.',
        (a, r) => _b(a.identityAccepted)),
    ReportColumn(
        'identity_ms',
        'Длительность этапа идентификации: запуск обычной камеры, сбор '
            'кадров видеопотока и сравнение с профилем, мс.',
        (a, r) => '${a.identityMs}'),
    ReportColumn('liveness_checked',
        'Попытка дошла до решения о живости: тепловой кадр получен '
            'и разобран. 1 / 0.',
        (a, r) => _b(a.livenessChecked)),
    ReportColumn(
        'thermal_source',
        'Источник теплового кадра: sensor — FLIR Lepton, demo — '
            'синтетический кадр демо-режима.',
        (a, r) => a.thermalSource),
    ReportColumn('thermal_face_found',
        'Тепловизор выделил контур головы: 1 / 0.',
        (a, r) => _b(a.thermalFaceFound)),
    ReportColumn('thermal_zones',
        'Сколько анатомических зон из 6 найдено на термограмме.',
        (a, r) => '${a.thermalZones.length}'),
    ReportColumn(
        'thermal_zone_list',
        'Найденные зоны через запятую: eyeL, eyeR, nose, cheekL, cheekR, mouth.',
        (a, r) => a.thermalZones.join(',')),
    ReportColumn('liveness_passed', 'Проверка живости пройдена: 1 / 0.',
        (a, r) => _b(a.livenessPassed)),
    ReportColumn(
        'liveness_ms',
        'Длительность этапа живости: получение теплового кадра и анализ '
            'контура, мс. Тепловизор подключается заранее, пока открыт '
            'экран, поэтому его запуск сюда обычно не входит.',
        (a, r) => '${a.livenessMs}'),
    ReportColumn('thermal_min_c',
        'Минимальная температура теплового кадра, °C. Справочно: в решении '
            'не участвует.',
        (a, r) => _f(a.thermalMin, 1)),
    ReportColumn('thermal_max_c',
        'Максимальная температура теплового кадра, °C. Справочно.',
        (a, r) => _f(a.thermalMax, 1)),
    ReportColumn('thermal_ambient_c',
        'Медианная температура теплового кадра (фон), °C. Справочно.',
        (a, r) => _f(a.thermalAmbient, 1)),
    ReportColumn('total_ms', 'Полная длительность попытки, мс.',
        (a, r) => '${a.totalMs}'),
    ReportColumn('reason', 'Пояснение к итогу попытки.', (a, r) => a.reason),
  ];

  /// Разделитель — точка с запятой, десятичный знак — точка.
  String toCsv() {
    final b = StringBuffer()..writeln(columns.map((c) => c.name).join(';'));
    for (final a in attempts) {
      b.writeln(columns.map((c) => _csvCell(c.value(a, this))).join(';'));
    }
    return b.toString();
  }

  static String _csvCell(String v) =>
      (v.contains(';') || v.contains('"') || v.contains('\n'))
          ? '"${v.replaceAll('"', '""')}"'
          : v;

  static String _b(bool v) => v ? '1' : '0';
  static String _f(double? v, int digits) => v == null ? '' : v.toStringAsFixed(digits);

  // --- Метрики ---

  late final List<ReportMetric> metrics = _buildMetrics();

  /// FAR и FRR идентификации при переборе порога по накопленным пробам.
  List<SweepPoint> identitySweep({
    double from = 0.80,
    double to = 1.0,
    double step = 0.0025,
  }) {
    final genuine = _identityScores(GroundTruth.genuine);
    final impostor = _identityScores(GroundTruth.impostor);
    if (genuine.isEmpty || impostor.isEmpty) return const [];
    final steps = ((to - from) / step).round();
    return [
      for (var i = 0; i <= steps; i++)
        () {
          final t = from + step * i;
          return (
            threshold: t,
            far: impostor.where((s) => s >= t).length / impostor.length,
            frr: genuine.where((s) => s < t).length / genuine.length,
          );
        }(),
    ];
  }

  List<double> _identityScores(GroundTruth truth) => [
        for (final a in attempts)
          if (a.identityScore != null && truthOf(a) == truth) a.identityScore!,
      ];

  List<ReportMetric> _buildMetrics() {
    final out = <ReportMetric>[];
    void add(String id, String group, String name, String value, String formula,
            String description) =>
        out.add(ReportMetric(
          id: id,
          group: group,
          name: name,
          value: value,
          formula: formula,
          description: description,
        ));

    const gSys = 'Система в целом';
    const gLv = 'Этап 1 — проверка живости тепловизором';
    const gId = 'Этап 2 — идентификация по обычной камере';

    // --- Система в целом ---
    final n = attempts.length;
    final accepted = attempts.where((a) => a.success).length;
    final technical = attempts.where((a) => a.outcome.isTechnical).length;
    final decided = attempts.where((a) => !a.outcome.isTechnical).toList();
    final genuine = decided.where((a) => truthOf(a) == GroundTruth.genuine).toList();
    final foreign = decided.where((a) => truthOf(a) != GroundTruth.genuine).toList();
    final genuineOk = genuine.where((a) => a.success).length;
    final foreignOk = foreign.where((a) => a.success).length;
    final correct = genuineOk + (foreign.length - foreignOk);
    final totalMs = [for (final a in decided) a.totalMs];

    add(
      'attempts_total',
      gSys,
      'Всего попыток',
      '$n',
      'N — число записей в CSV',
      'Сколько раз в этом эксперименте нажимали «Войти». Сюда входят и '
          'технические отказы (камера или тепловизор недоступны), поэтому '
          'N может быть больше суммы попыток, по которым считаются ошибки.',
    );
    add(
      'accepted_total',
      gSys,
      'Разрешено входов',
      _pct(accepted, n),
      'число попыток с outcome = accepted / N',
      'Сколько попыток закончились разрешением входа: живость '
          'подтверждена на первом этапе и лицо узнано на втором. Показатель '
          'без учёта истинной метки — для оценки ошибок смотрите TAR и FAR.',
    );
    add(
      'technical_failures',
      gSys,
      'Технические отказы',
      _pct(technical, n),
      'no_profile + camera_error + sensor_error + key_unavailable',
      'Попытки, которые не дошли до решения по причинам, не связанным с '
          'распознаванием: нет профиля лица, не открылась камера, не ответил '
          'тепловизор, недоступен ключ хранилища. Из расчёта TAR, FRR и FAR '
          'системы исключаются, но большая доля — сигнал, что эксперимент '
          'проходит в плохих условиях.',
    );
    add(
      'sys_tar',
      gSys,
      'TAR системы — свои приняты',
      _pct(genuineOk, genuine.length),
      'TAR = принятые genuine / все genuine (без техотказов)',
      'True Acceptance Rate: доля попыток владельца, которые закончились '
          'входом. Учитывает оба этапа сразу: владелец должен и пройти '
          'проверку живости, и быть узнан. Чем выше, тем удобнее системой '
          'пользоваться. TAR = 1 − FRR.',
    );
    add(
      'sys_frr',
      gSys,
      'FRR системы — свои отклонены',
      _pct(genuine.length - genuineOk, genuine.length),
      'FRR = отклонённые genuine / все genuine (без техотказов)',
      'False Rejection Rate всей цепочки: доля попыток владельца, которые '
          'закончились отказом на любом из этапов. Высокий FRR означает, что '
          'владельцу приходится повторять вход. Причину видно в CSV: '
          'not_live — отказ первого этапа (живость), not_identified — '
          'второго (лицо), no_face — не набрались пригодные кадры.',
    );
    add(
      'sys_far',
      gSys,
      'FAR системы — чужие и атаки приняты',
      _pct(foreignOk, foreign.length),
      'FAR = принятые (impostor + attack) / все (impostor + attack)',
      'False Acceptance Rate всей цепочки: доля попыток чужих людей и атак '
          'предъявлением, которые открыли хранилище. Главный показатель '
          'безопасности: должен стремиться к нулю. Чтобы он был измерен, '
          'нужны серии со сценарием «чужой человек» или «атака».',
    );
    add(
      'sys_accuracy',
      gSys,
      'Точность решения системы',
      _pct(correct, decided.length),
      '(принятые genuine + отклонённые impostor/attack) / попытки без техотказов',
      'Доля попыток, где итоговое решение (впустить или нет) совпало с '
          'истинной меткой. При сильном перекосе классов (например, почти '
          'одни попытки владельца) может быть высокой даже у плохой системы — '
          'смотрите вместе с FAR и FRR.',
    );
    add(
      'sys_latency_mean',
      gSys,
      'Длительность попытки, среднее',
      _ms(_mean(totalMs)),
      'mean(total_ms) по попыткам без техотказов',
      'Сколько в среднем длится попытка от нажатия кнопки до решения. '
          'Складывается из получения и анализа теплового кадра, '
          'переключения на обычную камеру, её запуска и сбора кадров '
          'видеопотока.',
    );
    add(
      'sys_latency_p95',
      gSys,
      'Длительность попытки, 95-й перцентиль',
      _ms(_p95(totalMs)),
      'значение, которое не превышают 95% попыток',
      'Длительность «медленных» попыток: 95% входов укладываются в это '
          'время. Перцентиль устойчивее максимума к единичным зависаниям.',
    );

    // --- Этап 1: живость ---
    // Техотказы (тепловизор не отдал кадр) в ошибки живости не входят.
    final checked = attempts
        .where((a) => a.livenessChecked && !a.outcome.isTechnical)
        .toList();
    final passed = checked.where((a) => a.livenessPassed).length;
    final thermalFace = checked.where((a) => a.thermalFaceFound).length;
    final bona = checked.where((a) => truthOf(a) != GroundTruth.attack).toList();
    final bonaRejected = bona.where((a) => !a.livenessPassed).length;
    final attacks = checked.where((a) => truthOf(a) == GroundTruth.attack).toList();
    final attacksPassed = attacks.where((a) => a.livenessPassed).length;
    final apcer = attacks.isEmpty ? null : attacksPassed / attacks.length;
    final bpcer = bona.isEmpty ? null : bonaRejected / bona.length;
    final sensorErrors =
        attempts.where((a) => a.outcome == AttemptOutcome.sensorError).length;

    add(
      'lv_checked',
      gLv,
      'Проверок живости',
      '${checked.length}',
      'попытки с liveness_checked = 1',
      'Сколько попыток получили решение первого этапа: тепловой кадр '
          'получен и разобран. Остальные метрики этого раздела, кроме '
          'отказов тепловизора, считаются только по ним.',
    );
    add(
      'lv_pass_rate',
      gLv,
      'Доля пройденных проверок живости',
      _pct(passed, checked.length),
      'liveness_passed = 1 / liveness_checked = 1',
      'Как часто тепловизор подтверждает живого человека. Без учёта истинной '
          'метки — для оценки ошибок смотрите APCER и BPCER.',
    );
    add(
      'lv_thermal_face_rate',
      gLv,
      'Контур головы найден на термограмме',
      _pct(thermalFace, checked.length),
      'thermal_face_found = 1 / liveness_checked = 1',
      'Как часто на тепловом кадре выделяется тёплая область с формой '
          'головы. Фото и экран тепла лица не излучают, поэтому для атак '
          'значение должно быть близко к нулю, а для живых людей — к 100%.',
    );
    add(
      'lv_zones_mean',
      gLv,
      'Найдено зон лица на термограмме, среднее',
      checked.isEmpty
          ? '— (нет данных)'
          : '${_mean([for (final a in checked) a.thermalZones.length])!.toStringAsFixed(2)} из 6',
      'mean(thermal_zones)',
      'Сколько из шести анатомических точек (два глаза, нос, две щеки, рот) '
          'находится внутри теплового контура головы. Живость засчитывается, '
          'только если найдены все шесть. Абсолютные температуры и перепады '
          'в решении не участвуют.',
    );
    for (final zone in AuthAttempt.zoneCodes) {
      final found = checked.where((a) => a.thermalZones.contains(zone)).length;
      add(
        'lv_zone_$zone',
        gLv,
        'Зона «${zoneNames[zone]}» найдена',
        _pct(found, checked.length),
        'попытки, где в thermal_zone_list есть $zone / liveness_checked = 1',
        'Как часто тепловой детектор находит эту зону. Зона, которая '
            'проваливается заметно чаще остальных, подсказывает, что мешает: '
            'очки (глаза), маска или шарф (рот, нос), волосы или головной '
            'убор (контур).',
      );
    }
    add(
      'lv_bpcer',
      gLv,
      'BPCER — живой человек отклонён',
      apcer == null && bpcer == null ? '— (нет данных)' : _pct(bonaRejected, bona.length),
      'BPCER = живые, не прошедшие проверку / все живые (ISO/IEC 30107-3)',
      'Bona fide Presentation Classification Error Rate: доля попыток живых '
          'людей (владельца или чужих), которых тепловизор ошибочно счёл '
          'подделкой. Высокий BPCER — второй этап мешает владельцу входить.',
    );
    add(
      'lv_apcer',
      gLv,
      'APCER — атака принята за живого',
      apcer == null
          ? '— (нет серий со сценарием «атака»)'
          : _pct(attacksPassed, attacks.length),
      'APCER = атаки, прошедшие проверку / все атаки (ISO/IEC 30107-3)',
      'Attack Presentation Classification Error Rate: доля атак '
          'предъявлением (фото, экран), которые тепловизор пропустил как '
          'живое лицо. Главный показатель защиты от подделок: должен быть '
          'близок к нулю. Считается только по сериям со сценарием «атака».',
    );
    add(
      'lv_acer',
      gLv,
      'ACER — средняя ошибка проверки живости',
      apcer == null || bpcer == null
          ? '— (нужны серии и с живыми, и с атаками)'
          : '${(100 * (apcer + bpcer) / 2).toStringAsFixed(1)}%',
      'ACER = (APCER + BPCER) / 2',
      'Average Classification Error Rate: одно число для сравнения '
          'проверки живости между экспериментами.',
    );
    add(
      'lv_sensor_errors',
      gLv,
      'Отказы тепловизора',
      _pct(sensorErrors, n),
      'попытки с outcome = sensor_error / N',
      'Сколько попыток сорвалось из-за того, что тепловизор не отдал кадр: '
          'не подключился, модуль занят другим приложением, истёк таймаут.',
    );
    add(
      'lv_latency_mean',
      gLv,
      'Длительность проверки живости, среднее',
      _ms(_mean([for (final a in checked) a.livenessMs])),
      'mean(liveness_ms)',
      'Время от нажатия кнопки до решения по тепловому кадру: получение '
          'кадра и поиск контура. Если тепловизор не успел подключиться '
          'заранее, сюда входит и подключение.',
    );
    add(
      'lv_latency_p95',
      gLv,
      'Длительность проверки живости, 95-й перцентиль',
      _ms(_p95([for (final a in checked) a.livenessMs])),
      '95-й перцентиль liveness_ms',
      'Длительность медленных проверок живости.',
    );

    // --- Этап 2: идентификация ---
    // До идентификации доходят только попытки, прошедшие живость; отказ
    // камеры — технический и в доли не входит.
    final reached = attempts
        .where((a) => a.livenessPassed && a.outcome != AttemptOutcome.cameraError)
        .toList();
    final withFace = reached.where((a) => a.faceFound).length;
    final scored = reached
        .where((a) => a.identityScore != null && truthOf(a) != GroundTruth.attack)
        .toList();
    int count(bool Function(AuthAttempt a) test) => scored.where(test).length;
    final tp = count((a) => truthOf(a) == GroundTruth.genuine && a.identityAccepted);
    final fn = count((a) => truthOf(a) == GroundTruth.genuine && !a.identityAccepted);
    final fp = count((a) => truthOf(a) == GroundTruth.impostor && a.identityAccepted);
    final tn = count((a) => truthOf(a) == GroundTruth.impostor && !a.identityAccepted);
    final gScores = _identityScores(GroundTruth.genuine);
    final iScores = _identityScores(GroundTruth.impostor);
    final sweep = identitySweep();
    SweepPoint? eer;
    for (final p in sweep) {
      if (eer == null || (p.far - p.frr).abs() < (eer.far - eer.frr).abs()) eer = p;
    }
    final precision = tp + fp == 0 ? null : tp / (tp + fp);
    final recall = tp + fn == 0 ? null : tp / (tp + fn);
    final f1 = precision == null || recall == null || precision + recall == 0
        ? null
        : 2 * precision * recall / (precision + recall);
    final withProbe = reached.where((a) => a.identityScore != null).toList();

    add(
      'id_face_detection_rate',
      gId,
      'Доля попыток с найденным лицом',
      _pct(withFace, reached.length),
      'попытки с face_found = 1 / прошедшие живость (без отказов камеры)',
      'Как часто ML Kit вообще находит лицо в видеопотоке обычной камеры за '
          'время сбора пробы. Низкое значение — лицо не попадает в кадр, '
          'слишком тёмно или человек далеко. Это проблема съёмки, а не '
          'распознавания.',
    );
    add(
      'id_probe_rate',
      gId,
      'Доля собранных проб',
      _pct(withProbe.length, reached.length),
      'попытки с identity_score / прошедшие живость (без отказов камеры)',
      'Как часто удаётся набрать нужное число пригодных кадров (анфас, лицо '
          'занимает не меньше 22% ширины кадра, контур прочитан полностью). '
          'Если лицо найдено, а проба не собрана — человек смотрел в сторону '
          'или стоял далеко.',
    );
    add(
      'id_confusion',
      gId,
      'Матрица ошибок идентификации',
      'TP=$tp · FN=$fn · FP=$fp · TN=$tn',
      'по попыткам с identity_score, без атак',
      'Сравнение решения этапа идентификации с истинной меткой. TP — '
          'владелец узнан; FN — владелец не узнан; FP — чужой принят за '
          'владельца; TN — чужой отклонён. Атаки сюда не входят: отсекать их '
          'должен первый этап (живость), а на фото изображён владелец, '
          'и узнать его — не ошибка идентификации.',
    );
    add(
      'id_far',
      gId,
      'FAR идентификации — чужой узнан как владелец',
      _pct(fp, fp + tn),
      'FAR = FP / (FP + TN)',
      'Доля попыток чужих людей, которых геометрия лица приняла за владельца. '
          'Характеризует различающую способность самого распознавания, без '
          'учёта тепловизора. Снижается повышением порога ценой роста FRR.',
    );
    add(
      'id_frr',
      gId,
      'FRR идентификации — владелец не узнан',
      _pct(fn, fn + tp),
      'FRR = FN / (FN + TP)',
      'Доля попыток владельца, отклонённых на этапе идентификации. Растёт при '
          'повороте головы, другом освещении, очках, если эталоны сняты в '
          'других условиях. Снижается понижением порога ценой роста FAR.',
    );
    add(
      'id_accuracy',
      gId,
      'Accuracy идентификации',
      _pct(tp + tn, tp + tn + fp + fn),
      'Accuracy = (TP + TN) / (TP + TN + FP + FN)',
      'Доля верных решений этапа идентификации. Чувствительна к соотношению '
          'попыток своих и чужих в эксперименте.',
    );
    add(
      'id_precision',
      gId,
      'Precision идентификации',
      _num(precision),
      'Precision = TP / (TP + FP)',
      'Из всех, кого этап идентификации признал владельцем, какая доля им и была. '
          '1.0 — ни одного чужого не принято.',
    );
    add(
      'id_recall',
      gId,
      'Recall идентификации',
      _num(recall),
      'Recall = TP / (TP + FN) = 1 − FRR',
      'Какую долю попыток владельца этап идентификации узнал.',
    );
    add(
      'id_f1',
      gId,
      'F1 идентификации',
      _num(f1),
      'F1 = 2 · Precision · Recall / (Precision + Recall)',
      'Гармоническое среднее Precision и Recall: одно число, которое '
          'проседает, если плох хотя бы один из двух показателей.',
    );
    add(
      'id_eer',
      gId,
      'EER идентификации',
      eer == null
          ? '— (нужны пробы и владельца, и чужих)'
          : '${(100 * (eer.far + eer.frr) / 2).toStringAsFixed(1)}%',
      'EER = (FAR(t*) + FRR(t*)) / 2, где t* — порог, при котором |FAR − FRR| минимален',
      'Equal Error Rate: уровень ошибок при пороге, где доля принятых чужих '
          'равна доле отклонённых своих. Не зависит от выставленного порога, '
          'поэтому годится для сравнения экспериментов между собой. Чем '
          'меньше, тем лучше различаются люди. Считается перебором порога '
          'от 0.80 до 1.00 с шагом 0.0025 по пробам этого эксперимента.',
    );
    add(
      'id_eer_threshold',
      gId,
      'Порог в точке EER',
      eer == null ? '— (нет данных)' : eer.threshold.toStringAsFixed(4),
      't* из расчёта EER',
      'Порог схожести, при котором FAR и FRR равны. Подсказка для '
          'калибровки: выставленный в приложении порог сейчас '
          '${identityThreshold.toStringAsFixed(4)}. Если важнее безопасность, '
          'берут порог выше t*, если удобство — ниже.',
    );
    add(
      'id_dprime',
      gId,
      'Разделимость d′',
      _num(_dPrime(gScores, iScores), 2),
      'd′ = (mean(genuine) − mean(impostor)) / sqrt((var(genuine) + var(impostor)) / 2)',
      'Насколько далеко друг от друга распределения схожести своих и чужих '
          'в единицах их разброса. d′ < 1 — распределения сильно '
          'перекрываются и никакой порог не даст малых ошибок; d′ > 3 — '
          'хорошее разделение. Нужно минимум по 2 пробы каждого класса.',
    );
    add(
      'id_score_genuine',
      gId,
      'Схожесть владельца, среднее',
      _num(_mean(gScores), 4),
      'mean(identity_score) по genuine',
      'Типичная схожесть владельца с его профилем. Должна быть заметно выше '
          'порога; если близка к нему — владельцу часто будет отказано.',
    );
    add(
      'id_score_impostor',
      gId,
      'Схожесть чужих, среднее',
      _num(_mean(iScores), 4),
      'mean(identity_score) по impostor',
      'Типичная схожесть чужого человека с профилем владельца. Должна быть '
          'заметно ниже порога.',
    );
    add(
      'id_frames_used',
      gId,
      'Пригодных кадров на пробу, среднее',
      _num(_mean([for (final a in withProbe) a.framesUsed]), 1),
      'mean(frames_used) по собранным пробам',
      'Из скольких кадров видеопотока в среднем собран дескриптор (медиана '
          'по кадрам гасит дрожание контура ML Kit).',
    );
    add(
      'id_face_size',
      gId,
      'Размер лица в кадре, среднее',
      _num(_mean([for (final a in withProbe) a.faceSize]), 3),
      'mean(face_size) — ширина лица / ширина кадра',
      'Насколько крупно лицо в кадре. Мелкое лицо — грубее контурные точки '
          'и ниже точность.',
    );
    add(
      'id_yaw',
      gId,
      'Поворот головы |yaw|, среднее',
      _deg(_mean([for (final a in withProbe) a.yaw.abs()])),
      'mean(|yaw_deg|)',
      'Средний модуль поворота головы влево-вправо в пригодных кадрах. '
          'Кадры с поворотом больше 15° в пробу не попадают.',
    );
    add(
      'id_latency_mean',
      gId,
      'Длительность идентификации, среднее',
      _ms(_mean([for (final a in reached) a.identityMs])),
      'mean(identity_ms)',
      'Время запуска обычной камеры, сбора пробы из видеопотока '
          'и сравнения с профилем.',
    );
    add(
      'id_latency_p95',
      gId,
      'Длительность идентификации, 95-й перцентиль',
      _ms(_p95([for (final a in reached) a.identityMs])),
      '95-й перцентиль identity_ms',
      'Длительность медленных попыток этапа идентификации.',
    );

    return out;
  }

  // --- Markdown ---

  String toMarkdown() {
    final b = StringBuffer();
    final first = attempts.isEmpty ? null : attempts.first.timestamp;
    final last = attempts.isEmpty ? null : attempts.last.timestamp;

    b
      ..writeln('# Отчёт по эксперименту № $experiment')
      ..writeln()
      ..writeln('| Параметр | Значение |')
      ..writeln('|---|---|')
      ..writeln('| Номер эксперимента | $experiment |')
      ..writeln('| Название | ${name.isEmpty ? '—' : _cell(name)} |')
      ..writeln('| Отчёт сформирован | ${_dt(generatedAt)} |')
      ..writeln('| Первая попытка | ${first == null ? '—' : _dt(first)} |')
      ..writeln('| Последняя попытка | ${last == null ? '—' : _dt(last)} |')
      ..writeln('| Попыток | ${attempts.length} |')
      ..writeln('| Режимы | ${_cell(_modeSummary())} |')
      ..writeln('| Сценарии | ${_cell(_scenarioSummary())} |')
      ..writeln('| Порог идентификации сейчас | ${identityThreshold.toStringAsFixed(4)} |')
      ..writeln('| Эталонов лица в профиле | $templateCount |')
      ..writeln('| Эталонов участника в опыте | '
          '${experimentTemplateCount == 0 ? 'нет — попытки шли по профилю' : experimentTemplateCount} |');
    if (device.isNotEmpty) b.writeln('| Устройство | ${_cell(device)} |');
    if (thermalDevice.isNotEmpty) b.writeln('| Тепловизор | ${_cell(thermalDevice)} |');
    b
      ..writeln('| Файл с попытками | `$csvFileName` |')
      ..writeln()
      ..writeln('## Как устроен вход')
      ..writeln()
      ..writeln('1. **Проверка живости тепловизором.** FLIR Lepton '
          'держится подключённым, пока открыт экран. На кадре тепловизора '
          'ищется контур головы с шестью анатомическими зонами; живым '
          'признаётся только кадр, где найдены все шесть. Абсолютные '
          'температуры и перепады в решении не участвуют. Фото и экран тепла '
          'лица не излучают и контура на термограмме не дают — такие попытки '
          'отсекаются сразу, до идентификации.')
      ..writeln('2. **Идентификация по обычной камере.** Если живость '
          'подтверждена, тепловизор отключается и включается тыловая камера. '
          'Google ML Kit находит лицо и 133 контурные точки; из них берутся '
          '26 ключевых (уголки глаз, брови, нос, губы, овал), и вектор из '
          'всех попарных расстояний между ними, делённых на межзрачковое '
          'расстояние, сравнивается с эталонами участника опыта (если их '
          'нет — с профилем владельца хранилища). Пробой служит '
          'медиана по нескольким пригодным кадрам: анфас (поворот и кивок '
          'до 15°), лицо не меньше 22% ширины кадра.')
      ..writeln()
      ..writeln('Попытки с вкладки «Опыты» (`mode = experiment`) проходят те '
          'же два этапа, но делаются внутри открытой сессии: хранилище не '
          'закрывается, журнал входов не пополняется, эталоны профиля не '
          'меняются. Метрики считаются по попыткам обоих режимов.')
      ..writeln()
      ..writeln('## Разметка попыток')
      ..writeln()
      ..writeln('Ошибки считаются относительно истинной метки (столбец '
          '`ground_truth`), которая берётся из сценария серии:')
      ..writeln();
    for (final s in ExperimentScenario.values) {
      b.writeln('- **${s.title}** (`${s.name}`) — ${s.description}');
    }
    b
      ..writeln()
      ..writeln('«Владелец» в описаниях метрик — тот, чьи эталоны '
          'использованы в попытке: участник опыта (`template_source = '
          'experiment`) или хозяин хранилища (`template_source = profile`).')
      ..writeln()
      ..writeln('## Итоги попыток')
      ..writeln()
      ..writeln('| Итог | Код | Попыток | Доля |')
      ..writeln('|---|---|---|---|');
    for (final o in AttemptOutcome.values) {
      final c = attempts.where((a) => a.outcome == o).length;
      b.writeln('| ${o.title} | `${o.code}` | $c | ${_share(c, attempts.length)} |');
    }

    String? group;
    b
      ..writeln()
      ..writeln('## Метрики');
    for (final m in metrics) {
      if (m.group != group) {
        group = m.group;
        b
          ..writeln()
          ..writeln('### $group')
          ..writeln()
          ..writeln('| Метрика | Значение | Формула |')
          ..writeln('|---|---|---|');
      }
      b.writeln('| ${_cell(m.name)} | ${_cell(m.value)} | ${_cell(m.formula)} |');
    }

    final sweep = identitySweep(from: 0.80, to: 1.0, step: 0.01);
    if (sweep.isNotEmpty) {
      b
        ..writeln()
        ..writeln('## FAR и FRR идентификации в зависимости от порога')
        ..writeln()
        ..writeln('Как менялись бы ошибки идентификации на пробах этого '
            'эксперимента при другом пороге. Строка с текущим порогом '
            'отмечена стрелкой.')
        ..writeln()
        ..writeln('| Порог | FAR | FRR |')
        ..writeln('|---|---|---|');
      for (final p in sweep) {
        final current = (p.threshold - identityThreshold).abs() < 0.005;
        b.writeln('| ${p.threshold.toStringAsFixed(2)}${current ? ' ←' : ''} '
            '| ${(p.far * 100).toStringAsFixed(1)}% '
            '| ${(p.frr * 100).toStringAsFixed(1)}% |');
      }
    }

    b
      ..writeln()
      ..writeln('## Подробное описание метрик');
    for (final m in metrics) {
      b
        ..writeln()
        ..writeln('### ${m.name}')
        ..writeln()
        ..writeln('- **Идентификатор:** `${m.id}`')
        ..writeln('- **Раздел:** ${m.group}')
        ..writeln('- **Значение в эксперименте № $experiment:** ${m.value}')
        ..writeln('- **Как считается:** ${m.formula}')
        ..writeln()
        ..writeln(m.description);
    }

    b
      ..writeln()
      ..writeln('## Столбцы файла `$csvFileName`')
      ..writeln()
      ..writeln('Кодировка UTF-8 (с BOM, чтобы Excel распознал кириллицу), '
          'разделитель — точка с запятой, десятичный знак — точка, одна '
          'строка — одна попытка. Для pandas: '
          "`pd.read_csv('$csvFileName', sep=';')`.")
      ..writeln()
      ..writeln('| Столбец | Описание |')
      ..writeln('|---|---|');
    for (final c in columns) {
      b.writeln('| `${c.name}` | ${_cell(c.description)} |');
    }
    return b.toString();
  }

  String _scenarioSummary() {
    final parts = <String>[];
    for (final s in ExperimentScenario.values) {
      final c = attempts.where((a) => a.scenario == s).length;
      if (c > 0) parts.add('${s.title}: $c');
    }
    return parts.isEmpty ? '—' : parts.join(', ');
  }

  String _modeSummary() {
    final parts = <String>[];
    for (final m in AttemptMode.values) {
      final c = attempts.where((a) => a.mode == m).length;
      if (c > 0) parts.add('${m.title}: $c');
    }
    return parts.isEmpty ? '—' : parts.join(', ');
  }

  // --- Форматирование ---

  static String _cell(String v) => v.replaceAll('|', r'\|').replaceAll('\n', ' ');

  static String _pct(int num, int den) => den == 0
      ? '— (нет данных)'
      : '${(num / den * 100).toStringAsFixed(1)}% ($num из $den)';

  static String _share(int num, int den) =>
      den == 0 ? '—' : '${(num / den * 100).toStringAsFixed(1)}%';

  static String _num(double? v, [int digits = 3]) =>
      v == null ? '— (нет данных)' : v.toStringAsFixed(digits);

  static String _ms(double? v) => v == null ? '— (нет данных)' : '${v.round()} мс';

  static String _deg(double? v) =>
      v == null ? '— (нет данных)' : '${v.toStringAsFixed(1)}°';

  static String _dt(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)}.${d.year} '
        '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }

  static double? _mean(List<num> v) =>
      v.isEmpty ? null : v.fold<double>(0, (s, e) => s + e) / v.length;

  static double? _p95(List<int> v) {
    if (v.isEmpty) return null;
    final sorted = [...v]..sort();
    return sorted[((sorted.length - 1) * 0.95).round()].toDouble();
  }

  static double? _dPrime(List<double> g, List<double> i) {
    if (g.length < 2 || i.length < 2) return null;
    double variance(List<double> v, double m) =>
        v.map((e) => (e - m) * (e - m)).reduce((a, b) => a + b) / (v.length - 1);
    final mg = _mean(g)!;
    final mi = _mean(i)!;
    final denom = sqrt((variance(g, mg) + variance(i, mi)) / 2);
    return denom == 0 ? null : (mg - mi) / denom;
  }
}
