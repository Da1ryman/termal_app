
import 'package:flutter/foundation.dart';

import 'package:uuid/uuid.dart';

import '../../crypto/crypto_service.dart';
import '../models/vault_file.dart';
import '../vault_service.dart';

/// Файловое хранилище: метаданные — в files.bin, содержимое — в `blobs/<id>.bin`.
/// И то и другое зашифровано AES-256-GCM на ключе хранилища.
class FilesRepository {
  FilesRepository(this._vault);

  final VaultService _vault;
  static const String _entry = 'files';
  static const _uuid = Uuid();

  final List<VaultFile> _files = [];

  /// Отсортированная копия — до следующего изменения списка.
  List<VaultFile>? _sorted;

  List<VaultFile> get files => _sorted ??= List.unmodifiable(
        [..._files]..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      );

  int get count => _files.length;

  int get totalSize => _files.fold(0, (sum, f) => sum + f.size);

  Map<VaultFileKind, int> get byKind {
    final map = <VaultFileKind, int>{};
    for (final f in _files) {
      map[f.kind] = (map[f.kind] ?? 0) + 1;
    }
    return map;
  }

  Future<void> load() async {
    _files.clear();
    _sorted = null;
    final raw = await _vault.readJson(_entry);
    if (raw is List) {
      for (final item in raw) {
        try {
          _files.add(VaultFile.fromJson((item as Map).cast<String, dynamic>()));
        } catch (_) {
          // Пропускаем повреждённую запись.
        }
      }
    }
  }

  Future<void> _persist() {
    _sorted = null;
    return _vault.writeJson(_entry, _files.map((f) => f.toJson()).toList());
  }

  Future<VaultFile> add({
    required String name,
    required Uint8List bytes,
    String? extensionOverride,
    Map<String, dynamic>? thermalMeta,
    String note = '',
  }) async {
    final id = _uuid.v4();
    final ext = extensionOverride ??
        (name.contains('.') ? name.split('.').last.toLowerCase() : '');
    // Хеш большого файла считается в фоне, параллельно с записью на диск.
    final hash = compute(CryptoService.sha256Base64, bytes);
    await _vault.writeBlob(id, bytes);

    final file = VaultFile(
      id: id,
      name: name,
      extension: ext,
      size: bytes.length,
      createdAt: DateTime.now(),
      kind: VaultFile.kindForExtension(ext),
      sha256: await hash,
      note: note,
      thermalMeta: thermalMeta,
    );
    _files.add(file);
    await _persist();
    return file;
  }

  Future<Uint8List?> read(String id) => _vault.readBlob(id);

  /// Проверка целостности: расшифровать и сверить SHA-256.
  Future<bool> verify(VaultFile file) async {
    try {
      final bytes = await _vault.readBlob(file.id);
      if (bytes == null) return false;
      return await compute(CryptoService.sha256Base64, bytes) == file.sha256;
    } catch (_) {
      return false;
    }
  }

  Future<void> rename(String id, String name) async {
    final idx = _files.indexWhere((f) => f.id == id);
    if (idx == -1) return;
    _files[idx] = _files[idx].copyWith(name: name);
    await _persist();
  }

  Future<void> delete(String id) async {
    _files.removeWhere((f) => f.id == id);
    await _vault.deleteBlob(id);
    await _persist();
  }

  void clearMemory() {
    _files.clear();
    _sorted = null;
  }
}
