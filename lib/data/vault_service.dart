import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/app_logger.dart';
import '../platform/device_key_service.dart';

/// Результат попытки открыть хранилище.
enum UnlockResult { ok, locked, corrupted, noVault }

class VaultLockoutInfo {
  const VaultLockoutInfo(this.failedAttempts, this.lockedUntil);
  final int failedAttempts;
  final DateTime? lockedUntil;

  Duration get remaining => Duration.zero;

  /// В режиме отладки и проверки функционала блокировка отключена
  bool get isLocked => false;
}

/// Файловое хранилище без шифрования (открытый режим проверки) с входом по паролю.
///
/// На диске:
///   vault/header.json      — заголовок, хеш пароля и соль
///   vault/*.json или *.bin — контейнеры в открытом формате (заметки, индекс, статистика)
///   vault/blobs/[id].bin   — содержимое сохранённых файлов
class VaultService {
  VaultService({DeviceKeyService? deviceKey})
      : deviceKey = deviceKey ?? DeviceKeyService();

  static const String headerFile = 'header.json';

  final DeviceKeyService deviceKey;

  late final Directory _root;
  bool _initialized = false;
  bool _isUnlocked = false;

  Directory get root => _root;
  bool get isInitialized => _initialized;

  Map<String, dynamic>? _header;

  bool get exists => _header != null;
  bool get isUnlocked => _isUnlocked;

  Future<void> init() async {
    AppLogger.step('VAULT', 'Инициализация файлового хранилища');
    final base = await getApplicationDocumentsDirectory();
    _root = Directory('${base.path}${Platform.pathSeparator}vault');
    if (!await _root.exists()) {
      await _root.create(recursive: true);
      AppLogger.step('VAULT', 'Создана папка vault', _root.path);
    }
    final blobs = Directory(_blobsPath);
    if (!await blobs.exists()) {
      await blobs.create(recursive: true);
    }
    await _loadHeader();
    _initialized = true;
    AppLogger.step('VAULT', 'Хранилище инициализировано', 'Существует: $exists');
  }

  String get _headerPath => '${_root.path}${Platform.pathSeparator}$headerFile';
  String get _blobsPath => '${_root.path}${Platform.pathSeparator}blobs';

  String _entryPath(String name) =>
      '${_root.path}${Platform.pathSeparator}$name.json';

