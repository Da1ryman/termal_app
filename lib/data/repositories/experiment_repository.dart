import '../models/experiment.dart';
import '../vault_service.dart';

/// История опытов. Хранится в отдельном зашифрованном контейнере.
class ExperimentRepository {
  ExperimentRepository(this._vault);

  final VaultService _vault;
  static const String _entry = 'experiments';

  final List<Experiment> _items = [];

  List<Experiment> get all => List.unmodifiable(_items);

  Experiment? byNumber(int number) {
    for (final e in _items) {
      if (e.number == number) return e;
    }
    return null;
  }

  Future<void> load() async {
    _items.clear();
    final raw = await _vault.readJson(_entry);
    if (raw is List) {
      for (final e in raw) {
        try {
          _items.add(Experiment.fromJson((e as Map).cast<String, dynamic>()));
        } catch (_) {}
      }
    }
  }

  Future<void> _persist() =>
      _vault.writeJson(_entry, _items.map((e) => e.toJson()).toList());

  /// Заводит опыт с номером [number]; если такой уже есть — возвращает его.
  Future<Experiment> create({
    required int number,
    String name = '',
    DateTime? createdAt,
  }) async {
    final existing = byNumber(number);
    if (existing != null) return existing;
    final experiment = Experiment(
      number: number,
      createdAt: createdAt ?? DateTime.now(),
      name: name,
    );
    _items.add(experiment);
    await _persist();
    return experiment;
  }

  Future<void> markExported(int number, [DateTime? at]) async {
    final i = _items.indexWhere((e) => e.number == number);
    if (i < 0) return;
    _items[i] = _items[i].copyWith(exportedAt: at ?? DateTime.now());
    await _persist();
  }

  void clearMemory() => _items.clear();
}
