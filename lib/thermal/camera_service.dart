import 'package:camera/camera.dart';
import 'package:flutter/services.dart';

import '../core/app_logger.dart';

/// Сервис управления камерой видимого диапазона (видоискатель и снимки для детекции лица).
class CameraService {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  bool _probed = false;
  String? lastError;
  CameraLensDirection _currentDirection = CameraLensDirection.front;

  CameraController? get controller => _controller;

  bool get isReady => _controller?.value.isInitialized ?? false;

  bool get hasCameras => _cameras.isNotEmpty;

  CameraLensDirection get currentDirection => _currentDirection;

  /// Проверка доступности камер на устройстве.
  Future<bool> probe() async {
    if (_probed) return _cameras.isNotEmpty;
    _probed = true;
    try {
      _cameras = await availableCameras();
    } on CameraException catch (e) {
      lastError = e.description;
      _cameras = const [];
      AppLogger.warn('CAMERA', 'CameraException при сканировании камер', e.description);
    } on MissingPluginException {
      lastError = 'Камера недоступна на этой платформе';
      _cameras = const [];
      AppLogger.warn('CAMERA', 'Камера недоступна на текущей платформе (MissingPluginException)');
    } catch (e) {
      lastError = '$e';
      _cameras = const [];
      AppLogger.err('CAMERA', 'Неожиданная ошибка при опросе камер', e);
    }
    return _cameras.isNotEmpty;
  }

  /// Запуск видоискателя камеры (по умолчанию фронтальная для распознавания лица).
  Future<bool> start({bool front = true}) async {
    if (!await probe()) {
      AppLogger.warn('CAMERA', 'Камеры недоступны, запуск отменен');
      return false;
    }

    _currentDirection = front ? CameraLensDirection.front : CameraLensDirection.back;

    final description = _cameras.firstWhere(
      (c) => c.lensDirection == _currentDirection,
      orElse: () => _cameras.first,
    );

    final current = _controller;
    if (current != null &&
        current.value.isInitialized &&
        current.description == description) {
      return true;
    }

    await stop();

    final newController = CameraController(
      description,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );

    try {
      await newController.initialize();
      _controller = newController;
      return true;
    } on CameraException catch (e) {
      lastError = e.description ?? e.code;
      await newController.dispose();
      _controller = null;
      AppLogger.err('CAMERA', 'Ошибка инициализации камеры', e.description);
      return false;
    } catch (e) {
      lastError = '$e';
      await newController.dispose();
      _controller = null;
      AppLogger.err('CAMERA', 'Исключение при запуске камеры', e);
      return false;
    }
  }

  /// Переключение между фронтальной и тыловой камерой
  Future<bool> switchCamera() async {
    final nextFront = _currentDirection != CameraLensDirection.front;
    return start(front: nextFront);
  }

  /// Захват снимка с камеры для анализа лица
  Future<XFile?> capturePicture() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      AppLogger.warn('CAMERA', 'Снимок невозможен: контроллер не инициализирован');
      return null;
    }
    if (c.value.isTakingPicture) {
      AppLogger.warn('CAMERA', 'Снимок уже выполняется...');
      return null;
    }

    try {
      final shot = await c.takePicture();
      return shot;
    } on CameraException catch (e) {
      lastError = e.description ?? e.code;
      AppLogger.err('CAMERA', 'Ошибка создания снимка', e.description);
      return null;
    } catch (e) {
      lastError = '$e';
      AppLogger.err('CAMERA', 'Исключение при захвате снимка', e);
      return null;
    }
  }

  /// Получение байтов снимка (для совместимости)
  Future<Uint8List?> capturePhoto() async {
    final shot = await capturePicture();
    if (shot == null) return null;
    return await shot.readAsBytes();
  }

  /// Приостановка превью камеры для блокировки выделения новых буферов
  Future<void> pause() async {
    final c = _controller;
    if (c != null && c.value.isInitialized && !c.value.isPreviewPaused) {
      try {
        await c.pausePreview();
      } catch (_) {}
    }
  }

  /// Возобновление превью камеры
  Future<void> resume() async {
    final c = _controller;
    if (c != null && c.value.isInitialized && c.value.isPreviewPaused) {
      try {
        await c.resumePreview();
      } catch (_) {}
    }
  }

  /// Остановка видоискателя и освобождение ресурсов камеры
  Future<void> stop() async {
    final c = _controller;
    _controller = null;
    if (c != null) {
      try {
        await c.dispose();
      } catch (_) {}
    }
  }
}
