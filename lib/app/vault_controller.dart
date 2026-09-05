import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/app_logger.dart';
import '../data/models/app_settings.dart';
import '../data/models/stats.dart';
import '../data/models/vault_file.dart';
import '../data/repositories/bio_repository.dart';
import '../data/repositories/files_repository.dart';
import '../data/repositories/notes_repository.dart';
import '../data/repositories/stats_repository.dart';
import '../data/vault_service.dart';
import '../thermal/camera_service.dart';
import '../thermal/recognition_service.dart';
import '../thermal/thermal_frame.dart';
import '../thermal/thermal_service.dart';

enum AppLockState { loading, needsEnrollment, locked, unlocked }

/// Совмещённый кадр: температура плюс снимок видимого диапазона.
class FusedCapture {
  const FusedCapture(this.frame, this.photo);
  final ThermalFrame frame;
  final Uint8List? photo;
}

/// Почему вход не состоялся.
enum LoginFailure { lockedOut, noProfile, sensorError, notRecognized, keyUnavailable, invalidPassword }

class LoginOutcome {
  const LoginOutcome({this.result, this.failure, this.message});
  final RecognitionResult? result;
  final LoginFailure? failure;
  final String? message;

  bool get success => failure == null;
}

/// Единая точка состояния приложения: замок, репозитории, сенсоры, модель.
class VaultController extends ChangeNotifier {
  VaultController() {
    notes = NotesRepository(vault);
    files = FilesRepository(vault);
    stats = StatsRepository(vault);
    bio = BioRepository(vault);
  }

  final VaultService vault = VaultService();
  final ThermalService thermal = ThermalService();
  final CameraService camera = CameraService();
  final RecognitionService recognizer = RecognitionService();

  late final NotesRepository notes;
  late final FilesRepository files;
  late final StatsRepository stats;
  late final BioRepository bio;

  AppSettings settings = AppSettings()..demoMode = true;
  AppLockState state = AppLockState.loading;
  String? lastError;
  DateTime? sessionStarted;

  ThermalFrame? lastFrame;
  Uint8List? lastPhoto;
  RecognitionResult? lastRecognition;

  bool get isUnlocked => state == AppLockState.unlocked;
  bool get cameraAvailable => false;

  Future<void> init() async {
    AppLogger.step('INIT', 'Старт инициализации VaultController');
    await vault.init();
    settings.demoMode = true;
    state = vault.exists ? AppLockState.locked : AppLockState.needsEnrollment;
    AppLogger.step('ROUTING', 'Определено начальное состояние: $state', 'Существует vault: ${vault.exists}');
    notifyListeners();
  }

  // --- Камера (отключена для тестов) ---

  Future<bool> startCamera() async {
    AppLogger.step('CAMERA', 'Вызов startCamera() пропущен (камера отключена)');
    return false;
  }

  Future<void> stopCamera() async {
    // no-op
  }

  // --- Вход по паролю ---

  Future<bool> passwordLogin(String password) async {
    AppLogger.step('AUTH', 'Проверка пароля для входа...');
    final result = await vault.unlock(password: password);
    if (result == UnlockResult.ok) {
      await _loadAll();
      state = AppLockState.unlocked;
      sessionStarted = DateTime.now();
      await stats.addLogin(LoginEvent(
        timestamp: DateTime.now(),
        method: AuthMethod.thermal,
        success: true,
        latencyMs: 10,
        reason: 'вход по паролю',
      ));
      AppLogger.success('AUTH', 'Вход по паролю успешен! Экран переключён на HomeShell');
      notifyListeners();
      return true;
    } else {
      AppLogger.warn('AUTH', 'Вход не удался: неверный пароль');
      notifyListeners();
      return false;
    }
  }

  // --- Первичная регистрация по паролю ---

