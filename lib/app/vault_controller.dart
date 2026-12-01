import 'dart:async';
import 'dart:io' show Platform;
import 'dart:typed_data';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';

import '../core/app_logger.dart';
import '../data/export/experiment_report.dart';
import '../data/models/app_settings.dart';
import '../data/models/bio_template.dart';
import '../data/models/experiment.dart';
import '../data/models/stats.dart';
import '../data/models/vault_file.dart';
import '../data/repositories/bio_repository.dart';
import '../data/repositories/experiment_repository.dart';
import '../data/repositories/files_repository.dart';
import '../data/repositories/notes_repository.dart';
import '../data/repositories/stats_repository.dart';
import '../data/vault_service.dart';
import '../thermal/face_features.dart';
import '../thermal/face_thermal_mapper.dart';
import '../thermal/thermal_face_detector.dart';
import '../thermal/thermal_frame.dart';
import '../thermal/thermal_service.dart';
import '../vision/camera_service.dart';
import '../vision/face_geometry.dart';
import '../vision/face_identity_service.dart';

enum AppLockState { loading, needsEnrollment, locked, unlocked }

/// Этап двухэтапного входа — для подписи в интерфейсе.
enum AuthStage { idle, identifying, liveness, dual }

/// Кадр тепловизора вместе с разбором лица по нему.
class ThermalCapture {
  const ThermalCapture(this.frame, this.features, this.analysis);
  final ThermalFrame frame;
  final DetectedFaceFeatures features;
  final FaceThermalAnalysis? analysis;
}

/// Почему вход не состоялся.
enum LoginFailure {
  lockedOut,
  noProfile,
  sensorError,
  notRecognized,
  keyUnavailable,
  faceMissing,
  notLive,
  cameraError,
}

