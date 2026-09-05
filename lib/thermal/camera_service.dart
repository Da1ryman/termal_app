import 'dart:typed_data';
import 'package:camera/camera.dart';
import '../core/app_logger.dart';

/// Камера видимого диапазона: видоискатель и снимок.
/// ВРЕМЕННО ЗАКОММЕНТИРОВАН доступ к физическому оборудованию по запросу пользователя,
/// чтобы протестировать основной функционал без зависаний на разрешениях и сенсорах.
class CameraService {
  // CameraController? _controller;
  // List<CameraDescription> _cameras = const [];
  // bool _probed = false;
  String? lastError;

  CameraController? get controller => null;

  bool get isReady => false;

  bool get hasCameras => false;

  /// Проверка доступности камеры (временно возвращает false)
  Future<bool> probe() async {
    // ВРЕМЕННО ЗАКОММЕНТИРОВАНО:
    // try {
    //   _cameras = await availableCameras();
    // } catch (e) {
    //   lastError = '$e';
    // }
    AppLogger.step('CAMERA', 'Проверка наличия камеры (отключена в режиме проверки)');
    return false;
  }

  /// Запуск видоискателя (временно отключен)
  Future<bool> start({bool front = false}) async {
    // ВРЕМЕННО ЗАКОММЕНТИРОВАНО:
    // final controller = CameraController(...);
    // await controller.initialize();
    AppLogger.step('CAMERA', 'Запуск видоискателя пропущен (камера отключена)');
    return false;
  }

  /// Снимок видимого диапазона (временно возвращает null)
  Future<Uint8List?> capturePhoto() async {
    // ВРЕМЕННО ЗАКОММЕНТИРОВАНО:
    // final shot = await controller.takePicture();
    // return await shot.readAsBytes();
    AppLogger.step('CAMERA', 'Снимок камеры пропущен');
    return null;
  }

  Future<void> stop() async {
    // no-op
  }
}
