import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../crypto/crypto_service.dart';
import '../platform/device_key_service.dart';

/// Результат попытки снять ключ с устройства.
enum UnlockResult { ok, locked, corrupted, noVault }

class VaultLockoutInfo {
  const VaultLockoutInfo(this.failedAttempts, this.lockedUntil);
  final int failedAttempts;
  final DateTime? lockedUntil;

  Duration get remaining {
    if (lockedUntil == null) return Duration.zero;
    final d = lockedUntil!.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  bool get isLocked => remaining > Duration.zero;
}

/// Файловое хранилище с шифрованием AES-256-GCM.
///
/// На диске:
///   vault/header.json      — открытая часть: способ защиты, обёрнутый ключ
///   vault/*.bin            — зашифрованные контейнеры (заметки, индекс, статистика)
///   vault/blobs/`<id>`.bin — зашифрованное содержимое файлов
///
/// Пароля нет: ключ данных заворачивает устройство (AndroidKeyStore), а право
/// им воспользоваться подтверждает распознавание по термограмме.
class VaultService {
  VaultService({DeviceKeyService? deviceKey})
      : deviceKey = deviceKey ?? DeviceKeyService();

  static const String headerFile = 'header.json';
  static const int _maxAttemptsBeforeDelay = 4;

  final DeviceKeyService deviceKey;

  late final Directory _root;
  bool _initialized = false;

  Directory get root => _root;
  bool get isInitialized => _initialized;

  Map<String, dynamic>? _header;
  Uint8List? _dek;

  bool get exists => _header != null;
  bool get isUnlocked => _dek != null;

  Future<void> init() async {
    final base = await getApplicationDocumentsDirectory();
    _root = Directory('${base.path}${Platform.pathSeparator}vault');
    if (!await _root.exists()) {
      await _root.create(recursive: true);
    }
    final blobs = Directory(_blobsPath);
    if (!await blobs.exists()) {
      await blobs.create(recursive: true);
    }
    await deviceKey.probe();
    await _loadHeader();
    _initialized = true;
  }

  String get _headerPath => '${_root.path}${Platform.pathSeparator}$headerFile';
  String get _blobsPath => '${_root.path}${Platform.pathSeparator}blobs';

  String _entryPath(String name) =>
      '${_root.path}${Platform.pathSeparator}$name.bin';

  String blobPath(String id) => '$_blobsPath${Platform.pathSeparator}$id.bin';

  Future<void> _loadHeader() async {
    final f = File(_headerPath);
    if (!await f.exists()) {
      _header = null;
      return;
    }
    try {
      _header = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      _header = null;
    }
  }

  Future<void> _saveHeader() async {
    await File(_headerPath).writeAsString(jsonEncode(_header));
  }

  VaultLockoutInfo get lockout {
    final h = _header;
    if (h == null) return const VaultLockoutInfo(0, null);
    final until = h['lockedUntil'] as String?;
    return VaultLockoutInfo(
      h['failedAttempts'] as int? ?? 0,
      until == null ? null : DateTime.tryParse(until),
    );
  }

  DateTime? get createdAt {
    final v = _header?['createdAt'] as String?;
    return v == null ? null : DateTime.tryParse(v);
  }

  /// Как защищён ключ этого конкретного хранилища (записано при создании).
  KeyProtection get protection {
    final name = _header?['protection'] as String?;
    return KeyProtection.values.firstWhere(
      (p) => p.name == name,
      orElse: () => deviceKey.protection,
    );
  }

  String get protectionDescription => switch (protection) {
        KeyProtection.hardware =>
          'AndroidKeyStore, аппаратный ключ, требует разблокированного экрана',
        KeyProtection.keystoreSoftware =>
          'AndroidKeyStore, программная реализация',
        KeyProtection.file => 'файл на устройстве (KeyStore недоступен)',
      };

  /// Флаг демо-источника нужен экрану входа ещё до появления ключа,
  /// поэтому дублируется в открытой части заголовка.
  bool get demoModeHint => _header?['demoMode'] as bool? ?? false;

  Future<void> setDemoModeHint(bool value) async {
    if (_header == null) return;
    _header!['demoMode'] = value;
    await _saveHeader();
  }

  /// Создание хранилища: случайный ключ данных заворачивается устройством.
  Future<void> createVault() async {
    final dek = CryptoService.newKey();
    final wrapped = await deviceKey.wrap(dek);

    _header = {
      'version': 2,
      'createdAt': DateTime.now().toIso8601String(),
      'cipher': 'AES-256-GCM',
      'protection':
          (wrapped == null ? KeyProtection.file : deviceKey.protection).name,
      'wrappedKey': base64Encode(wrapped ?? dek),
      'failedAttempts': 0,
      'lockedUntil': null,
    };
    await _saveHeader();
    _dek = dek;
  }

