import 'package:camera/camera.dart';
import 'package:flutter/services.dart';

/// Камера видимого диапазона: видоискатель для наведения на объект и
/// снимок, который совмещается с термограммой.
///
/// Тепловой модуль Lepton стоит рядом с основной камерой, поэтому по
/// умолчанию берётся именно тыловая: её кадр совпадает с тепловым по сцене.
class CameraService {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  bool _probed = false;
  String? lastError;

  CameraController? get controller => _controller;

  bool get isReady => _controller?.value.isInitialized ?? false;

  bool get hasCameras => _cameras.isNotEmpty;

  /// Доступна ли камера на этой платформе (на десктопе и в тестах — нет).
  Future<bool> probe() async {
    if (_probed) return _cameras.isNotEmpty;
    _probed = true;
    try {
      _cameras = await availableCameras();
    } on CameraException catch (e) {
      lastError = e.description;
      _cameras = const [];
    } on MissingPluginException {
      lastError = 'Камера недоступна на этой платформе';
      _cameras = const [];
    } catch (e) {
      lastError = '$e';
      _cameras = const [];
    }
    return _cameras.isNotEmpty;
  }

  /// Запускает видоискатель. Возвращает false, если камеры нет или
  /// пользователь не дал разрешение — интерфейс в этом случае просто
  /// работает без совмещения.
  Future<bool> start({bool front = false}) async {
    if (!await probe()) return false;
    final wanted = front ? CameraLensDirection.front : CameraLensDirection.back;

    final description = _cameras.firstWhere(
      (c) => c.lensDirection == wanted,
      orElse: () => _cameras.first,
    );

    final current = _controller;
    if (current != null &&
        current.value.isInitialized &&
        current.description == description) {
      return true;
    }
    await stop();

    final controller = CameraController(
      description,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );
    try {
      await controller.initialize();
      _controller = controller;
      return true;
    } on CameraException catch (e) {
      lastError = e.description ?? e.code;
      await controller.dispose();
      _controller = null;
      return false;
    }
  }

  /// Снимок видимого диапазона в момент теплового кадра.
  Future<Uint8List?> capturePhoto() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return null;
    if (controller.value.isTakingPicture) return null;
    try {
      final shot = await controller.takePicture();
      return await shot.readAsBytes();
    } on CameraException catch (e) {
      lastError = e.description ?? e.code;
      return null;
    }
  }

  Future<void> stop() async {
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      await controller.dispose();
    }
  }
}
