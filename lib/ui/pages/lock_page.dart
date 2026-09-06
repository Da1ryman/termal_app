import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/app_logger.dart';
import '../../core/theme.dart';
import '../../thermal/face_detector_service.dart';
import '../widgets/aurora_background.dart';
import '../widgets/face_landmarks_painter.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';

/// Экран биометрического входа по лицу (вместо пароля).
/// Отображает видеопоток с камеры, позволяет сделать снимок
/// и проверяет наличие ключевых анатомических областей (глаза, нос, щеки, рот).
class LockPage extends StatefulWidget {
  const LockPage({super.key});

  @override
  State<LockPage> createState() => _LockPageState();
}

class _LockPageState extends State<LockPage> with SingleTickerProviderStateMixin {
  bool _busy = false;
  bool _cameraStarting = true;
  String? _error;
  Uint8List? _lastCapturedBytes;
  DetectedFaceFeatures? _faceFeatures;
  VaultController? _vaultController;

  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initCamera());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vaultController = context.read<VaultController>();
  }

  @override
  void dispose() {
    _shake.dispose();
    _vaultController?.camera.stop();
    super.dispose();
  }

  Future<void> _initCamera() async {
    if (!mounted) return;
    setState(() => _cameraStarting = true);
    final controller = context.read<VaultController>();
    await controller.startCamera(front: true);
    if (mounted) {
      setState(() => _cameraStarting = false);
    }
  }

  Future<void> _switchCamera() async {
    final controller = context.read<VaultController>();
    setState(() => _cameraStarting = true);
    await controller.camera.switchCamera();
    if (mounted) {
      setState(() => _cameraStarting = false);
    }
  }

  /// Захват снимка с камеры и валидация анатомических зон лица
  Future<void> _captureAndScanFace() async {
    final controller = context.read<VaultController>();
    setState(() {
      _busy = true;
      _error = null;
      _faceFeatures = null;
      _lastCapturedBytes = null;
    });

    try {
      final shot = await controller.camera.capturePicture();
      await controller.camera.pause();
      if (shot == null) {
        // Если камера недоступна на устройстве/эмуляторе, используем тестовую валидацию
        AppLogger.warn('CAMERA', 'Не удалось получить снимок с камеры (используется демо-скан)');
        final demoFeatures = controller.faceDetector.generateDemoFace();
        _handleScanResult(demoFeatures, null);
        return;
      }

      final bytes = await shot.readAsBytes();
      _lastCapturedBytes = bytes;

      final features = await controller.faceDetector.analyzeImageFile(shot.path);
      _handleScanResult(features, bytes);
    } catch (e) {
      AppLogger.err('FACE_AUTH', 'Ошибка процесса сканирования лица', e);
      await controller.camera.resume();
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Ошибка при анализе: $e';
        });
        _shake.forward(from: 0);
      }
    }
  }

  /// Обработка результата детекции
  Future<void> _handleScanResult(DetectedFaceFeatures features, Uint8List? bytes) async {
    if (!mounted) return;
    final controller = context.read<VaultController>();
    setState(() {
      _faceFeatures = features;
    });

    if (features.isValid) {
      await controller.camera.stop();
      final ok = await controller.unlockWithFace(features, photoBytes: bytes);
      if (!ok && mounted) {
        await controller.camera.resume();
        setState(() {
          _busy = false;
          _error = 'Ошибка при открытии хранилища';
        });
        _shake.forward(from: 0);
      }
    } else {
      await controller.camera.resume();
      setState(() {
        _busy = false;
        final missing = features.missingParts.join(', ');
        _error = features.failureReason ??
            'Лицо не верифицировано: не найдены зоны ($missing). Пожалуйста, посмотрите прямо в камеру.';
      });
      _shake.forward(from: 0);
    }
  }

  /// Резервный демо-вход (для работы без камеры на эмуляторе/тестах)
  void _triggerDemoUnlock() {
    final controller = context.read<VaultController>();
    final demoFace = controller.faceDetector.generateDemoFace();
    _handleScanResult(demoFace, null);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final cameraReady = controller.camera.isReady;
    final cameraController = controller.camera.controller;

    return Scaffold(
      body: AuroraBackground(
        intensity: 0.8,
        animated: false,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: AnimatedBuilder(
                  animation: _shake,
                  builder: (context, child) {
                    final dx = _shake.isAnimating
                        ? 10 *
                            (1 - _shake.value) *
                            ((_shake.value * 24).floor().isEven ? 1 : -1)
                        : 0.0;
                    return Transform.translate(offset: Offset(dx, 0), child: child);
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.face_retouching_natural,
                              size: 26, color: AppColors.mint),
                          const SizedBox(width: 10),
                          const Text(
                            'Thermal Vault',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                              color: AppColors.text,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Вход по распознаванию лица\n(проверка областей глаз, носа, щёк и рта)',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textDim,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 18),
                      GlassCard(
                        padding: const EdgeInsets.all(16),
                        accent: AppColors.mint,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Видоискатель камеры с рамкой лица
                            ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: Container(
                                height: 320,
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceHi.withValues(alpha: 0.3),
                                  border: Border.all(color: AppColors.stroke),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (_lastCapturedBytes != null)
                                      Image.memory(_lastCapturedBytes!, fit: BoxFit.cover)
                                    else if (cameraReady && cameraController != null)
                                      FittedBox(
                                        fit: BoxFit.cover,
                                        child: SizedBox(
                                          width: cameraController.value.previewSize?.height ?? 300,
                                          height: cameraController.value.previewSize?.width ?? 400,
                                          child: CameraPreview(cameraController),
                                        ),
                                      )
                                    else
                                      Center(
                                        child: _cameraStarting
                                            ? const CircularProgressIndicator(color: AppColors.mint)
                                            : Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(Icons.videocam_off_outlined,
                                                      size: 48, color: AppColors.textFaint),
                                                  const SizedBox(height: 10),
                                                  const Text(
                                                    'Камера недоступна\nили ожидается разрешение',
                                                    textAlign: TextAlign.center,
                                                    style: TextStyle(fontSize: 12, color: AppColors.textDim),
                                                  ),
                                                ],
                                              ),
                                      ),

                                    // Отрисовка найденных анатомических ориентиров поверх кадра
                                    if (_faceFeatures != null)
                                      CustomPaint(
                                        painter: FaceLandmarksPainter(
                                          features: _faceFeatures!,
                                          previewSize: cameraController?.value.previewSize,
                                          isFrontCamera: controller.camera.currentDirection == CameraLensDirection.front,
                                        ),
                                      ),

                                    // Полупрозрачный направляющий овал для лица
                                    IgnorePointer(
                                      child: Center(
                                        child: Container(
                                          width: 180,
                                          height: 240,
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(90),
                                            border: Border.all(
                                              color: (_faceFeatures?.isValid ?? false)
                                                  ? AppColors.mint
                                                  : Colors.white.withValues(alpha: 0.35),
                                              width: 2,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),

                                    // Кнопка смены камеры
                                    if (cameraReady)
                                      Positioned(
                                        top: 8,
                                        right: 8,
                                        child: IconButton.filledTonal(
                                          icon: const Icon(Icons.flip_camera_ios, size: 20),
                                          onPressed: _busy ? null : _switchCamera,
                                          style: IconButton.styleFrom(
                                            backgroundColor: Colors.black.withValues(alpha: 0.5),
                                            foregroundColor: Colors.white,
                                          ),
                                        ),
                                      ),

                                    // Индикатор обработки
                                    if (_busy)
                                      Container(
                                        color: Colors.black.withValues(alpha: 0.55),
                                        child: const Center(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              CircularProgressIndicator(color: AppColors.mint),
                                              SizedBox(height: 14),
                                              Text(
                                                'Поиск лица и анатомических областей…',
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Ошибка или предупреждение
                            if (_error != null) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: AppColors.danger.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.error_outline, size: 16, color: AppColors.danger),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _error!,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppColors.danger,
                                          height: 1.3,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),
                            ],

                            // Главная кнопка снимка и детекции
                            GradientButton(
                              label: _busy ? 'Анализ лица…' : 'Сделать снимок и войти',
                              icon: Icons.camera_alt_outlined,
                              loading: _busy,
                              onPressed: _busy ? null : _captureAndScanFace,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Кнопка для быстрого демо-входа (если нет физической камеры)
                      TextButton.icon(
                        onPressed: _busy ? null : _triggerDemoUnlock,
                        icon: const Icon(Icons.fingerprint, size: 16, color: AppColors.mint),
                        label: const Text(
                          'Демо-вход по эталонному лицу',
                          style: TextStyle(fontSize: 12.5, color: AppColors.mint),
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Для доступа лицо должно быть в кадре с видимыми глазами, носом, щеками и ртом',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11, color: AppColors.textFaint),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
