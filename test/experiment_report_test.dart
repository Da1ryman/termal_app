import 'package:flutter_test/flutter_test.dart';
import 'package:thermal_app/data/export/experiment_report.dart';
import 'package:thermal_app/data/models/stats.dart';

const _allZones = ['eyeL', 'eyeR', 'nose', 'cheekL', 'cheekR', 'mouth'];

AuthAttempt _attempt(
  int n,
  ExperimentScenario scenario,
  AttemptOutcome outcome, {
  double? score,
  bool identified = false,
  bool checked = false,
  bool live = false,
  bool thermalFace = false,
  List<String> zones = const [],
  String reason = '',
  int experiment = 7,
  DateTime? at,
}) =>
    AuthAttempt(
      experiment: experiment,
      attempt: n,
      timestamp: at ?? DateTime(2026, 9, 14, 12, 0, n),
      scenario: scenario,
      outcome: outcome,
      identityThreshold: 0.95,
      templateCount: 5,
      faceFound: score != null,
      framesSeen: 8,
      framesUsed: score == null ? 0 : 5,
      faceSize: 0.4,
      identityScore: score,
      identityAccepted: identified,
      identityMs: 900,
      livenessChecked: checked,
      thermalSource: checked ? 'demo' : '',
      thermalFaceFound: thermalFace,
      thermalZones: zones,
      livenessPassed: live,
      livenessMs: checked ? 2000 : 0,
      totalMs: 3000,
      reason: reason,
    );

/// Серия с известными ответами: 6 попыток владельца (одна — техотказ),
/// 3 чужих и 3 атаки фотографией. Живость проверяется первой, поэтому
/// у попыток, не прошедших её, схожести лица нет.
final _attempts = [
  _attempt(1, ExperimentScenario.owner, AttemptOutcome.accepted,
      checked: true, live: true, thermalFace: true, zones: _allZones,
      score: 0.98, identified: true),
  _attempt(2, ExperimentScenario.owner, AttemptOutcome.accepted,
      checked: true, live: true, thermalFace: true, zones: _allZones,
      score: 0.97, identified: true),
  _attempt(3, ExperimentScenario.owner, AttemptOutcome.accepted,
      checked: true, live: true, thermalFace: true, zones: _allZones,
      score: 0.99, identified: true),
  _attempt(4, ExperimentScenario.owner, AttemptOutcome.notIdentified,
      checked: true, live: true, thermalFace: true, zones: _allZones,
      score: 0.90, reason: 'схожесть 90%; порог 95%'),
  _attempt(5, ExperimentScenario.owner, AttemptOutcome.notLive,
      checked: true, thermalFace: true, zones: ['eyeL', 'eyeR', 'nose']),
  _attempt(6, ExperimentScenario.stranger, AttemptOutcome.notIdentified,
      checked: true, live: true, thermalFace: true, zones: _allZones,
      score: 0.85),
  _attempt(7, ExperimentScenario.stranger, AttemptOutcome.notIdentified,
      checked: true, live: true, thermalFace: true, zones: _allZones,
      score: 0.88),
  _attempt(8, ExperimentScenario.stranger, AttemptOutcome.accepted,
      checked: true, live: true, thermalFace: true, zones: _allZones,
      score: 0.96, identified: true),
  _attempt(9, ExperimentScenario.attack, AttemptOutcome.notLive, checked: true),
  _attempt(10, ExperimentScenario.attack, AttemptOutcome.notLive, checked: true),
  _attempt(11, ExperimentScenario.attack, AttemptOutcome.accepted,
      checked: true, live: true, thermalFace: true, zones: _allZones,
      score: 0.97, identified: true),
  _attempt(12, ExperimentScenario.owner, AttemptOutcome.sensorError,
      reason: 'таймаут тепловизора'),
];

ExperimentReport _report([List<AuthAttempt>? attempts]) => ExperimentReport(
      experiment: 7,
      attempts: attempts ?? _attempts,
      generatedAt: DateTime(2026, 9, 14, 13),
      identityThreshold: 0.95,
      templateCount: 5,
    );