class LoginOutcome {
  const LoginOutcome({this.match, this.failure, this.message});
  final IdentityMatch? match;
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
    experiments = ExperimentRepository(vault);
  }

  final VaultService vault = VaultService();
  final ThermalService thermal = ThermalService();
  final ThermalFaceDetector faceDetector = ThermalFaceDetector();
  final CameraService camera = CameraService();
  final FaceIdentityService faceId = FaceIdentityService();

  late final NotesRepository notes;
  late final FilesRepository files;
  late final StatsRepository stats;
  late final BioRepository bio;
  late final ExperimentRepository experiments;

  AppSettings settings = AppSettings();
  AppLockState state = AppLockState.loading;
  String? lastError;
  DateTime? sessionStarted;

  ThermalFrame? lastFrame;

  /// Живые потоки кадров. Они меняются 10–30 раз в секунду, поэтому идут
  /// отдельными уведомителями: на них подписаны только видоискатели, а не
  /// все экраны, которые слушают контроллер.
  final ValueNotifier<ThermalPicture?> pictures = ValueNotifier(null);
  final ValueNotifier<FaceObservation?> observations = ValueNotifier(null);

  /// Последний кадр видоискателя (изображение с тепловизора).
  ThermalPicture? get lastPicture => pictures.value;

  /// Последний разобранный кадр видеопотока обычной камеры.
  FaceObservation? get lastObservation => observations.value;

  DetectedFaceFeatures? lastFaceFeatures;
  IdentityMatch? lastMatch;
  FaceThermalAnalysis? lastFaceAnalysis;

  StreamSubscription<ThermalPicture>? _previewSub;
  StreamSubscription<ThermalLinkStatus>? _linkSub;
  AppLifecycleListener? _lifecycle;
  int _previewViewers = 0;
  bool previewLive = false;

  /// Состояние связи с тепловизором — то, что показывает индикатор.
  ThermalLinkStatus linkStatus = ThermalLinkStatus.idle;

  /// Имя тепловизора из статуса связи — для отчёта об эксперименте.
  String? thermalDeviceName;

  /// На каком этапе сейчас вход.
  AuthStage authStage = AuthStage.idle;

  int _cameraViewers = 0;
  _ProbeCollector? _collector;

  /// Итог последней попытки в экспериментальном режиме.
  AttemptResult? lastExperimentResult;

  bool get previewActive => _previewViewers > 0;

  bool get isUnlocked => state == AppLockState.unlocked;

  /// Демо-источник кадров: включается только вручную, когда тепловизора нет.
  bool get demoMode => settings.demoMode;

  Future<void> init() async {
    await vault.init();
    settings.demoMode = vault.demoModeHint;
    state = vault.exists ? AppLockState.locked : AppLockState.needsEnrollment;
    notifyListeners();
  }

  // --- Видоискатель ---

  /// Подписывается на живой поток тепловизора. Экраны зовут её в initState,
  /// а [stopPreview] — в dispose; счётчик держит соединение ровно столько,
  /// сколько на него реально смотрят.
  ///
  /// Пока занята обычная камера, поток не открывается: одновременно с FLIR
  /// SDK она не работает. Он поднимется сам, когда камеру отпустят.
  void startPreview() {
    _previewViewers++;
    if (!camera.isActive) _openThermal();
  }

  void stopPreview() {
    if (_previewViewers > 0) _previewViewers--;
    if (_previewViewers > 0) return;
    _closeThermal();
  }

  void _openThermal() {
    if (_previewSub != null) return;
    if (settings.demoMode || !thermal.isSupported) return;

    linkStatus = const ThermalLinkStatus(ThermalLinkStage.searching);
    // Нативный слой отпускает сенсор, когда экран уходит в фон, — после
    // возврата поток нужно поднять заново.
    _lifecycle ??= AppLifecycleListener(
      onResume: () {
        if (_previewViewers > 0 && !camera.isActive) {
          unawaited(thermal.startStream());
        }
      },
    );
    _linkSub = thermal.link.listen(
      (status) {
        linkStatus = status;
        if (status.device != null) thermalDeviceName = status.device;
        if (!status.isLive) previewLive = false;
        notifyListeners();
      },
      onError: (Object e) {
        linkStatus = ThermalLinkStatus(ThermalLinkStage.error, message: '$e');
        notifyListeners();
      },
      cancelOnError: false,
    );
    _previewSub = thermal.preview.listen(
      (picture) {
        if (_previewViewers == 0) return;
        pictures.value = picture;
        // Экраны целиком перестраиваются только при смене состояния,
        // а не на каждом кадре.
        if (!previewLive) {
          previewLive = true;
          AppLogger.success(
            'THERMAL',
            'Видоискатель пошёл: ${picture.width}x${picture.height}',
          );
          notifyListeners();
        }
      },
      onError: (Object e) {
        previewLive = false;
        linkStatus = ThermalLinkStatus(ThermalLinkStage.error, message: '$e');
        AppLogger.err('THERMAL', 'Видоискатель остановлен', e);
        notifyListeners();
      },
      cancelOnError: false,
    );
    // Канал событий остаётся подписанным и после закрытия потока, поэтому
    // сессию на нативной стороне поднимаем явно.
    unawaited(thermal.startStream());
  }

  /// Закрывает поток тепловизора, не трогая счётчик зрителей.
  void _closeThermal() {
    final wasOpen = _previewSub != null;
    _previewSub?.cancel();
    _previewSub = null;
    _linkSub?.cancel();
    _linkSub = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    previewLive = false;
    pictures.value = null;
    linkStatus = ThermalLinkStatus.idle;
    if (wasOpen) unawaited(thermal.stopStream());
  }

  // --- Обычная камера: видеопоток для идентификации ---

  /// Экраны с видоискателем обычной камеры зовут в initState, парный
  /// [stopCamera] — в dispose. Камера держится, пока на неё смотрят.
  Future<void> startCamera() async {
    _cameraViewers++;
    startPreview();
    if (demoMode) await _resumeCamera();
  }

  Future<void> stopCamera() async {
    if (_cameraViewers > 0) _cameraViewers--;
    stopPreview();
    if (_cameraViewers > 0) return;
    observations.value = null;
    if (camera.isActive) await _releaseCamera();
  }

  String? get cameraError => camera.lastError;

  Future<void> _resumeCamera() async {
    if (!demoMode || _cameraViewers == 0 || camera.isReady) return;
    // Обычная камера и FLIR SDK вместе не работают: тепловой поток на это
    // время закрываем, он поднимется, когда камеру отпустят.
    _closeThermal();
    final ok = await camera.start();
    if (ok && demoMode && _cameraViewers > 0) {
      await camera.startStream(_onCameraFrame);
    } else {
      if (ok) await camera.stop();
      if (_previewViewers > 0) _openThermal();
    }
    notifyListeners();
  }

  Future<void> _releaseCamera() async {
    observations.value = null;
    await camera.stop();
    if (_previewViewers > 0) _openThermal();
    notifyListeners();
  }

  Future<void> _onCameraFrame(CameraImage image) async {
    final description = camera.description;
    if (description == null) return;
    final observation = await faceId.process(image, description);
    if (observation == null || !camera.isReady) return;
    observations.value = observation;
    _collector?.add(observation);
  }

  /// Используем только новые пары из текущей сессии FLIR.
  Future<FaceProbe> _collectSdkProbe({
    Future<_LivenessCheck>? thermalCheck,
    int frames = 5,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final sw = Stopwatch()..start();
    final collector = _ProbeCollector(frames);
    var active = true;
    var receivedVisual = false;
    Future<void> onPicture() async {
      final bytes = lastPicture?.visualBytes;
      if (bytes == null) return;
      receivedVisual = true;
      final observation = await faceId.processVisualJpeg(bytes);
      if (!active || observation == null) return;
      observations.value = observation;
      collector.add(observation);
    }
    startPreview();
    pictures.addListener(onPicture);
    try {
      final stop = Completer<void>();
      unawaited(thermalCheck?.then((check) {
        if (!check.passed) stop.complete();
      }));
      await Future.any([collector.done.future, stop.future])
          .timeout(timeout, onTimeout: () {});
      if (receivedVisual) return collector.build(sw.elapsedMilliseconds);
      return FaceProbe(descriptor: null, framesUsed: 0, framesSeen: 0,
          faceFound: false, latencyMs: sw.elapsedMilliseconds,
          failureReason: 'Нет оптических кадров от FLIR');
    } finally {
      active = false;
      pictures.removeListener(onPicture);
      stopPreview();
      observations.value = null;
    }
  }

  /// Проба лица из видеопотока: [frames] пригодных кадров (анфас, лицо
  /// крупное, контур полный) или сколько успеет набраться за [timeout].
  Future<FaceProbe> collectFaceProbe({
    int frames = 5,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!demoMode) return _collectSdkProbe(frames: frames, timeout: timeout);
    final sw = Stopwatch()..start();
    if (!camera.isReady) await _resumeCamera();
    if (!camera.isReady) {
      return FaceProbe(
        descriptor: null,
        framesUsed: 0,
        framesSeen: 0,
        faceFound: false,
        latencyMs: sw.elapsedMilliseconds,
        failureReason: camera.lastError ?? 'Камера не запущена',
      );
    }
    final collector = _ProbeCollector(frames);
    _collector = collector;
    try {
      await collector.done.future.timeout(timeout, onTimeout: () {});
    } finally {
      _collector = null;
    }
    sw.stop();
    return collector.build(sw.elapsedMilliseconds);
  }

  // --- Проверка живости: тепловизор ---

  /// Снимает кадр тепловизора и разбирает по нему лицо — второй этап
  /// проверки при входе и в опытах.
  Future<ThermalCapture> captureAndAnalyze({bool stranger = false}) async {
    final frame = settings.demoMode
        ? thermal.demoFrame(
            identitySeed: stranger ? Random().nextInt(9000) + 100 : 7,
          )
        : await thermal.capture();

    final features = faceDetector.detect(frame);
    final analysis = features.hasFace
        ? FaceThermalMapper.analyze(
            features: features,
            frame: frame,
            isFrontCamera: false,
          )
        : null;

    lastFrame = frame;
    lastFaceFeatures = features;
    lastFaceAnalysis = analysis;
    notifyListeners();
    return ThermalCapture(frame, features, analysis);
  }

  /// Вход в два этапа: сначала живость по контуру лица на термограмме, затем
  /// лицо по видеопотоку обычной камеры. Попытки входа пишутся в журнал
  /// вне опытов (номер 0) и в выгрузки опытов не попадают.
  Future<LoginOutcome> login() async {
    // Профиль и настройки лежат в зашифрованном контейнере: открываем его
    // ключом устройства. Решение о входе принимается ниже, при отказе
    // хранилище закрывается обратно.
    if (!vault.isUnlocked) {
      final unlocked = await vault.unlock(bypassPassword: true);
      if (unlocked != UnlockResult.ok) {
        return const LoginOutcome(
          failure: LoginFailure.keyUnavailable,
          message: 'Не удалось открыть хранилище ключом устройства',
        );
      }
      await _loadAll();
    }

    // Попытка, решение модели и вход — одной записью статистики. Пакет
    // закрывается до _closeSession(): та чистит статистику в памяти.
    final run = await stats.batch(() async {
      final run = await _runStages(AttemptMode.login, experiment: 0);
      await stats.addLogin(LoginEvent(
        timestamp: DateTime.now(),
        method: AuthMethod.faceThermal,
        success: run.success,
        latencyMs: run.totalMs,
        reason: run.message,
      ));
      return run;
    });

    if (!run.success) {
      AppLogger.warn('AUTH', 'Вход отклонён: ${run.message}');
      _closeSession();
      notifyListeners();
      return LoginOutcome(
        failure: _failureFor(run.outcome),
        message: run.message,
        match: run.match,
      );
    }

    // Уверенное совпадение пополняет профиль: модель следует за
    // изменениями освещения и ракурса. В сериях с чужими и атаками — нет:
    // ложный допуск не должен попасть в эталоны.
    final match = run.match!;
    final descriptor = run.descriptor;
    if (descriptor != null &&
        _mayAdaptProfile &&
        match.score >= match.threshold + 0.02) {
      await bio.enrollFace(descriptor);
    }

    state = AppLockState.unlocked;
    sessionStarted = DateTime.now();
    AppLogger.success('AUTH', 'Вход разрешён: лицо узнано, живость подтверждена');
    notifyListeners();
    return LoginOutcome(match: match);
  }

  /// Попытка эксперимента внутри открытой сессии: те же два этапа, что
  /// и при входе, но хранилище не закрывается, журнал входов не трогается
  /// и профиль не пополняется.
  Future<AttemptResult> experimentAttempt(int experiment) async {
    final run = await stats.batch(
      () => _runStages(AttemptMode.experiment, experiment: experiment),
    );
    lastExperimentResult = run;
    AppLogger.step('EXPERIMENT',
        'Попытка № ${run.record.attempt}: ${run.outcome.title}');
    notifyListeners();
    return run;
  }

  bool get _mayAdaptProfile =>
      settings.experimentScenario == ExperimentScenario.unset ||
      settings.experimentScenario == ExperimentScenario.owner;

  /// Две проверки подряд — общая часть входа и экспериментальной попытки.
  /// Итог пишется в статистику опыта [experiment].
  Future<AttemptResult> _runStages(
    AttemptMode mode, {
    required int experiment,
  }) async {
    final total = Stopwatch()..start();
    final started = DateTime.now();
    final threshold = settings.identityThreshold;
    FaceProbe? probe;
    IdentityMatch? match;
    _LivenessCheck? liveness;
    var identityMs = 0;

    // В опытах — эталоны опыта, если они есть; иначе и при входе — профиль
    // владельца.
    final experimentSet = mode == AttemptMode.experiment
        ? bio.experimentTemplates(experiment)
        : const <BioTemplate>[];
    final source = experimentSet.isEmpty
        ? TemplateSource.profile
        : TemplateSource.experiment;
    final templates = experimentSet.isEmpty ? bio.faceTemplates : experimentSet;

    Future<AttemptResult> finish(AttemptOutcome outcome, String message) async {
      total.stop();
      final record = await _recordAttempt(
        mode: mode,
        experiment: experiment,
        started: started,
        outcome: outcome,
        totalMs: total.elapsedMilliseconds,
        reason: message,
        probe: probe,
        match: match,
        liveness: liveness,
        identityMs: identityMs,
        templateSource: source,
        templateCount: templates.length,
      );
      authStage = AuthStage.idle;
      return AttemptResult(
        record: record,
        match: match,
        descriptor: probe?.descriptor,
      );
    }

    if (templates.isEmpty) {
      return finish(
        AttemptOutcome.noProfile,
        mode == AttemptMode.experiment
            ? 'Нет эталонов: добавьте эталоны участника или снимите профиль владельца'
            : 'Профиль лица не создан: сбросьте профиль и снимите эталоны '
                'обычной камерой',
      );
    }

    authStage = settings.demoMode ? AuthStage.liveness : AuthStage.dual;
    notifyListeners();
    final thermalCheck = _checkLiveness();
    final opticalCheck = settings.demoMode ? null : _collectSdkProbe(thermalCheck: thermalCheck);
    final l = await thermalCheck;
    final paired = await opticalCheck;
    liveness = l;
    if (l.error != null) return finish(AttemptOutcome.sensorError, l.error!);
    if (!l.passed) {
      return finish(AttemptOutcome.notLive, 'Живость не подтверждена: ${l.reason}');
    }

    final watch = Stopwatch()..start();
    final FaceProbe p;
    var cameraDown = false;
    if (paired != null) {
      p = paired;
      cameraDown = p.framesSeen == 0;
    } else {
      authStage = AuthStage.identifying;
      notifyListeners();
      await startCamera();
      try {
        p = await collectFaceProbe();
        cameraDown = !camera.isReady;
      } finally {
        await stopCamera();
      }
    }
    final collectedMs = (paired?.latencyMs ?? 0) + watch.elapsedMilliseconds;
    probe = p;
    identityMs = collectedMs;
    if (!p.ok) {
      return finish(
        cameraDown ? AttemptOutcome.cameraError : AttemptOutcome.noFace,
        p.failureReason ?? 'Лицо не найдено в видеопотоке',
      );
    }

    final m = FaceGeometry.match(p.descriptor!, templates, threshold);
    identityMs = collectedMs + m.latencyMs;
    match = m;
    lastMatch = m;
    await _recordRecognition(m, p, experiment);
    if (!m.accepted) {
      return finish(
        AttemptOutcome.notIdentified,
        'Лицо не узнано: схожесть ${(m.score * 100).toStringAsFixed(1)}% '
        'при пороге ${(threshold * 100).toStringAsFixed(1)}%',
      );
    }

    return finish(
      AttemptOutcome.accepted,
      'живость: ${l.zones.length} зон из 6, '
      'лицо ${(m.score * 100).toStringAsFixed(1)}%',
    );
  }

  /// Решение идентификации — в метрики модели. Разметка берётся из сценария
  /// серии; атаки сюда не пишутся: на фото владелец, и узнать его — не ошибка
  /// идентификации, отсекать атаку должна проверка живости.
  Future<void> _recordRecognition(
    IdentityMatch match,
    FaceProbe probe,
    int experiment,
  ) async {
    final scenario = settings.experimentScenario;
    if (scenario == ExperimentScenario.attack) return;
    await stats.addRecognition(RecognitionEvent(
      timestamp: DateTime.now(),
      score: match.score,
      threshold: match.threshold,
      accepted: match.accepted,
      latencyMs: probe.latencyMs + match.latencyMs,
      ambient: 0,
      quality: probe.quality,
      experiment: experiment,
      label: switch (scenario) {
        ExperimentScenario.owner => RecognitionLabel.genuine,
        ExperimentScenario.stranger => RecognitionLabel.impostor,
        _ => RecognitionLabel.unknown,
      },
    ));
  }

  static LoginFailure _failureFor(AttemptOutcome outcome) => switch (outcome) {
        AttemptOutcome.noProfile => LoginFailure.noProfile,
        AttemptOutcome.cameraError => LoginFailure.cameraError,
        AttemptOutcome.noFace => LoginFailure.faceMissing,
        AttemptOutcome.notIdentified => LoginFailure.notRecognized,
        AttemptOutcome.sensorError => LoginFailure.sensorError,
        AttemptOutcome.notLive => LoginFailure.notLive,
        AttemptOutcome.keyUnavailable => LoginFailure.keyUnavailable,
        AttemptOutcome.accepted =>
          throw StateError('Удачная попытка не бывает отказом'),
      };

  /// Этап 1: контур лица на кадре тепловизора. Обычная камера в это время
  /// выключена — одновременно с FLIR SDK она не работает. Экраны входа
  /// и опытов держат поток тепловизора заранее, поэтому кадр приходит сразу.
  Future<_LivenessCheck> _checkLiveness() async {
    final sw = Stopwatch()..start();
    startPreview();
    try {
      final capture = await captureAndAnalyze();
      return _LivenessCheck(capture: capture, ms: sw.elapsedMilliseconds);
    } catch (e) {
      lastError = '$e';
      AppLogger.err('AUTH', 'Кадр тепловизора не получен', e);
      return _LivenessCheck(error: '$e', ms: sw.elapsedMilliseconds);
    } finally {
      stopPreview();
    }
  }

  Future<AuthAttempt> _recordAttempt({
    required AttemptMode mode,
    required int experiment,
    required TemplateSource templateSource,
    required int templateCount,
    required DateTime started,
    required AttemptOutcome outcome,
    required int totalMs,
    required String reason,
    FaceProbe? probe,
    IdentityMatch? match,
    _LivenessCheck? liveness,
    required int identityMs,
  }) async {
    final frame = liveness?.capture?.frame;
    final record = AuthAttempt(
      mode: mode,
      experiment: experiment,
      attempt: stats.nextAttemptNo(experiment),
      timestamp: started,
      scenario: settings.experimentScenario,
      outcome: outcome,
      identityThreshold: settings.identityThreshold,
      templateCount: templateCount,
      templateSource: templateSource,
      faceFound: probe?.faceFound ?? false,
      framesSeen: probe?.framesSeen ?? 0,
      framesUsed: probe?.framesUsed ?? 0,
      faceSize: probe?.faceSize ?? 0,
      yaw: probe?.yaw ?? 0,
      pitch: probe?.pitch ?? 0,
      roll: probe?.roll ?? 0,
      identityScore: match?.score,
      identityAccepted: match?.accepted ?? false,
      identityMs: identityMs,
      livenessChecked: liveness?.capture != null,
      thermalSource: frame?.source ?? '',
      thermalFaceFound: liveness?.capture?.features.hasFace ?? false,
      thermalZones: liveness?.zones ?? const [],
      livenessPassed: liveness?.passed ?? false,
      livenessMs: liveness?.ms ?? 0,
      thermalMin: frame?.minTemp,
      thermalMax: frame?.maxTemp,
      thermalAmbient: frame?.medianTemp,
      totalMs: totalMs,
      reason: reason,
    );
    await stats.addAttempt(record);
    return record;
  }

  // --- Первичная регистрация: эталоны лица с обычной камеры ---

  /// Сколько эталонов нужно снять при регистрации.
  static const int requiredSamples = 5;

  /// Создаёт хранилище, чтобы было куда писать эталоны.
  Future<void> beginEnrollment() async {
    if (!vault.exists) {
      await vault.createVault();
      await _loadAll();
      stats.firstSeen = DateTime.now();
    } else if (!vault.isUnlocked) {
      await vault.unlock(bypassPassword: true);
      await _loadAll();
    }
    notifyListeners();
  }

  /// Эталон лица из видеопотока обычной камеры.
  Future<FaceProbe> enrollFace() async {
    final probe = await collectFaceProbe(
      frames: 7,
      timeout: const Duration(seconds: 6),
    );
    if (probe.ok) {
      await bio.enrollFace(probe.descriptor!);
      AppLogger.success('ENROLL', 'Эталон лица добавлен, всего ${bio.faceCount}');
    }
    notifyListeners();
    return probe;
  }

  /// Готовая проба — в профиль (добавление эталона из настроек).
  Future<void> addFaceTemplate(FaceProbe probe) async {
    final descriptor = probe.descriptor;
    if (descriptor == null) return;
    await bio.enrollFace(descriptor);
    notifyListeners();
  }

  Future<void> finishEnrollment() async {
    await vault.setDemoModeHint(settings.demoMode);
    await saveSettings();
    state = AppLockState.unlocked;
    sessionStarted = DateTime.now();
    await stats.addLogin(LoginEvent(
      timestamp: DateTime.now(),
      method: AuthMethod.faceThermal,
      success: true,
      latencyMs: 0,
      reason: 'регистрация профиля лица',
    ));
    notifyListeners();
  }

  /// Отказ на полпути: хранилище без эталонов открыть будет нечем.
  Future<void> cancelEnrollment() async {
    await vault.wipe();
    _closeSession();
    state = AppLockState.needsEnrollment;
    notifyListeners();
  }

  /// Самопроверка идентификации внутри открытой сессии.
  Future<IdentityMatch> verifyFace(FaceProbe probe) async {
    final match = FaceGeometry.match(
      probe.descriptor ?? const [],
      bio.faceTemplates,
      settings.identityThreshold,
    );
    lastMatch = match;
    await _recordRecognition(match, probe, 0);
    notifyListeners();
    return match;
  }

  // --- Опыты ---

  /// История опытов, новые сверху. Номера из попыток, для которых записи
  /// опыта нет (данные прежних версий), тоже попадают в список.
  List<Experiment> get experimentHistory {
    final known = {for (final e in experiments.all) e.number: e};
    for (final number in stats.attemptedExperiments) {
      if (number <= 0 || known.containsKey(number)) continue;
      known[number] =
          Experiment(number: number, createdAt: stats.firstAttemptAt(number)!);
    }
    return known.values.toList()..sort((a, b) => b.number.compareTo(a.number));
  }

  Experiment? experimentByNumber(int number) {
    final known = experiments.byNumber(number);
    if (known != null) return known;
    // Опыт прежних версий: записи нет, есть только попытки.
    final first = number > 0 ? stats.firstAttemptAt(number) : null;
    return first == null ? null : Experiment(number: number, createdAt: first);
  }

  /// Новый опыт: номер — следующий за последним в истории.
  Future<Experiment> createExperiment({String name = ''}) async {
    var last = 0;
    for (final e in experimentHistory) {
      if (e.number > last) last = e.number;
    }
    final experiment = await experiments.create(number: last + 1, name: name.trim());
    AppLogger.success('EXPERIMENT', 'Создан опыт № ${experiment.number}');
    notifyListeners();
    return experiment;
  }

  /// Эталоны опыта. Пусто — его попытки идут по профилю владельца.
  List<BioTemplate> experimentTemplates(int experiment) =>
      bio.experimentTemplates(experiment);

  /// Проба — в эталоны опыта. Профиль владельца и вход в хранилище это
  /// не затрагивает.
  Future<void> addExperimentTemplate(int experiment, FaceProbe probe) async {
    final descriptor = probe.descriptor;
    if (descriptor == null) return;
    await bio.enrollExperiment(experiment, descriptor);
    AppLogger.success(
      'EXPERIMENT',
      'Эталон опыта № $experiment добавлен, в наборе '
      '${bio.experimentTemplates(experiment).length}',
    );
    notifyListeners();
  }

  Future<void> clearExperimentTemplates(int experiment) async {
    await bio.clearExperiment(experiment);
    notifyListeners();
  }

  /// Отчёт по опыту [experiment].
  ExperimentReport buildExperimentReport(int experiment) => ExperimentReport(
        experiment: experiment,
        name: experimentByNumber(experiment)?.name ?? '',
        attempts: stats.attemptsFor(experiment),
        generatedAt: DateTime.now(),
        identityThreshold: settings.identityThreshold,
        templateCount: bio.faceCount,
        experimentTemplateCount: bio.experimentTemplates(experiment).length,
        device: '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
        thermalDevice: settings.demoMode
            ? 'демо-источник кадров'
            : (thermalDeviceName ?? 'FLIR Lepton'),
      );

  /// Выгрузка состоялась — отмечаем в истории. Опыт остаётся открытым:
  /// в него можно добавлять попытки и выгружать снова.
  Future<void> completeExperimentExport(int experiment) async {
    if (experiments.byNumber(experiment) == null) {
      // Опыт из прежних версий без записи — заводим её, чтобы сохранить отметку.
      await experiments.create(
        number: experiment,
        createdAt: experimentByNumber(experiment)?.createdAt,
      );
    }
    await experiments.markExported(experiment);
    await stats.bump((c) => c.exports++);
    notifyListeners();
  }

  Future<void> setExperimentScenario(ExperimentScenario scenario) async {
    settings.experimentScenario = scenario;
    await saveSettings();
  }

  Future<void> _loadAll() async {
    // Тихо загружаем разделы без засорения консоли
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
      experiments.load(),
    ]);
  }

  void _closeSession() {
    vault.lock();
    notes.clearMemory();
    files.clearMemory();
    stats.clearMemory();
    bio.clearMemory();
    experiments.clearMemory();
    lastFrame = null;
    lastFaceFeatures = null;
    lastFaceAnalysis = null;
    lastMatch = null;
    lastExperimentResult = null;
    authStage = AuthStage.idle;
    sessionStarted = null;
    state = AppLockState.locked;
  }

  Future<void> lock({bool auto = false}) async {
    if (isUnlocked && auto) {
      await stats.bump((c) => c.autoLocks++);
    }
    _closeSession();
    notifyListeners();
  }

  Future<void> saveSettings() async {
    await vault.writeJson('settings', settings.toJson());
    await vault.setDemoModeHint(settings.demoMode);
    notifyListeners();
  }

  Future<void> setDemoMode(bool enabled) async {
    if (enabled == demoMode) return;
    settings.demoMode = enabled;
    if (enabled) {
      _closeThermal();
      if (_cameraViewers > 0) await _resumeCamera();
    } else {
      await _releaseCamera();
    }
    await saveSettings();
  }

  // --- Действия с файлами и хранилищем ---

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

  /// Сброс профиля лица: эталоны стираются, файлы и заметки остаются.
  /// Дальше приложение уходит на первичную регистрацию — снять профиль заново.
  Future<void> resetProfile() async {
    AppLogger.warn('BIO', 'Сброс профиля лица');
    if (!vault.exists) {
      state = AppLockState.needsEnrollment;
      notifyListeners();
      return;
    }
    if (!vault.isUnlocked) {
      final unlocked = await vault.unlock(bypassPassword: true);
      if (unlocked != UnlockResult.ok) {
        lastError = 'Не удалось открыть хранилище для сброса профиля';
        notifyListeners();
        return;
      }
      await _loadAll();
    }
    await bio.clearProfile();
    _closeSession();
    state = AppLockState.needsEnrollment;
    notifyListeners();
  }

  Future<void> wipeEverything() async {
    AppLogger.warn('VAULT', 'Полный сброс хранилища');
    await vault.wipe();
    _closeSession();
    settings = AppSettings();
    state = AppLockState.needsEnrollment;
    notifyListeners();
  }

  @override
  void dispose() {
    _previewSub?.cancel();
    _previewSub = null;
    _linkSub?.cancel();
    _linkSub = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    unawaited(camera.stop());
    faceId.dispose();
    _closeSession();
    pictures.dispose();
    observations.dispose();
    super.dispose();
  }
}

