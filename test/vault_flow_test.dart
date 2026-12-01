import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:thermal_app/data/models/stats.dart';
import 'package:thermal_app/data/repositories/bio_repository.dart';
import 'package:thermal_app/data/repositories/experiment_repository.dart';
import 'package:thermal_app/data/repositories/files_repository.dart';
import 'package:thermal_app/data/repositories/notes_repository.dart';
import 'package:thermal_app/data/repositories/stats_repository.dart';
import 'package:thermal_app/data/vault_service.dart';
import 'package:thermal_app/platform/device_key_service.dart';
import 'package:thermal_app/app/vault_controller.dart';
import 'package:thermal_app/vision/face_identity_service.dart';
import 'package:thermal_app/thermal/recognition_service.dart';
import 'package:thermal_app/thermal/thermal_service.dart';

class _TestFaceService extends FaceIdentityService {
  int frames = 0;

  @override
  Future<FaceObservation?> processVisualJpeg(Uint8List jpeg) async {
    frames++;
    return FaceObservation(faceFound: true, timestamp: DateTime.now(),
        faceSize: 0.5, descriptor: const [1, 2]);
  }
}

class _TestThermalService extends ThermalService {
  @override
  bool get isSupported => true;
  final frames = StreamController<ThermalPicture>.broadcast(sync: true);
  int starts = 0;
  int stops = 0;
  @override
  Stream<ThermalPicture> get preview => frames.stream;
  @override
  Stream<ThermalLinkStatus> get link => const Stream.empty();
  @override
  Future<bool> startStream() async {
    starts++;
    return true;
  }
  @override
  Future<void> stopStream() async { stops++; }
}

class _SessionController extends VaultController {
  @override
  final _TestThermalService thermal = _TestThermalService();
  @override
  final _TestFaceService faceId = _TestFaceService();
}

class _DualController extends VaultController {
  @override
  final _TestFaceService faceId = _TestFaceService();
  final pendingCapture = Completer<ThermalCapture>();
  final captureStarted = Completer<void>();

  @override
  void startPreview() {}
  @override
  void stopPreview() {}
  @override
  Future<ThermalCapture> captureAndAnalyze({bool stranger = false}) {
    captureStarted.complete();
    return pendingCapture.future;
  }
}

class _TempPathProvider extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _TempPathProvider(this.dir);
  final String dir;

  @override
  Future<String?> getApplicationDocumentsPath() async => dir;
}

/// Подмена аппаратного KeyStore: заворачивает ключ примитивным XOR,
/// чтобы проверить именно логику хранилища, а не платформенный канал.
class _FakeDeviceKey extends DeviceKeyService {
  _FakeDeviceKey({this.available = true});
  final bool available;
  static const int _mask = 0x5A;

  @override
  Future<KeyProtection> probe() async =>
      available ? KeyProtection.hardware : KeyProtection.file;

  @override
  KeyProtection get protection =>
      available ? KeyProtection.hardware : KeyProtection.file;

  @override
  Future<Uint8List?> wrap(Uint8List data) async => available
      ? Uint8List.fromList(data.map((b) => b ^ _mask).toList())
      : null;

  @override
  Future<Uint8List?> unwrap(Uint8List blob) async => available
      ? Uint8List.fromList(blob.map((b) => b ^ _mask).toList())
      : null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('thermal_vault_test');
    PathProviderPlatform.instance = _TempPathProvider(temp.path);
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  Future<VaultService> openVault({bool keystore = true}) async {
    final vault = VaultService(deviceKey: _FakeDeviceKey(available: keystore));
    await vault.init();
    return vault;
  }

  test('экраны и повторные пробы используют одну сессию FLIR', () async {
    final c = _SessionController()..startPreview();
    for (var attempt = 0; attempt < 2; attempt++) {
      await c.startCamera();
      final result = c.collectFaceProbe(frames: 3);
      for (var i = 0; i < 3; i++) {
        c.thermal.frames.add(ThermalPicture(bytes: Uint8List(1), visualBytes: Uint8List(1),
            width: 160, height: 120, hasTemperatures: true));
        await Future<void>.delayed(Duration.zero);
      }
      expect((await result).ok, isTrue);
      await c.stopCamera();
      expect(c.thermal.stops, 0);
      expect(c.camera.isActive, isFalse);
    }
    expect(c.thermal.starts, 1);
    c.stopPreview();
    expect(c.thermal.stops, 1);
    c.dispose();
    await c.thermal.frames.close();
  });