String _metric(ExperimentReport r, String id) =>
    r.metrics.firstWhere((m) => m.id == id).value;

void main() {
  group('ExperimentReport', () {
    test('ошибки системы считаются по сценариям, техотказы исключены', () {
      final r = _report();
      expect(_metric(r, 'attempts_total'), '12');
      expect(_metric(r, 'technical_failures'), '8.3% (1 из 12)');
      expect(_metric(r, 'sys_tar'), '60.0% (3 из 5)');
      expect(_metric(r, 'sys_far'), '33.3% (2 из 6)');
      expect(_metric(r, 'sys_accuracy'), '63.6% (7 из 11)');
    });

    test('идентификация: матрица ошибок, FAR, FRR и EER', () {
      final r = _report();
      expect(_metric(r, 'id_confusion'), 'TP=3 · FN=1 · FP=1 · TN=2');
      expect(_metric(r, 'id_far'), '33.3% (1 из 3)');
      expect(_metric(r, 'id_frr'), '25.0% (1 из 4)');
      expect(_metric(r, 'id_eer'), isNot(startsWith('—')));
    });

    test('живость: APCER, BPCER, ACER и зоны', () {
      final r = _report();
      expect(_metric(r, 'lv_checked'), '11');
      expect(_metric(r, 'lv_apcer'), '33.3% (1 из 3)');
      expect(_metric(r, 'lv_bpcer'), '12.5% (1 из 8)');
      expect(_metric(r, 'lv_acer'), '22.9%');
      expect(_metric(r, 'lv_thermal_face_rate'), '81.8% (9 из 11)');
      expect(_metric(r, 'lv_zone_nose'), '81.8% (9 из 11)');
      expect(_metric(r, 'lv_zone_mouth'), '72.7% (8 из 11)');
    });

    test('без сценария разметка автоматическая', () {
      final t0 = DateTime(2026, 9, 14, 12);
      final rejectedThenIn = _attempt(1, ExperimentScenario.unset,
          AttemptOutcome.notIdentified, score: 0.9, at: t0);
      final success = _attempt(2, ExperimentScenario.unset, AttemptOutcome.accepted,
          score: 0.98, identified: true, at: t0.add(const Duration(minutes: 1)));
      final rejectedAlone = _attempt(3, ExperimentScenario.unset,
          AttemptOutcome.notIdentified, score: 0.8,
          at: t0.add(const Duration(minutes: 30)));
      final r = _report([rejectedThenIn, success, rejectedAlone]);
      expect(r.truthOf(rejectedThenIn), GroundTruth.genuine);
      expect(r.truthOf(success), GroundTruth.genuine);
      expect(r.truthOf(rejectedAlone), GroundTruth.impostor);
    });

    test('CSV: заголовок, строка на попытку, экранирование', () {
      final csv = _report().toCsv();
      final lines = csv.trim().split('\n');
      expect(lines, hasLength(13));
      expect(lines.first, startsWith('experiment;attempt;timestamp;scenario;mode'));
      expect(lines[1].split(';')[4], 'login');
      expect(lines.first.split(';'), contains('template_source'));
      expect(lines.skip(1).every((l) => l.startsWith('7;')), isTrue);
      expect(csv, contains('"схожесть 90%; порог 95%"'));
      final columns = lines.first.split(';').length;
      expect(lines[1].split(';').length, columns);
    });

    test('Markdown: номер эксперимента, все метрики и столбцы описаны', () {
      final r = _report();
      final md = r.toMarkdown();
      expect(md, startsWith('# Отчёт по эксперименту № 7'));
      for (final m in r.metrics) {
        expect(md, contains(m.name));
        expect(md, contains(m.description));
      }
      for (final c in ExperimentReport.columns) {
        expect(md, contains('`${c.name}`'));
      }
      expect(md, contains('| 0.95 ←'));
    });
  });
}