  Future<void> enrollWithPassword(String password) async {
    AppLogger.step('ENROLL', 'Первичная настройка: создание хранилища с паролем');
    await vault.createVault(password: password);
    await _loadAll();

    // Создаём начальный демонстрационный биоэталон
    final demoFrame = thermal.demoFrame();
    final signature = recognizer.extract(demoFrame);
    await bio.enroll(signature);

    await saveSettings();
    state = AppLockState.unlocked;
    sessionStarted = DateTime.now();
    await stats.addLogin(LoginEvent(
      timestamp: DateTime.now(),
      method: AuthMethod.thermal,
      success: true,
      latencyMs: 0,
      reason: 'первичная настройка хранилища',
    ));
    AppLogger.success('ENROLL', 'Хранилище создано, переход в основное приложение');
    notifyListeners();
  }

  // --- Регистрация профиля (для совместимости) ---

  Future<void> beginEnrollment() async {
    AppLogger.step('ENROLL', 'beginEnrollment вызван');
    if (!vault.exists) {
      await vault.createVault(password: '1234');
      await _loadAll();
      stats.firstSeen = DateTime.now();
    } else if (!vault.isUnlocked) {
      await vault.unlock(password: '1234');
      await _loadAll();
    }
    notifyListeners();
  }

  Future<void> enrollFrame(ThermalFrame frame) async {
    AppLogger.step('BIO', 'Добавление эталона термограммы в профиль');
    final signature = recognizer.extract(frame);
    await bio.enroll(signature);
    notifyListeners();
  }

  Future<void> finishEnrollment() async {
    AppLogger.step('ENROLL', 'Завершение первичной настройки');
    await saveSettings();
    state = AppLockState.unlocked;
    sessionStarted = DateTime.now();
    notifyListeners();
  }

  Future<void> cancelEnrollment() async {
    AppLogger.warn('ENROLL', 'Отмена настройки, сброс хранилища');
    await vault.wipe();
    _closeSession();
    state = AppLockState.needsEnrollment;
    notifyListeners();
  }

  // --- Тепловой вход (в тестовом режиме через мок) ---

  Future<LoginOutcome> thermalLogin() async {
    AppLogger.step('AUTH', 'Запуск теплового входа (тестовый безопасный режим)');
    final sw = Stopwatch()..start();
    final unlocked = await vault.unlock();
    if (unlocked != UnlockResult.ok) {
      AppLogger.warn('AUTH', 'Ошибка открытия хранилища при тепловом входе');
      return const LoginOutcome(
        failure: LoginFailure.keyUnavailable,
        message: 'Не удалось открыть хранилище',
      );
    }

    try {
      await _loadAll();

      if (!bio.isEnrolled) {
        // Добавим демо-шаблон, чтобы не было ошибки пустого профиля
        final demoSig = recognizer.extract(thermal.demoFrame());
        await bio.enroll(demoSig);
      }

      final capture = await captureFused();
      lastFrame = capture.frame;
      lastPhoto = capture.photo;

      final result =
          recognizer.match(capture.frame, bio.templates, settings.matchThreshold);
      lastRecognition = result;
      sw.stop();

      state = AppLockState.unlocked;
      sessionStarted = DateTime.now();
      AppLogger.success('AUTH', 'Тестовый тепловой вход выполнен! Разблокировано.');
      notifyListeners();
      return LoginOutcome(result: result);
    } catch (e) {
      AppLogger.err('AUTH', 'Исключение при тепловом входе', e);
      _closeSession();
      lastError = '$e';
      notifyListeners();
      return LoginOutcome(failure: LoginFailure.sensorError, message: '$e');
    }
  }

  Future<RecognitionResult> verifyThermal({bool stranger = false}) async {
    AppLogger.step('THERMAL', 'Верификация термограммы в настройках (stranger: $stranger)');
    final capture = await captureFused(stranger: stranger);
    lastFrame = capture.frame;
    lastPhoto = capture.photo;
    final result =
        recognizer.match(capture.frame, bio.templates, settings.matchThreshold);
    lastRecognition = result;
    notifyListeners();
    return result;
  }

  Future<void> _loadAll() async {
    AppLogger.step('DATA', 'Загрузка данных разделов (заметки, файлы, биометрия, настройки)...');
    final raw = await vault.readJson('settings');
    settings = raw is Map
        ? AppSettings.fromJson(raw.cast<String, dynamic>())
        : (AppSettings()..demoMode = true);
    await Future.wait([
      notes.load(),
      files.load(),
      stats.load(),
      bio.load(),
    ]);
    AppLogger.success('DATA', 'Данные разделов загружены', 'Заметок: ${notes.count}, Файлов: ${files.count}');
  }

