import 'dart:collection';

import 'package:uuid/uuid.dart';

import '../../thermal/recognition_service.dart';
import '../../vision/face_geometry.dart';
import '../models/bio_template.dart';
import '../vault_service.dart';

/// Профиль владельца: набор тепловых шаблонов.
/// Исходные кадры не сохраняются — только векторы признаков, и те шифруются.
class BioRepository {
  BioRepository(this._vault);

  final VaultService _vault;
  static const String _entry = 'bio';
  static const String _experimentPrefix = 'exp:';
  static const _uuid = Uuid();

  final List<BioTemplate> _templates = [];

  /// Эталоны, разложенные по меткам. Строится лениво и сбрасывается при
  /// любом изменении набора: экраны спрашивают эталоны на каждой перестройке.
  Map<String, List<BioTemplate>>? _byLabel;

  Map<String, List<BioTemplate>> get _labelIndex => _byLabel ??= () {
        final map = <String, List<BioTemplate>>{};
        for (final t in _templates) {
          (map[t.label] ??= []).add(t);
        }
        return {
          for (final e in map.entries)
            e.key: List<BioTemplate>.unmodifiable(e.value),
        };
      }();

  void _changed() => _byLabel = null;

  List<BioTemplate> _labeled(String label) =>
      _labelIndex[label] ?? const <BioTemplate>[];

  late final List<BioTemplate> templates = UnmodifiableListView(_templates);
  int get count => _templates.length;
  bool get isEnrolled => _templates.isNotEmpty;

  /// Эталоны лица с обычной камеры — по ним идёт вход.
  List<BioTemplate> get faceTemplates => _labeled(FaceGeometry.templateLabel);
  int get faceCount => faceTemplates.length;
  bool get hasFaceProfile => faceTemplates.isNotEmpty;

  DateTime? get lastEnrolled =>
      _templates.isEmpty ? null : _templates.last.createdAt;

  /// Средняя температура окружения при регистрации — если текущая сцена
  /// сильно отличается, распознавание будет менее уверенным.
  double get referenceAmbient => _templates.isEmpty
      ? 0
      : _templates.map((t) => t.ambient).reduce((a, b) => a + b) /
          _templates.length;

  Future<void> load() async {
    _templates.clear();
    _changed();
    final raw = await _vault.readJson(_entry);
    if (raw is List) {
      for (final e in raw) {
        try {
          _templates.add(BioTemplate.fromJson((e as Map).cast<String, dynamic>()));
        } catch (_) {}
      }
    }
  }

  Future<void> _persist() {
    _changed();
    return _vault.writeJson(_entry, _templates.map((t) => t.toJson()).toList());
  }

  Future<BioTemplate> enroll(ThermalSignature signature) async {
    final template = BioTemplate(
      id: _uuid.v4(),
      createdAt: DateTime.now(),
      vector: signature.vector,
      ambient: signature.ambient,
    );
    _templates.add(template);
    if (_templates.length > RecognitionService.maxTemplates) {
      _templates.removeRange(0, _templates.length - RecognitionService.maxTemplates);
    }
    await _persist();
    return template;
  }

  /// Эталон лица владельца — геометрический дескриптор с обычной камеры.
  Future<BioTemplate> enrollFace(List<double> vector) =>
      _enrollLabeled(FaceGeometry.templateLabel, vector);

  /// Метка эталонов конкретного опыта.
  static String experimentLabel(int experiment) => '$_experimentPrefix$experiment';

  /// Эталоны опыта — с ними сравниваются его попытки. Вход в хранилище
  /// их не использует.
  List<BioTemplate> experimentTemplates(int experiment) =>
      _labeled(experimentLabel(experiment));

  Future<BioTemplate> enrollExperiment(int experiment, List<double> vector) =>
      _enrollLabeled(experimentLabel(experiment), vector);

  Future<void> clearExperiment(int experiment) async {
    final label = experimentLabel(experiment);
    _templates.removeWhere((t) => t.label == label);
    await _persist();
  }

  /// Новый эталон с меткой [label]. Сверх [FaceGeometry.maxTemplates] в том же
  /// наборе вытесняются самые старые.
  Future<BioTemplate> _enrollLabeled(String label, List<double> vector) async {
    final template = BioTemplate(
      id: _uuid.v4(),
      createdAt: DateTime.now(),
      vector: vector,
      ambient: 0,
      label: label,
    );
    _templates.add(template);
    final same = _templates.where((t) => t.label == label).toList();
    if (same.length > FaceGeometry.maxTemplates) {
      final stale = same
          .take(same.length - FaceGeometry.maxTemplates)
          .map((t) => t.id)
          .toSet();
      _templates.removeWhere((t) => stale.contains(t.id));
    }
    await _persist();
    return template;
  }

  Future<void> remove(String id) async {
    _templates.removeWhere((t) => t.id == id);
    await _persist();
  }

  Future<void> clear() async {
    _templates.clear();
    await _persist();
  }

  /// Сброс профиля владельца: эталоны опытов остаются.
  Future<void> clearProfile() async {
    _templates.removeWhere((t) => !t.label.startsWith(_experimentPrefix));
    await _persist();
  }

  void clearMemory() {
    _templates.clear();
    _changed();
  }
}