/// Сбор пробы лица: копит пригодные кадры, пока не наберётся нужное число.
class _ProbeCollector {
  _ProbeCollector(this.target);

  final int target;
  final Completer<void> done = Completer<void>();
  final List<FaceObservation> _usable = [];
  int _seen = 0;
  bool _faceFound = false;
  String? _lastHint;

  void add(FaceObservation observation) {
    if (done.isCompleted) return;
    _seen++;
    if (observation.faceFound) _faceFound = true;
    if (observation.usable) {
      _usable.add(observation);
      if (_usable.length >= target) done.complete();
    } else {
      _lastHint = observation.hint;
    }
  }

  FaceProbe build(int latencyMs) {
    double mean(double Function(FaceObservation o) f) => _usable.isEmpty
        ? 0
        : _usable.map(f).reduce((a, b) => a + b) / _usable.length;
    // Меньше трёх кадров — медиана не гасит дрожание контура.
    final enough = _usable.length >= min(3, target);
    return FaceProbe(
      descriptor: enough
          ? FaceGeometry.median([for (final o in _usable) o.descriptor!])
          : null,
      framesUsed: _usable.length,
      framesSeen: _seen,
      faceFound: _faceFound,
      latencyMs: latencyMs,
      faceSize: mean((o) => o.faceSize),
      yaw: mean((o) => o.yaw),
      pitch: mean((o) => o.pitch),
      roll: mean((o) => o.roll),
      failureReason:
          enough ? null : (_lastHint ?? 'Лицо не найдено в видеопотоке'),
    );
  }
}

