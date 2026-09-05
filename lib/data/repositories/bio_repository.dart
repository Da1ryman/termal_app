import 'package:uuid/uuid.dart';

import '../../thermal/recognition_service.dart';
import '../models/bio_template.dart';
import '../vault_service.dart';

/// Профиль владельца: набор тепловых шаблонов.
/// Исходные кадры не сохраняются — только векторы признаков, и те шифруются.
class BioRepository {
  BioRepository(this._vault);

  final VaultService _vault;
  static const String _entry = 'bio';
  static const _uuid = Uuid();

  final List<BioTemplate> _templates = [];

  List<BioTemplate> get templates => List.unmodifiable(_templates);
  int get count => _templates.length;
  bool get isEnrolled => _templates.isNotEmpty;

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
    final raw = await _vault.readJson(_entry);
    if (raw is List) {
      for (final e in raw) {
        try {
          _templates.add(BioTemplate.fromJson((e as Map).cast<String, dynamic>()));
        } catch (_) {}
      }
    }
  }

  Future<void> _persist() =>
      _vault.writeJson(_entry, _templates.map((t) => t.toJson()).toList());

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

  Future<void> remove(String id) async {
    _templates.removeWhere((t) => t.id == id);
    await _persist();
  }

  Future<void> clear() async {
    _templates.clear();
    await _persist();
  }

  void clearMemory() => _templates.clear();
}