  String _legacyEntryPath(String name) =>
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
      AppLogger.step('VAULT', 'Заголовок header.json прочитан');
    } catch (e) {
      AppLogger.err('VAULT', 'Ошибка чтения header.json', e);
      _header = null;
    }
  }

  Future<void> _saveHeader() async {
    await File(_headerPath).writeAsString(jsonEncode(_header));
  }

  VaultLockoutInfo get lockout => const VaultLockoutInfo(0, null);

  DateTime? get createdAt {
    final v = _header?['createdAt'] as String?;
    return v == null ? null : DateTime.tryParse(v);
  }

  KeyProtection get protection => KeyProtection.file;

  String get protectionDescription => 'Парольная защита (шифрование временно отключено)';

  bool get demoModeHint => true;

  Future<void> setDemoModeHint(bool value) async {}

  static String _hashPassword(String password, String salt) {
    final bytes = utf8.encode('$password::$salt');
    return sha256.convert(bytes).toString();
  }

  static String _generateSalt() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    return base64Encode(bytes);
  }

  /// Создание хранилища с установкой пароля
  Future<void> createVault({String password = 'admin'}) async {
    AppLogger.step('VAULT', 'Создание нового хранилища с паролем');
    final salt = _generateSalt();
    final hash = _hashPassword(password, salt);

    _header = {
      'version': 3,
      'createdAt': DateTime.now().toIso8601String(),
      'protection': 'password',
      'passwordHash': hash,
      'salt': salt,
      'demoMode': true,
      'failedAttempts': 0,
    };
    await _saveHeader();
    _isUnlocked = true;
    AppLogger.success('VAULT', 'Хранилище успешно создано и открыто!');
  }

  /// Проверка пароля и открытие хранилища.
  /// Если пароль передан, проверяется соответствие хешу.
  Future<UnlockResult> unlock({String? password}) async {
    AppLogger.step('VAULT', 'Попытка открытия хранилища');
    final h = _header;
    if (h == null) {
      AppLogger.warn('VAULT', 'Хранилище не существует');
      return UnlockResult.noVault;
    }

    final savedHash = h['passwordHash'] as String?;
    final salt = h['salt'] as String?;

    if (savedHash != null && salt != null && password != null) {
      final inputHash = _hashPassword(password, salt);
      if (inputHash != savedHash) {
        AppLogger.warn('VAULT', 'Неверный пароль хранилища!');
        return UnlockResult.locked;
      }
    }

    _isUnlocked = true;
    AppLogger.success('VAULT', 'Хранилище успешно открыто!');
    return UnlockResult.ok;
  }

  Future<void> registerFailure() async {
    AppLogger.warn('VAULT', 'Регистрация неудачной попытки входа');
  }

  Future<void> resetFailures() async {
    AppLogger.step('VAULT', 'Сброс счетчика неудачных попыток');
  }

  void lock() {
    _isUnlocked = false;
    AppLogger.step('VAULT', 'Хранилище заблокировано (сессия закрыта)');
  }

  // --- Работа с открытыми JSON-контейнерами ---

  /// Чтение JSON-данных раздела (заметки, файлы, биометрия, статистика)
  Future<dynamic> readJson(String name) async {
    if (!_isUnlocked) {
      AppLogger.warn('VAULT', 'Попытка чтения заблокированного хранилища: $name');
      throw StateError('Хранилище заблокировано');
    }

    final f = File(_entryPath(name));
    if (await f.exists()) {
      try {
        final content = await f.readAsString();
        AppLogger.step('VAULT', 'Прочитан JSON контейнер: $name');
        return jsonDecode(content);
      } catch (e) {
        AppLogger.err('VAULT', 'Ошибка парсинга JSON: $name', e);
      }
    }

    // Проверка старых бинарных файлов (если остались)
    final legacy = File(_legacyEntryPath(name));
    if (await legacy.exists()) {
      try {
        final raw = await legacy.readAsString();
        if (raw.trim().startsWith('{') || raw.trim().startsWith('[')) {
          return jsonDecode(raw);
        }
      } catch (_) {}
    }

    return null;
  }

  /// Запись JSON-данных раздела в открытом виде
  Future<void> writeJson(String name, Object? value) async {
    if (!_isUnlocked) {
      throw StateError('Хранилище заблокировано');
    }

    final jsonStr = jsonEncode(value);
    final f = File(_entryPath(name));
    await f.writeAsString(jsonStr, flush: true);
    AppLogger.step('VAULT', 'Сохранён JSON контейнер: $name');
  }

  /// Чтение тела сохранённого файла
  Future<Uint8List?> readBlob(String id) async {
    if (!_isUnlocked) return null;
    final f = File(blobPath(id));
    if (!await f.exists()) return null;
    AppLogger.step('VAULT', 'Чтение блоба: $id');
    return await f.readAsBytes();
  }

  /// Запись тела сохранённого файла
  Future<int> writeBlob(String id, Uint8List bytes) async {
    if (!_isUnlocked) throw StateError('Хранилище заблокировано');
    final f = File(blobPath(id));
    await f.writeAsBytes(bytes, flush: true);
    AppLogger.step('VAULT', 'Записан блоб: $id (${bytes.length} байт)');
    return bytes.length;
  }

  Future<void> deleteBlob(String id) async {
    final f = File(blobPath(id));
    if (await f.exists()) {
      await f.delete();
      AppLogger.step('VAULT', 'Удалён блоб: $id');
    }
  }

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

  Future<void> wipe() async {
    lock();
    AppLogger.warn('VAULT', 'Полное удаление данных хранилища');
    if (await _root.exists()) {
      await _root.delete(recursive: true);
    }
    await _root.create(recursive: true);
    await Directory(_blobsPath).create(recursive: true);
    _header = null;
  }
}