  void _closeSession() {
    AppLogger.step('SESSION', 'Закрытие сессии пользователя');
    vault.lock();
    notes.clearMemory();
    files.clearMemory();
    stats.clearMemory();
    bio.clearMemory();
    lastFrame = null;
    lastPhoto = null;
    lastRecognition = null;
    sessionStarted = null;
    state = vault.exists ? AppLockState.locked : AppLockState.needsEnrollment;
  }

  Future<void> lock({bool auto = false}) async {
    AppLogger.step('LOCK', auto ? 'Автоблокировка по таймеру' : 'Ручная блокировка пользователем');
    if (isUnlocked && auto) {
      await stats.bump((c) => c.autoLocks++);
    }
    _closeSession();
    notifyListeners();
  }

  // --- Сенсоры (мок-кадры без обращения к оборудованию) ---

  Future<FusedCapture> captureFused({bool stranger = false}) async {
    AppLogger.step('THERMAL', 'captureFused(): получение тестового термокадра');
    final frame = thermal.demoFrame(
      identitySeed: stranger ? Random().nextInt(9000) + 100 : 7,
    );
    return FusedCapture(frame, null);
  }

  Future<FusedCapture> captureAndRemember() async {
    final capture = await captureFused();
    lastFrame = capture.frame;
    lastPhoto = capture.photo;
    await stats.bump((c) => c.captures++);
    AppLogger.step('THERMAL', 'Тестовый кадр зафиксирован в памяти');
    notifyListeners();
    return capture;
  }

  Future<void> saveSettings() async {
    AppLogger.step('SETTINGS', 'Сохранение настроек');
    await vault.writeJson('settings', settings.toJson());
    notifyListeners();
  }

  // --- Действия с файлами и хранилищем ---

  Future<VaultFile> saveFrameToVault(
    ThermalFrame frame, {
    Uint8List? photo,
    String? name,
  }) async {
    final ts = frame.capturedAt;
    final fileName = name ??
        'Термограмма ${ts.day.toString().padLeft(2, '0')}.'
            '${ts.month.toString().padLeft(2, '0')} '
            '${ts.hour.toString().padLeft(2, '0')}:'
            '${ts.minute.toString().padLeft(2, '0')}.thermal';
    AppLogger.step('FILES', 'Сохранение снимка в хранилище: $fileName');
    final file = await files.add(
      name: fileName,
      bytes: frame.toBytes(photo: photo),
      extensionOverride: 'thermal',
      thermalMeta: {
        'width': frame.width,
        'height': frame.height,
        'min': frame.minTemp,
        'max': frame.maxTemp,
        'avg': frame.avgTemp,
        'source': frame.source,
        'withPhoto': false,
      },
    );
    await stats.bump((c) => c.filesAdded++);
    AppLogger.success('FILES', 'Снимок успешно сохранён в хранилище!');
    notifyListeners();
    return file;
  }

  Future<VaultFile> importFile(String name, Uint8List bytes) async {
    AppLogger.step('FILES', 'Импорт файла: $name (${bytes.length} байт)');
    final file = await files.add(name: name, bytes: bytes);
    await stats.bump((c) => c.filesAdded++);
    AppLogger.success('FILES', 'Файл успешно импортирован!');
    notifyListeners();
    return file;
  }

  Future<Uint8List?> openFile(VaultFile file) async {
    AppLogger.step('FILES', 'Чтение файла: ${file.name}');
    final bytes = await files.read(file.id);
    await stats.bump((c) => c.filesOpened++);
    return bytes;
  }

  Future<void> deleteFile(String id) async {
    AppLogger.step('FILES', 'Удаление файла $id');
    await files.delete(id);
    notifyListeners();
  }

  Future<void> wipeEverything() async {
    AppLogger.warn('VAULT', 'wipeEverything(): полный сброс данных');
    await vault.wipe();
    _closeSession();
    settings = AppSettings()..demoMode = true;
    state = AppLockState.needsEnrollment;
    notifyListeners();
  }
}