/// Итог второго этапа — проверки живости по термограмме.
class _LivenessCheck {
  const _LivenessCheck({this.capture, this.error, required this.ms});

  final ThermalCapture? capture;
  final String? error;
  final int ms;

  /// Живым признаётся кадр, где найден контур головы и все шесть зон.
  bool get passed => capture?.features.isValid ?? false;

  List<String> get zones {
    final f = capture?.features;
    if (f == null || !f.hasFace) return const [];
    return [
      if (f.hasLeftEye) 'eyeL',
      if (f.hasRightEye) 'eyeR',
      if (f.hasNose) 'nose',
      if (f.hasLeftCheek) 'cheekL',
      if (f.hasRightCheek) 'cheekR',
      if (f.hasMouth) 'mouth',
    ];
  }

  String get reason =>
      error ??
      capture?.features.failureReason ??
      (passed ? 'контур лица подтверждён' : 'контур лица неполный');
}

/// Итог одной попытки двухэтапной проверки.
class AttemptResult {
  const AttemptResult({required this.record, this.match, this.descriptor});

  /// Запись, ушедшая в статистику эксперимента.
  final AuthAttempt record;
  final IdentityMatch? match;

  /// Проба лица — для пополнения профиля после удачного входа.
  final List<double>? descriptor;

  AttemptOutcome get outcome => record.outcome;
  bool get success => record.success;
  String get message => record.reason;
  int get totalMs => record.totalMs;
}
