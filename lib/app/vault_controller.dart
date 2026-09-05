import 'dart:math';

import 'package:flutter/foundation.dart';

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
enum LoginFailure { lockedOut, noProfile, sensorError, notRecognized, keyUnavailable }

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

  AppSettings settings = AppSettings();
  AppLockState state = AppLockState.loading;
  String? lastError;
  DateTime? sessionStarted;

  ThermalFrame? lastFrame;
  Uint8List? lastPhoto;
  RecognitionResult? lastRecognition;

  bool get isUnlocked => state == AppLockState.unlocked;
  bool get cameraAvailable => camera.isReady;

  Future<void> init() async {
    await vault.init();
    settings.demoMode = vault.demoModeHint;
    state = vault.exists ? AppLockState.locked : AppLockState.needsEnrollment;
    notifyListeners();
  }

  // --- Камера ---

  /// Видоискатель нужен и до входа, поэтому включается отдельно от сессии.
  Future<bool> startCamera() async {
    if (!settings.cameraEnabled) return false;
    final ok = await camera.start(front: settings.frontCamera);
    notifyListeners();
    return ok;
  }

  Future<void> stopCamera() async {
    await camera.stop();
    notifyListeners();
  }

  // --- Регистрация профиля (первый запуск) ---

  /// Создаёт пустое хранилище, чтобы было куда писать шаблоны.
  /// Пока регистрация не завершена, состояние остаётся [needsEnrollment].
  Future<void> beginEnrollment() async {
    if (!vault.exists) {
      await vault.createVault();
      await _loadAll();
      stats.firstSeen = DateTime.now();
    } else if (!vault.isUnlocked) {
      await vault.unlock();
      await _loadAll();
    }
    notifyListeners();
  }

  Future<void> enrollFrame(ThermalFrame frame) async {
    final signature = recognizer.extract(frame);
    await bio.enroll(signature);
    notifyListeners();
  }

  Future<void> finishEnrollment() async {
    await vault.setDemoModeHint(settings.demoMode);
    await saveSettings();
    state = AppLockState.unlocked;
    sessionStarted = DateTime.now();
    await stats.addLogin(LoginEvent(
      timestamp: DateTime.now(),
      method: AuthMethod.thermal,
      success: true,
      latencyMs: 0,
      reason: 'регистрация профиля',
    ));
    notifyListeners();
  }

  /// Отказ от регистрации на полпути — хранилище не должно остаться
  /// без единого шаблона, иначе в него потом не войти.
  Future<void> cancelEnrollment() async {
    await vault.wipe();
    _closeSession();
    state = AppLockState.needsEnrollment;
    notifyListeners();
  }

  // --- Вход ---

  /// Единственный способ входа: снять термограмму и сверить её с профилем.
  ///
  /// Ключ данных снимается с устройства до сравнения — шаблоны профиля тоже
  /// зашифрованы. Если модель не узнала владельца, сессия немедленно
  /// закрывается и ключ затирается.
  Future<LoginOutcome> thermalLogin() async {
    if (vault.lockout.isLocked) {
      return const LoginOutcome(
        failure: LoginFailure.lockedOut,
        message: 'Слишком много неудачных попыток',
      );
    }

    final sw = Stopwatch()..start();
    final unlocked = await vault.unlock();
    if (unlocked != UnlockResult.ok) {
      return LoginOutcome(
        failure: unlocked == UnlockResult.locked
            ? LoginFailure.lockedOut
            : LoginFailure.keyUnavailable,
        message: switch (unlocked) {
          UnlockResult.corrupted =>
            'Устройство не отдало ключ хранилища. Разблокируйте экран и '
                'повторите попытку.',
          UnlockResult.noVault => 'Хранилище не найдено',
          _ => 'Вход временно заблокирован',
        },
      );
    }

    try {
      await _loadAll();

      if (!bio.isEnrolled) {
        _closeSession();
        return const LoginOutcome(
          failure: LoginFailure.noProfile,
          message: 'В хранилище нет ни одного эталона',
        );
      }

      final capture = await captureFused();
      lastFrame = capture.frame;
      lastPhoto = capture.photo;

      final result =
          recognizer.match(capture.frame, bio.templates, settings.matchThreshold);
      lastRecognition = result;
      sw.stop();

      await stats.addRecognition(RecognitionEvent(
        timestamp: DateTime.now(),
        score: result.score,
        threshold: result.threshold,
        accepted: result.accepted,
        latencyMs: result.latencyMs,
        ambient: result.signature.ambient,
        quality: result.signature.quality,
      ));
      await stats.addLogin(LoginEvent(
        timestamp: DateTime.now(),
        method: AuthMethod.thermal,
        success: result.accepted,
        latencyMs: sw.elapsedMilliseconds,
        reason: result.accepted
            ? ''
            : 'схожесть ${(result.score * 100).toStringAsFixed(1)}%',
      ));

      if (result.accepted) {
        await vault.resetFailures();
        // Профиль подстраивается под изменения температуры и ракурса.
        if (result.score >= settings.matchThreshold + 0.02) {
          await bio.enroll(result.signature);
        }
        state = AppLockState.unlocked;
        sessionStarted = DateTime.now();
        notifyListeners();
        return LoginOutcome(result: result);
      }

      await vault.registerFailure();
      _closeSession();
      notifyListeners();
      return LoginOutcome(
        result: result,
        failure: LoginFailure.notRecognized,
        message: 'Схожесть ${(result.score * 100).toStringAsFixed(1)}% '
            'при пороге ${(settings.matchThreshold * 100).toStringAsFixed(0)}%',
      );
    } catch (e) {
      _closeSession();
      lastError = '$e';
      notifyListeners();
      return LoginOutcome(
        failure: LoginFailure.sensorError,
        message: '$e',
      );
    }
  }

  /// Проверка модели внутри уже открытой сессии (в настройках).
  Future<RecognitionResult> verifyThermal({bool stranger = false}) async {
    final capture = await captureFused(stranger: stranger);
    lastFrame = capture.frame;
    lastPhoto = capture.photo;
    final result =
        recognizer.match(capture.frame, bio.templates, settings.matchThreshold);
    lastRecognition = result;
    await stats.addRecognition(RecognitionEvent(
      timestamp: DateTime.now(),
      score: result.score,
      threshold: result.threshold,
      accepted: result.accepted,
      latencyMs: result.latencyMs,
      ambient: result.signature.ambient,
      quality: result.signature.quality,
    ));
    notifyListeners();
    return result;
  }

  Future<void> _loadAll() async {
    final raw = await vault.readJson('settings');
    final previousDemo = settings.demoMode;
    settings = raw is Map
        ? AppSettings.fromJson(raw.cast<String, dynamic>())
        : (AppSettings()..demoMode = previousDemo);
    await Future.wait([
      notes.load(),
      files.load(),
      stats.load(),
      bio.load(),
    ]);
  }

  void _closeSession() {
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
    if (isUnlocked && auto) {
      await stats.bump((c) => c.autoLocks++);
    }
    _closeSession();
    notifyListeners();
  }

  // --- Сенсоры ---

  /// Снимает тепловой кадр и, если камера включена, синхронный снимок
  /// видимого диапазона.
  Future<FusedCapture> captureFused({bool stranger = false}) async {
    final photoFuture =
        settings.cameraEnabled && camera.isReady ? camera.capturePhoto() : null;

    final ThermalFrame frame;
    if (settings.demoMode) {
      await Future<void>.delayed(const Duration(milliseconds: 320));
      frame = thermal.demoFrame(
        identitySeed: stranger ? Random().nextInt(9000) + 100 : 7,
      );
    } else {
      frame = await thermal.capture();
    }

    final photo = photoFuture == null ? null : await photoFuture;
    return FusedCapture(frame, photo);
  }

  Future<FusedCapture> captureAndRemember() async {
    final capture = await captureFused();
    lastFrame = capture.frame;
    lastPhoto = capture.photo;
    await stats.bump((c) => c.captures++);
    notifyListeners();
    return capture;
  }

  Future<void> saveSettings() async {
    await vault.writeJson('settings', settings.toJson());
    await vault.setDemoModeHint(settings.demoMode);
    notifyListeners();
  }

  // --- Действия с содержимым ---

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
        'withPhoto': photo != null,
      },
    );
    await stats.bump((c) => c.filesAdded++);
    notifyListeners();
    return file;
  }

  Future<VaultFile> importFile(String name, Uint8List bytes) async {
    final file = await files.add(name: name, bytes: bytes);
    await stats.bump((c) => c.filesAdded++);
    notifyListeners();
    return file;
  }

  Future<Uint8List?> openFile(VaultFile file) async {
    final bytes = await files.read(file.id);
    await stats.bump((c) => c.filesOpened++);
    return bytes;
  }

  Future<void> deleteFile(String id) async {
    await files.delete(id);
    notifyListeners();
  }

  Future<void> wipeEverything() async {
    await vault.wipe();
    _closeSession();
    settings = AppSettings();
    state = AppLockState.needsEnrollment;
    notifyListeners();
  }

  @override
  void dispose() {
    camera.stop();
    super.dispose();
  }
}