  test('оптическая проба собирается, пока идёт тепловая проверка', () async {
    final controller = _DualController();
    await controller.init();
    await controller.vault.createVault();
    await controller.bio.enrollFace([1, 2]);
    final result = controller.experimentAttempt(1);
    await controller.captureStarted.future.timeout(const Duration(seconds: 2));
    for (var i = 0; i < 5; i++) {
      controller.pictures.value = ThermalPicture(bytes: Uint8List(1),
          visualBytes: Uint8List(1), width: 160, height: 120, hasTemperatures: true);
      await Future<void>.delayed(Duration.zero);
    }
    expect(controller.faceId.frames, 5);
    expect(controller.lastExperimentResult, isNull);
    final frame = controller.thermal.demoFrame(jitter: 0);
    controller.pendingCapture.complete(
        ThermalCapture(frame, controller.faceDetector.detect(frame), null));
    expect((await result).success, isTrue);
    controller.dispose();
  });

  test('полный цикл: создание, запись, блокировка, вход', () async {
    final vault = await openVault();
    expect(vault.exists, isFalse);

    await vault.createVault();
    expect(vault.isUnlocked, isTrue);
    expect(vault.protection, KeyProtection.file);

    final notes = NotesRepository(vault);
    final files = FilesRepository(vault);
    final stats = StatsRepository(vault);

    await notes.load();
    final note = await notes.create(title: 'Секрет', body: 'текст заметки');
    await files.add(
      name: 'doc.txt',
      bytes: Uint8List.fromList(utf8.encode('содержимое файла')),
    );
    await stats.load();
    await stats.addLogin(LoginEvent(
      timestamp: DateTime.now(),
      method: AuthMethod.thermal,
      success: true,
      latencyMs: 120,
    ));

    // На диске данные сохранены в открытом JSON формате
    final notesFile = File('${vault.root.path}/notes.json');
    expect(notesFile.existsSync(), isTrue);
    final notesContent = notesFile.readAsStringSync();
    expect(notesContent.contains('Секрет'), isTrue);

    vault.lock();
    expect(vault.isUnlocked, isFalse);
    expect(() => notes.load(), throwsA(isA<StateError>()));

    expect(await vault.unlock(), UnlockResult.ok);
    await notes.load();
    await files.load();
    await stats.load();

    expect(notes.notes.length, 1);
    expect(notes.notes.first.id, note.id);
    expect(notes.notes.first.body, 'текст заметки');
    expect(files.count, 1);
    expect(stats.successfulLogins, 1);

    final restored = await files.read(files.files.first.id);
    expect(utf8.decode(restored!), 'содержимое файла');
    expect(await files.verify(files.files.first), isTrue);
  });

  test('без KeyStore хранилище честно помечает файловую защиту', () async {
    final vault = await openVault(keystore: false);
    await vault.createVault();
    expect(vault.protection, KeyProtection.file);

    vault.lock();
    expect(await vault.unlock(), UnlockResult.ok);
    expect(vault.isUnlocked, isTrue);
  });

  test('неверный пароль — хранилище не открывается', () async {
    final vault = await openVault();
    await vault.createVault(password: 'mySecretPass');
    vault.lock();

    expect(await vault.unlock(password: 'wrongPass'), UnlockResult.locked);
    expect(vault.isUnlocked, isFalse);

    expect(await vault.unlock(password: 'mySecretPass'), UnlockResult.ok);
    expect(vault.isUnlocked, isTrue);
  });

  test('тепловой профиль переживает блокировку и открывает вход', () async {
    final vault = await openVault();
    await vault.createVault();

    final bio = BioRepository(vault);
    final recognizer = RecognitionService();
    final thermal = ThermalService();
    await bio.load();

    for (var i = 0; i < 5; i++) {
      await bio.enroll(recognizer.extract(thermal.demoFrame(identitySeed: 7)));
    }
    expect(bio.count, 5);

    vault.lock();
    expect(await vault.unlock(), UnlockResult.ok);
    await bio.load();
    expect(bio.count, 5);

    // Ни FAR, ни FRR не равны нулю: свои иногда получают отказ (и переснимают
    // кадр), чужие иногда проходят. Поэтому проверяются доли, а не отдельные
    // снимки. На пяти эталонах и пороге 0.96 измерено ~86% принятия своих и
    // ~87% отказов чужим; границы взяты с запасом.
    var accepted = 0;
    for (var i = 0; i < 10; i++) {
      final owner =
          recognizer.match(thermal.demoFrame(identitySeed: 7), bio.templates, 0.96);
      if (owner.accepted) accepted++;
    }
    expect(accepted, greaterThanOrEqualTo(6),
        reason: 'из 10 своих принято $accepted');

    var rejected = 0;
    for (var seed = 4200; seed < 4210; seed++) {
      final stranger =
          recognizer.match(thermal.demoFrame(identitySeed: seed), bio.templates, 0.96);
      if (!stranger.accepted) rejected++;
    }
    expect(rejected, greaterThanOrEqualTo(6),
        reason: 'из 10 чужих отклонено $rejected');
  });

