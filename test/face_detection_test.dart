import 'dart:io';
import 'dart:math';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:thermal_app/app/vault_controller.dart';
import 'package:thermal_app/thermal/face_detector_service.dart';

class _TempPathProvider extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _TempPathProvider(this.dir);
  final String dir;

  @override
  Future<String?> getApplicationDocumentsPath() async => dir;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('thermal_face_test');
    PathProviderPlatform.instance = _TempPathProvider(temp.path);
  });

  tearDown(() {
    try {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('FaceDetectorService & Features Validation', () {
    test('валидация успешна при наличии всех ключевых анатомических зон', () {
      final features = DetectedFaceFeatures(
        hasFace: true,
        hasLeftEye: true,
        hasRightEye: true,
        hasNose: true,
        hasLeftCheek: true,
        hasRightCheek: true,
        hasMouth: true,
        boundingBox: const Rect.fromLTWH(50, 50, 200, 250),
        leftEyePos: const Point(90, 100),
        rightEyePos: const Point(160, 100),
        nosePos: const Point(125, 140),
        leftCheekPos: const Point(80, 170),
        rightCheekPos: const Point(170, 170),
        mouthPos: const Point(125, 200),
      );

      expect(features.isValid, isTrue);
      expect(features.missingParts, isEmpty);
    });

    test('валидация отклоняется, если отсутствует любая из зон (глаза, нос, щеки, рот)', () {
      const missingNose = DetectedFaceFeatures(
        hasFace: true,
        hasLeftEye: true,
        hasRightEye: true,
        hasNose: false,
        hasLeftCheek: true,
        hasRightCheek: true,
        hasMouth: true,
      );
      expect(missingNose.isValid, isFalse);
      expect(missingNose.missingParts, contains('нос'));

      const missingEyes = DetectedFaceFeatures(
        hasFace: true,
        hasLeftEye: false,
        hasRightEye: true,
        hasNose: true,
        hasLeftCheek: true,
        hasRightCheek: true,
        hasMouth: true,
      );
      expect(missingEyes.isValid, isFalse);
      expect(missingEyes.missingParts, contains('глаза'));

      const missingCheeks = DetectedFaceFeatures(
        hasFace: true,
        hasLeftEye: true,
        hasRightEye: true,
        hasNose: true,
        hasLeftCheek: false,
        hasRightCheek: true,
        hasMouth: true,
      );
      expect(missingCheeks.isValid, isFalse);
      expect(missingCheeks.missingParts, contains('щёки'));

      const missingMouth = DetectedFaceFeatures(
        hasFace: true,
        hasLeftEye: true,
        hasRightEye: true,
        hasNose: true,
        hasLeftCheek: true,
        hasRightCheek: true,
        hasMouth: false,
      );
      expect(missingMouth.isValid, isFalse);
      expect(missingMouth.missingParts, contains('рот'));
    });

    test('демо-лицо содержит все требуемые координаты', () {
      final service = FaceDetectorService();
      final demo = service.generateDemoFace();

      expect(demo.isValid, isTrue);
      expect(demo.leftEyePos, isNotNull);
      expect(demo.rightEyePos, isNotNull);
      expect(demo.nosePos, isNotNull);
      expect(demo.leftCheekPos, isNotNull);
      expect(demo.rightCheekPos, isNotNull);
      expect(demo.mouthPos, isNotNull);
    });

    test('VaultController.unlockWithFace разблокирует хранилище при валидном лице', () async {
      final controller = VaultController();
      await controller.init();

      expect(controller.isUnlocked, isFalse);

      final service = FaceDetectorService();
      final validFace = service.generateDemoFace();

      final success = await controller.unlockWithFace(validFace);
      expect(success, isTrue);
      expect(controller.isUnlocked, isTrue);
      expect(controller.state, AppLockState.unlocked);
    });

    test('VaultController.unlockWithFace отклоняет неполные лица', () async {
      final controller = VaultController();
      await controller.init();

      const invalidFace = DetectedFaceFeatures(
        hasFace: true,
        hasLeftEye: true,
        hasRightEye: false,
        hasNose: true,
        hasLeftCheek: true,
        hasRightCheek: true,
        hasMouth: true,
      );

      final success = await controller.unlockWithFace(invalidFace);
      expect(success, isFalse);
      expect(controller.isUnlocked, isFalse);
    });
  });
}