  /// Снимает ключ с устройства. Вызывается перед распознаванием: шаблоны
  /// профиля тоже зашифрованы, и без ключа сравнивать не с чем. Если
  /// распознавание не прошло, сессию нужно немедленно закрыть через [lock].
  Future<UnlockResult> unlock() async {
    final h = _header;
    if (h == null) return UnlockResult.noVault;
    if (lockout.isLocked) return UnlockResult.locked;

    final stored = Uint8List.fromList(base64Decode(h['wrappedKey'] as String));

    if ((h['protection'] as String?) == KeyProtection.file.name) {
      _dek = stored;
      return UnlockResult.ok;
    }

    final dek = await deviceKey.unwrap(stored);
    if (dek == null) return UnlockResult.corrupted;
    _dek = dek;
    return UnlockResult.ok;
  }

  /// Неудачное распознавание: считаем попытки и вводим паузу,
  /// чтобы нельзя было перебирать кадры подряд.
  Future<void> registerFailure() async {
    final h = _header;
    if (h == null) return;
    final attempts = (h['failedAttempts'] as int? ?? 0) + 1;
    h['failedAttempts'] = attempts;
    if (attempts >= _maxAttemptsBeforeDelay) {
      // Экспоненциальная задержка: 15 с, 30 с, 60 с, ... максимум 15 минут.
      final step = attempts - _maxAttemptsBeforeDelay;
      final seconds = (15 * (1 << step)).clamp(15, 900);
      h['lockedUntil'] =
          DateTime.now().add(Duration(seconds: seconds)).toIso8601String();
    }
    await _saveHeader();
  }

  Future<void> resetFailures() async {
    final h = _header;
    if (h == null) return;
    h['failedAttempts'] = 0;
    h['lockedUntil'] = null;
    await _saveHeader();
  }

  void lock() {
    final dek = _dek;
    if (dek != null) {
      // Затираем ключ в памяти перед освобождением ссылки.
      for (var i = 0; i < dek.length; i++) {
        dek[i] = 0;
      }
    }
    _dek = null;
  }

  // --- Работа с зашифрованными контейнерами ---

  Uint8List get _key {
    final k = _dek;
    if (k == null) {
      throw StateError('Хранилище заблокировано');
    }
    return k;
  }

  /// Возвращает null, если контейнера ещё нет или он не читается.
  /// Заблокированное хранилище — не «пустое»: в этом случае бросается
  /// StateError, чтобы данные случайно не перезаписались пустышкой.
  Future<dynamic> readJson(String name) async {
    final key = _key;
    final f = File(_entryPath(name));
    if (!await f.exists()) return null;
    try {
      return CryptoService.decryptJson(key, await f.readAsBytes());
    } catch (_) {
      return null;
    }
  }

  Future<void> writeJson(String name, Object? value) async {
    final data = CryptoService.encryptJson(_key, value);
    final tmp = File('${_entryPath(name)}.tmp');
    await tmp.writeAsBytes(data, flush: true);
    await tmp.rename(_entryPath(name));
  }

  Future<Uint8List?> readBlob(String id) async {
    final key = _key;
    final f = File(blobPath(id));
    if (!await f.exists()) return null;
    return CryptoService.decrypt(key, await f.readAsBytes());
  }

  Future<int> writeBlob(String id, Uint8List plain) async {
    final data = CryptoService.encrypt(_key, plain);
    final f = File(blobPath(id));
    await f.writeAsBytes(data, flush: true);
    return data.length;
  }

  Future<void> deleteBlob(String id) async {
    final f = File(blobPath(id));
    if (await f.exists()) {
      await f.delete();
    }
  }

  /// Суммарный объём зашифрованных данных на диске.
  Future<int> diskUsage() async {
    if (!_initialized) return 0;
    var total = 0;
    await for (final e in _root.list(recursive: true, followLinks: false)) {
      if (e is File) {
        total += await e.length();
      }
    }
    return total;
  }

  Future<int> blobCount() async {
    if (!_initialized) return 0;
    final dir = Directory(_blobsPath);
    if (!await dir.exists()) return 0;
    return dir.listSync().whereType<File>().length;
  }

  /// Полное уничтожение хранилища вместе с ключевым материалом.
  Future<void> wipe() async {
    lock();
    if (await _root.exists()) {
      await _root.delete(recursive: true);
    }
    await _root.create(recursive: true);
    await Directory(_blobsPath).create(recursive: true);
    _header = null;
  }
}