  test('удаление файла стирает зашифрованный блоб', () async {
    final vault = await openVault();
    await vault.createVault();

    final files = FilesRepository(vault);
    await files.load();
    final file = await files.add(
      name: 'secret.bin',
      bytes: Uint8List.fromList(List.filled(1024, 7)),
    );
    expect(File(vault.blobPath(file.id)).existsSync(), isTrue);

    await files.delete(file.id);
    expect(File(vault.blobPath(file.id)).existsSync(), isFalse);
    expect(files.count, 0);
  });

  test('полное стирание удаляет заголовок и данные', () async {
    final vault = await openVault();
    await vault.createVault();

    final notes = NotesRepository(vault);
    await notes.load();
    await notes.create(title: 'Что-то', body: 'важное');

    await vault.wipe();
    expect(vault.exists, isFalse);
    expect(vault.isUnlocked, isFalse);
    expect(await vault.unlock(), UnlockResult.noVault);
  });

  test('метрики модели считаются по размеченным попыткам', () async {
    final vault = await openVault();
    await vault.createVault();

    final stats = StatsRepository(vault);
    await stats.load();

    final old = DateTime.now().subtract(const Duration(hours: 1));
    // Принято моделью — считается своим.
    await stats.addRecognition(RecognitionEvent(
      timestamp: old,
      score: 0.97,
      threshold: 0.95,
      accepted: true,
      latencyMs: 3,
      ambient: 22,
      quality: 0.8,
    ));
    // Отклонено и не подтверждено удачным входом — считается чужим.
    await stats.addRecognition(RecognitionEvent(
      timestamp: old,
      score: 0.70,
      threshold: 0.95,
      accepted: false,
      latencyMs: 4,
      ambient: 22,
      quality: 0.8,
    ));

    final metrics = stats.metrics(threshold: 0.95, templateCount: 3);
    expect(metrics.truePositive, 1);
    expect(metrics.trueNegative, 1);
    expect(metrics.falsePositive, 0);
    expect(metrics.falseNegative, 0);
    expect(metrics.accuracy, 1.0);
    expect(metrics.far, 0.0);
    expect(metrics.frr, 0.0);
    expect(metrics.roc, isNotEmpty);
    expect(stats.avgAcceptedScore, closeTo(0.97, 1e-9));

    // Владелец пометил принятую попытку как чужую — появляется ложное принятие.
    await stats.markAsImpostor(0);
    final after = stats.metrics(threshold: 0.95, templateCount: 3);
    expect(after.falsePositive, 1);
    expect(after.far, 0.5);
  });

  test('эталоны опыта хранятся отдельно от профиля владельца', () async {
    final vault = await openVault();
    await vault.createVault();
    final bio = BioRepository(vault);
    await bio.load();

    await bio.enrollFace([1, 2, 3]);
    await bio.enrollExperiment(7, [4, 5, 6]);
    await bio.enrollExperiment(7, [7, 8, 9]);
    await bio.enrollExperiment(8, [1, 1, 1]);

    expect(bio.faceCount, 1);
    expect(bio.experimentTemplates(7), hasLength(2));
    expect(bio.experimentTemplates(8), hasLength(1));

    vault.lock();
    expect(await vault.unlock(), UnlockResult.ok);
    await bio.load();
    expect(bio.experimentTemplates(7), hasLength(2));

    await bio.clearExperiment(7);
    expect(bio.experimentTemplates(7), isEmpty);
    expect(bio.experimentTemplates(8), hasLength(1));
    expect(bio.faceCount, 1);

    // Сброс профиля владельца эталоны опытов не трогает.
    await bio.clearProfile();
    expect(bio.faceCount, 0);
    expect(bio.experimentTemplates(8), hasLength(1));
  });

  test('история опытов переживает блокировку и помнит выгрузку', () async {
    final vault = await openVault();
    await vault.createVault();
    final experiments = ExperimentRepository(vault);
    await experiments.load();
    expect(experiments.all, isEmpty);

    await experiments.create(number: 1, name: 'участник 1');
    await experiments.create(number: 2);
    await experiments.markExported(1);

    vault.lock();
    expect(await vault.unlock(), UnlockResult.ok);
    await experiments.load();
    expect(experiments.all.map((e) => e.number), [1, 2]);
    expect(experiments.byNumber(1)!.name, 'участник 1');
    expect(experiments.byNumber(1)!.exportedAt, isNotNull);
    expect(experiments.byNumber(2)!.exportedAt, isNull);
  });
}
