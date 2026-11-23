import 'dart:io' show Platform;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';

import '../core/app_logger.dart';

/// Обычная (видимого диапазона) камера — источник видеопотока для
/// идентификации владельца.
///
/// Берётся тыловая камера: тепловизор стоит на задней панели, и для
/// проверки живости лицо должно оказаться перед обоими объективами.
/// С FLIR SDK камера одновременно не работает: контроллер входа
/// освобождает её перед тем, как обратиться к тепловизору.
class CameraService {
  CameraController? _controller;
  CameraDescription? _description;
  Future<bool>? _starting;
  Future<void>? _stopping;
  String? lastError;

  CameraController? get controller => _controller;
  CameraDescription? get description => _description;
  bool get isReady => _controller?.value.isInitialized ?? false;

  /// Камера держит сенсор: уже работает или запускается.
  bool get isActive => isReady || _starting != null || _stopping != null;

  /// Запуск тыловой камеры. Идемпотентен и безопасен при параллельных вызовах.
  Future<bool> start() {
    if (isReady) return Future.value(true);
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  Future<bool> _start() async {
    // Предыдущий контроллер может ещё освобождать камеру (переход с экрана
    // входа на опыты) — ждём, иначе две сессии столкнутся на сенсоре.
    final stopping = _stopping;
    if (stopping != null) await stopping;
    final List<CameraDescription> cameras;
    try {
      cameras = await availableCameras();
    } on CameraException catch (e) {
      return _fail(e.description ?? e.code);
    } on MissingPluginException {
      return _fail('Камера недоступна на этой платформе');
    } catch (e) {
      return _fail('$e');
    }
    if (cameras.isEmpty) return _fail('Камера на устройстве не найдена');

    final description = cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );
    final controller = CameraController(
      description,
      ResolutionPreset.medium,
      enableAudio: false,
      // ML Kit на Android принимает кадр одной плоскостью NV21.
      imageFormatGroup:
          Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );
    try {
      await controller.initialize();
    } on CameraException catch (e) {
      await controller.dispose();
      return _fail(e.description ?? e.code);
    } catch (e) {
      await controller.dispose();
      return _fail('$e');
    }

    _controller = controller;
    _description = description;
    lastError = null;
    AppLogger.success(
      'CAMERA',
      'Камера запущена: ${description.name}, '
      'ориентация сенсора ${description.sensorOrientation}°',
    );
    return true;
  }

  /// Подписка на поток кадров для анализа лица.
  Future<void> startStream(void Function(CameraImage image) onFrame) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized || c.value.isStreamingImages) return;
    try {
      await c.startImageStream(onFrame);
    } on CameraException catch (e) {
      lastError = e.description ?? e.code;
      AppLogger.err('CAMERA', 'Поток кадров не запустился', e.description);
    }
  }

  /// Полная остановка: камера освобождается для других потребителей.
  Future<void> stop() async {
    final c = _controller;
    _controller = null;
    _description = null;
    if (c == null) return _stopping ?? Future.value();
    final stopping = _dispose(c);
    _stopping = stopping;
    await stopping;
    if (identical(_stopping, stopping)) _stopping = null;
  }

  Future<void> _dispose(CameraController c) async {
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    try {
      await c.dispose();
    } catch (_) {}
  }

  bool _fail(String message) {
    lastError = message;
    AppLogger.warn('CAMERA', message);
    return false;
  }
}
