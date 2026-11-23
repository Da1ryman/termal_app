import 'package:uuid/uuid.dart';

import '../models/note.dart';
import '../vault_service.dart';

/// Заметки. Весь список хранится одним зашифрованным контейнером notes.bin.
class NotesRepository {
  NotesRepository(this._vault);

  final VaultService _vault;
  static const String _entry = 'notes';
  static const _uuid = Uuid();

  final List<Note> _notes = [];

  /// Отсортированная копия — до следующего изменения списка.
  List<Note>? _sorted;

  List<Note> get notes => _sorted ??= List.unmodifiable([..._notes]
    ..sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.updatedAt.compareTo(a.updatedAt);
    }));

  int get count => _notes.length;

  int get totalWords =>
      _notes.fold(0, (sum, n) => sum + n.wordCount);

  Future<void> load() async {
    _notes.clear();
    _sorted = null;
    final raw = await _vault.readJson(_entry);
    if (raw is List) {
      for (final item in raw) {
        try {
          _notes.add(Note.fromJson((item as Map).cast<String, dynamic>()));
        } catch (_) {
          // Пропускаем повреждённую запись, остальные сохраняем.
        }
      }
    }
  }

  Future<void> _persist() {
    _sorted = null;
    return _vault.writeJson(_entry, _notes.map((n) => n.toJson()).toList());
  }

  Future<Note> create({String title = '', String body = ''}) async {
    final now = DateTime.now();
    final note = Note(
      id: _uuid.v4(),
      title: title,
      body: body,
      createdAt: now,
      updatedAt: now,
    );
    _notes.add(note);
    await _persist();
    return note;
  }

  Future<void> update(Note note) async {
    final idx = _notes.indexWhere((n) => n.id == note.id);
    if (idx == -1) return;
    _notes[idx] = note;
    await _persist();
  }

  Future<void> delete(String id) async {
    _notes.removeWhere((n) => n.id == id);
    await _persist();
  }

  Future<void> togglePin(String id) async {
    final idx = _notes.indexWhere((n) => n.id == id);
    if (idx == -1) return;
    _notes[idx] = _notes[idx].copyWith(pinned: !_notes[idx].pinned);
    await _persist();
  }

  void clearMemory() {
    _notes.clear();
    _sorted = null;
  }
}
