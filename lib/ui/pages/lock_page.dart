import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/app_logger.dart';
import '../../core/theme.dart';
import '../../thermal/face_detector_service.dart';
import '../../thermal/face_thermal_mapper.dart';
import '../../thermal/thermal_frame.dart';
import '../widgets/aurora_background.dart';
import '../widgets/face_landmarks_painter.dart';
import '../widgets/face_thermal_overlay.dart';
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
  ThermalFrame? _thermalFrame;
  FaceThermalAnalysis? _faceAnalysis;
  ThermalFaceMaskMode _maskMode = ThermalFaceMaskMode.faceMask;
  double _overlayOpacity = 0.70;
  bool _showingThermalOverlay = false;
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
    // Запуск только задней камеры, совмещенной с тепловым датчиком
    await controller.startCamera(front: false);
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
      _thermalFrame = null;
      _faceAnalysis = null;
      _showingThermalOverlay = false;
      _lastCapturedBytes = null;
    });

    try {
      final shot = await controller.camera.capturePicture();
      await controller.camera.pause();
      if (shot == null) {
        // Если камера недоступна на устройстве/эмуляторе, используем тестовую валидацию
        AppLogger.warn('CAMERA', 'Не удалось получить снимок с камеры (используется демо-скан)');
        final demoFeatures = controller.faceDetector.generateDemoFace();
        await _handleScanResult(demoFeatures, null);
        return;
      }

      final bytes = await shot.readAsBytes();
      _lastCapturedBytes = bytes;

      double? imgW;
      double? imgH;
      try {
        final decoded = await decodeImageFromList(bytes);
        imgW = decoded.width.toDouble();
        imgH = decoded.height.toDouble();
      } catch (_) {}

      final features = await controller.faceDetector.analyzeImageFile(
        shot.path,
        imageWidth: imgW,
        imageHeight: imgH,
      );
      await _handleScanResult(features, bytes);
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

  /// Обработка результата детекции и наложение термограммы
  Future<void> _handleScanResult(DetectedFaceFeatures features, Uint8List? bytes) async {
    if (!mounted) return;
    final controller = context.read<VaultController>();
    setState(() {
      _faceFeatures = features;
    });

    if (features.isValid) {
      try {
        // Приложение работает с задней камерой, совмещенной с тепловизором FLIR
        final thermalFrame = await controller.thermal.capture();
        final analysis = FaceThermalMapper.analyze(
          features: features,
          frame: thermalFrame,
          isFrontCamera: false,
        );

        setState(() {
          _busy = false;
          _thermalFrame = thermalFrame;
          _faceAnalysis = analysis;
          _showingThermalOverlay = true;
        });
        AppLogger.success('FACE_AUTH', 'Термограмма наложена на контуры лица (T ср: ${analysis.faceAvgTemp.toStringAsFixed(1)}°C)');
      } catch (e) {
        AppLogger.err('FACE_AUTH', 'Ошибка построения теплового наложения', e);
        await controller.camera.resume();
        setState(() {
          _busy = false;
          _error = 'Ошибка обработки тепловых данных: $e';
        });
        _shake.forward(from: 0);
      }
    } else {
      await controller.camera.resume();
      setState(() {
        _busy = false;
        _showingThermalOverlay = false;
        final missing = features.missingParts.join(', ');
        _error = features.failureReason ??
            'Лицо не верифицировано: не найдены зоны ($missing). Пожалуйста, посмотрите прямо в камеру.';
      });
      _shake.forward(from: 0);
    }
  }

  /// Подтверждение входа после осмотра наложенной термограммы
  Future<void> _confirmUnlock() async {
    final features = _faceFeatures;
    if (features == null || !features.isValid) return;

    final controller = context.read<VaultController>();
    setState(() => _busy = true);

    await controller.camera.stop();
    final ok = await controller.unlockWithFace(
      features,
      photoBytes: _lastCapturedBytes,
      thermalFrame: _thermalFrame,
      faceAnalysis: _faceAnalysis,
    );

    if (!ok && mounted) {
      await controller.camera.resume();
      setState(() {
        _busy = false;
        _showingThermalOverlay = false;
        _error = 'Ошибка при открытии хранилища';
      });
      _shake.forward(from: 0);
    }
  }

  /// Сбросить текущий снимок и вернуться к живому видоискателю
  Future<void> _retakeFace() async {
    final controller = context.read<VaultController>();
    setState(() {
      _faceFeatures = null;
      _thermalFrame = null;
      _faceAnalysis = null;
      _showingThermalOverlay = false;
      _lastCapturedBytes = null;
      _error = null;
      _busy = false;
    });
    await controller.camera.resume();
  }

  /// Резервный демо-вход (для работы без камеры на эмуляторе/тестах)
  Future<void> _triggerDemoUnlock() async {
    final controller = context.read<VaultController>();
    final demoFace = controller.faceDetector.generateDemoFace();
    setState(() {
      _lastCapturedBytes = null;
      _busy = true;
    });
    await _handleScanResult(demoFace, null);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final cameraReady = controller.camera.isReady;
    final cameraController = controller.camera.controller;
    final pSize = cameraController?.value.previewSize;
    final Size? activePreviewSize = (_faceFeatures?.imageWidth != null && _faceFeatures?.imageHeight != null)
        ? Size(_faceFeatures!.imageWidth!, _faceFeatures!.imageHeight!)
        : (pSize != null ? Size(pSize.height, pSize.width) : null);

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

                                    // Наложение термограммы на лицо или отрисовка контуров
                                    if (_showingThermalOverlay && _faceFeatures != null)
                                      Positioned.fill(
                                        child: FaceThermalOverlayView(
                                          features: _faceFeatures!,
                                          thermalFrame: _thermalFrame,
                                          analysis: _faceAnalysis,
                                          previewSize: activePreviewSize,
                                          isFrontCamera: false,
                                          opacity: _overlayOpacity,
                                          maskMode: _maskMode,
                                          paletteIndex: controller.settings.paletteIndex,
                                        ),
                                      )
                                    else if (_faceFeatures != null)
                                      Positioned.fill(
                                        child: CustomPaint(
                                          painter: FaceLandmarksPainter(
                                            features: _faceFeatures!,
                                            previewSize: activePreviewSize,
                                            isFrontCamera: false,
                                          ),
                                        ),
                                      ),

                                    // Полупрозрачный направляющий овал для лица (только в режиме живого видоискателя)
                                    if (!_showingThermalOverlay)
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

                            // Панель теплового анализа лица и управления проекцией
                            if (_showingThermalOverlay && _faceAnalysis != null) ...[
                              _ThermalOverlayControls(
                                maskMode: _maskMode,
                                opacity: _overlayOpacity,
                                analysis: _faceAnalysis!,
                                onModeChanged: (m) => setState(() => _maskMode = m),
                                onOpacityChanged: (o) => setState(() => _overlayOpacity = o),
                              ),
                              const SizedBox(height: 14),
                              GradientButton(
                                label: 'Войти в хранилище',
                                icon: Icons.lock_open_rounded,
                                loading: _busy,
                                onPressed: _busy ? null : _confirmUnlock,
                              ),
                              const SizedBox(height: 10),
                              OutlinedButton.icon(
                                onPressed: _busy ? null : _retakeFace,
                                icon: const Icon(Icons.refresh, size: 16, color: AppColors.textDim),
                                label: const Text('Сделать другой снимок', style: TextStyle(color: AppColors.textDim)),
                                style: OutlinedButton.styleFrom(
                                  side: const BorderSide(color: AppColors.stroke),
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                              ),
                            ] else ...[
                              // Главная кнопка снимка и детекции
                              GradientButton(
                                label: _busy ? 'Анализ лица…' : 'Сделать снимок и войти',
                                icon: Icons.camera_alt_outlined,
                                loading: _busy,
                                onPressed: _busy ? null : _captureAndScanFace,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      if (!_showingThermalOverlay) ...[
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

/// Панель управления проекцией термограммы и сводка температур лица
class _ThermalOverlayControls extends StatelessWidget {
  const _ThermalOverlayControls({
    required this.maskMode,
    required this.opacity,
    required this.analysis,
    required this.onModeChanged,
    required this.onOpacityChanged,
  });

  final ThermalFaceMaskMode maskMode;
  final double opacity;
  final FaceThermalAnalysis analysis;
  final ValueChanged<ThermalFaceMaskMode> onModeChanged;
  final ValueChanged<double> onOpacityChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Переключатель режима проекции
        Row(
          children: [
            _modeButton(
              label: 'Маска лица',
              icon: Icons.face,
              selected: maskMode == ThermalFaceMaskMode.faceMask,
              onTap: () => onModeChanged(ThermalFaceMaskMode.faceMask),
            ),
            const SizedBox(width: 8),
            _modeButton(
              label: 'Полный кадр',
              icon: Icons.fullscreen,
              selected: maskMode == ThermalFaceMaskMode.fullFrame,
              onTap: () => onModeChanged(ThermalFaceMaskMode.fullFrame),
            ),
            const SizedBox(width: 8),
            _modeButton(
              label: 'Точки зон',
              icon: Icons.scatter_plot,
              selected: maskMode == ThermalFaceMaskMode.landmarksOnly,
              onTap: () => onModeChanged(ThermalFaceMaskMode.landmarksOnly),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // Регулятор прозрачности
        if (maskMode != ThermalFaceMaskMode.landmarksOnly) ...[
          Row(
            children: [
              const Icon(Icons.opacity, size: 16, color: AppColors.textDim),
              const SizedBox(width: 8),
              const Text('Тепловой слой:', style: TextStyle(fontSize: 12, color: AppColors.textDim)),
              Expanded(
                child: Slider(
                  value: opacity.clamp(0.1, 1.0),
                  min: 0.1,
                  max: 1.0,
                  activeColor: AppColors.mint,
                  onChanged: onOpacityChanged,
                ),
              ),
              Text(
                '${(opacity * 100).round()}%',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.mint),
              ),
            ],
          ),
          const SizedBox(height: 6),
        ],

        // Сводка температур анатомических зон
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.surfaceHi.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.stroke),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.thermostat, size: 16, color: AppColors.hot),
                      SizedBox(width: 6),
                      Text(
                        'Тепловой профиль лица',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.text),
                      ),
                    ],
                  ),
                  Text(
                    'Ср: ${analysis.faceAvgTemp.toStringAsFixed(1)}°C',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.mint),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Блок физиологической валидации (Liveness check: глаза теплее носа)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: analysis.isPhysiologicallyValid
                      ? AppColors.mint.withValues(alpha: 0.10)
                      : AppColors.danger.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: analysis.isPhysiologicallyValid
                        ? AppColors.mint.withValues(alpha: 0.35)
                        : AppColors.danger.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      analysis.isPhysiologicallyValid
                          ? Icons.verified_user_outlined
                          : Icons.warning_amber_rounded,
                      size: 15,
                      color: analysis.isPhysiologicallyValid ? AppColors.mint : AppColors.danger,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        analysis.physiologicalSummary,
                        style: TextStyle(
                          fontSize: 11,
                          color: analysis.isPhysiologicallyValid ? AppColors.mint : AppColors.danger,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final lm in analysis.landmarks)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: lm.statusColor.withValues(alpha: 0.45)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${lm.name}: ',
                            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: Colors.white70),
                          ),
                          Text(
                            lm.formattedTemp,
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: lm.statusColor),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '(${lm.expectedRangeText})',
                            style: const TextStyle(fontSize: 9, color: AppColors.textFaint),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _modeButton({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppColors.mint.withValues(alpha: 0.18) : AppColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? AppColors.mint : AppColors.stroke),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 14, color: selected ? AppColors.mint : AppColors.textDim),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? AppColors.mint : AppColors.textDim,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

