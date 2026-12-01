import 'dart:io' show Platform;
import 'dart:math';
import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import '../core/app_logger.dart';
import 'face_geometry.dart';

/// Разбор одного кадра видеопотока: нашлось ли лицо, в каком ракурсе
/// и какой у него геометрический дескриптор.
class FaceObservation {
  const FaceObservation({
    required this.faceFound,
    required this.timestamp,
    this.box,
    this.imageSize,
    this.contour = const [],
    this.yaw = 0,
    this.pitch = 0,
    this.roll = 0,
    this.descriptor,
    this.faceSize = 0,
    this.failureReason,
  });

  factory FaceObservation.none(String reason) => FaceObservation(
    faceFound: false,
    timestamp: DateTime.now(),
    failureReason: reason,
  );

  final bool faceFound;
  final DateTime timestamp;

  /// Рамка лица в координатах кадра, повёрнутого «как видит человек».
  final Rect? box;
  final Size? imageSize;

  /// Все контурные точки — для отрисовки поверх видоискателя.
  final List<Offset> contour;

  /// Углы головы, градусы: поворот влево-вправо, кивок, наклон к плечу.
  final double yaw;
  final double pitch;
  final double roll;

  final List<double>? descriptor;

  /// Ширина лица относительно ширины кадра, 0..1.
  final double faceSize;
  final String? failureReason;

  /// Предельные углы, при которых кадр идёт в идентификацию: геометрия
  /// лица сравнима только в анфас.
  static const double maxYaw = 15;
  static const double maxPitch = 15;

  /// Минимальная доля ширины кадра, которую должно занимать лицо.
  static const double minFaceSize = 0.22;

  bool get isFrontal => yaw.abs() <= maxYaw && pitch.abs() <= maxPitch;

  /// Кадр пригоден для идентификации.
  bool get usable => hint == null;

  /// Почему кадр не годится (или `null`, если годится).
  String? get hint {
    if (!faceFound) return failureReason ?? 'Лицо не найдено';
    if (faceSize < minFaceSize) return 'Лицо слишком далеко — подойдите ближе';
    if (!isFrontal) return 'Смотрите прямо в камеру';
    if (descriptor == null) return 'Контур лица прочитан не полностью';
    return null;
  }
}

/// Поиск лица и построение дескриптора через Google ML Kit.
class FaceIdentityService {
  FaceDetector? _detector;
  bool _busy = false;

  bool get isSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  FaceDetector get _faceDetector => _detector ??= FaceDetector(
    options: FaceDetectorOptions(
      enableContours: true,
      enableLandmarks: false,
      enableClassification: false,
      performanceMode: FaceDetectorMode.accurate,
      minFaceSize: 0.15,
    ),
  );

  /// Анализ кадра видеопотока. Возвращает `null`, если предыдущий кадр
  /// ещё в обработке — такой кадр просто пропускается.
  Future<FaceObservation?> process(
    CameraImage image,
    CameraDescription camera,
  ) async {
    if (_busy) return null;
    _busy = true;
    try {
      final input = _toInputImage(image, camera);
      if (input == null) {
        return FaceObservation.none('Формат кадра камеры не поддерживается');
      }
      return await _detect(input, _uprightSize(image, camera));
    } catch (e) {
      AppLogger.err('FACE_ML', 'Ошибка анализа кадра', e);
      return FaceObservation.none('Ошибка анализа кадра: $e');
    } finally {
      _busy = false;
    }
  }

  Future<FaceObservation?> processVisualJpeg(Uint8List jpeg) async {
    if (_busy) return null;
    _busy = true;
    try {
      final codec = await instantiateImageCodec(jpeg);
      try {
        final image = (await codec.getNextFrame()).image;
        try {
          final pixels = await image.toByteData(
            format: ImageByteFormat.rawRgba,
          );
          if (pixels == null) return null;
          final input = InputImage.fromBitmap(
            bitmap: pixels.buffer.asUint8List(
              pixels.offsetInBytes,
              pixels.lengthInBytes,
            ),
            width: image.width,
            height: image.height,
          );
          return await _detect(
            input,
            Size(image.width.toDouble(), image.height.toDouble()),
          );
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (e) {
      AppLogger.err('FACE_ML', 'Ошибка анализа оптического кадра FLIR', e);
      return null;
    } finally {
      _busy = false;
    }
  }

  Future<FaceObservation> _detect(InputImage input, Size size) async {
    final faces = await _faceDetector.processImage(input);
    if (faces.isEmpty) return FaceObservation.none('Лицо не найдено');

    faces.sort(
      (a, b) => (b.boundingBox.width * b.boundingBox.height).compareTo(
        a.boundingBox.width * a.boundingBox.height,
      ),
    );
    final face = faces.first;
    final points = keyPoints(face);

    return FaceObservation(
      faceFound: true,
      timestamp: DateTime.now(),
      box: face.boundingBox,
      imageSize: size,
      contour: [
        for (final c in face.contours.values)
          if (c != null)
            for (final p in c.points) Offset(p.x.toDouble(), p.y.toDouble()),
      ],
      yaw: face.headEulerAngleY ?? 0,
      pitch: face.headEulerAngleX ?? 0,
      roll: face.headEulerAngleZ ?? 0,
      descriptor: points == null ? null : FaceGeometry.descriptor(points),
      faceSize: size.width == 0 ? 0 : face.boundingBox.width / size.width,
    );
  }

  /// Ключевые точки [FaceGeometry.names] из контуров ML Kit.
  /// `null`, если нужного контура в ответе нет.
  static Map<String, Offset>? keyPoints(Face face) {
    final left = face.contours[FaceContourType.leftEye]?.points;
    final right = face.contours[FaceContourType.rightEye]?.points;
    if (left == null || left.isEmpty || right == null || right.isEmpty) {
      return null;
    }
    Offset center(List<Point<int>> points) {
      final sum = points.fold<Offset>(
        Offset.zero,
        (sum, p) => sum + Offset(p.x.toDouble(), p.y.toDouble()),
      );
      return sum / points.length.toDouble();
    }

    var axis = center(right) - center(left);
    if (axis.distance < 1) return null;
    if (axis.dx < 0) axis = -axis;
    axis = axis / axis.distance;

    // Экстремумы контуров ищем в системе координат, выровненной по глазам.
    List<Offset>? contour(FaceContourType type) {
      final c = face.contours[type];
      if (c == null || c.points.isEmpty) return null;
      return [
        for (final p in c.points)
          Offset(p.x * axis.dx + p.y * axis.dy, p.y * axis.dx - p.x * axis.dy),
      ];
    }

    final eyeL = contour(FaceContourType.leftEye);
    final eyeR = contour(FaceContourType.rightEye);
    final browL = contour(FaceContourType.leftEyebrowTop);
    final browR = contour(FaceContourType.rightEyebrowTop);
    final bridge = contour(FaceContourType.noseBridge);
    final noseBottom = contour(FaceContourType.noseBottom);
    final upperLip = contour(FaceContourType.upperLipTop);
    final lowerLip = contour(FaceContourType.lowerLipBottom);
    final oval = contour(FaceContourType.face);
    if (eyeL == null ||
        eyeR == null ||
        browL == null ||
        browR == null ||
        bridge == null ||
        noseBottom == null ||
        upperLip == null ||
        lowerLip == null ||
        oval == null) {
      return null;
    }

    final mouthL = _minBy(upperLip, (p) => p.dx);
    final mouthR = _minBy(upperLip, (p) => -p.dx);
    final mouthY = (mouthL.dy + mouthR.dy) / 2;
    final centerX = oval.map((p) => p.dx).reduce((a, b) => a + b) / oval.length;
    final ovalLeft = oval.where((p) => p.dx < centerX).toList();
    final ovalRight = oval.where((p) => p.dx >= centerX).toList();
    if (ovalLeft.isEmpty || ovalRight.isEmpty) return null;

    return {
      'eyeL.l': _minBy(eyeL, (p) => p.dx),
      'eyeL.r': _minBy(eyeL, (p) => -p.dx),
      'eyeL.t': _minBy(eyeL, (p) => p.dy),
      'eyeL.b': _minBy(eyeL, (p) => -p.dy),
      'eyeR.l': _minBy(eyeR, (p) => p.dx),
      'eyeR.r': _minBy(eyeR, (p) => -p.dx),
      'eyeR.t': _minBy(eyeR, (p) => p.dy),
      'eyeR.b': _minBy(eyeR, (p) => -p.dy),
      'browL.l': _minBy(browL, (p) => p.dx),
      'browL.r': _minBy(browL, (p) => -p.dx),
      'browR.l': _minBy(browR, (p) => p.dx),
      'browR.r': _minBy(browR, (p) => -p.dx),
      'nose.bridge': _minBy(bridge, (p) => p.dy),
      'nose.tip': _minBy(bridge, (p) => -p.dy),
      'nose.l': _minBy(noseBottom, (p) => p.dx),
      'nose.r': _minBy(noseBottom, (p) => -p.dx),
      'mouth.l': mouthL,
      'mouth.r': mouthR,
      'lip.top': upperLip[upperLip.length ~/ 2],
      'lip.bottom': lowerLip[lowerLip.length ~/ 2],
      'face.top': _minBy(oval, (p) => p.dy),
      'face.chin': _minBy(oval, (p) => -p.dy),
      'face.l': _minBy(oval, (p) => p.dx),
      'face.r': _minBy(oval, (p) => -p.dx),
      'jaw.l': _minBy(ovalLeft, (p) => (p.dy - mouthY).abs()),
      'jaw.r': _minBy(ovalRight, (p) => (p.dy - mouthY).abs()),
    };
  }

  static Offset _minBy(List<Offset> points, double Function(Offset p) key) {
    var best = points.first;
    var bestKey = key(best);
    for (final p in points.skip(1)) {
      final k = key(p);
      if (k < bestKey) {
        best = p;
        bestKey = k;
      }
    }
    return best;
  }

  /// Кадр CameraX -> вход ML Kit. Телефон держат вертикально, поэтому
  /// поворот определяется только ориентацией сенсора.
  InputImage? _toInputImage(CameraImage image, CameraDescription camera) {
    final rotation = InputImageRotationValue.fromRawValue(
      camera.sensorOrientation,
    );
    final raw = image.format.raw;
    final format = raw is int ? InputImageFormatValue.fromRawValue(raw) : null;
    if (rotation == null || format == null) return null;
    if (Platform.isAndroid && format != InputImageFormat.nv21) return null;
    if (image.planes.length != 1) return null;
    final plane = image.planes.first;
    return InputImage.fromBytes(
      bytes: plane.bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: plane.bytesPerRow,
      ),
    );
  }

  Size _uprightSize(CameraImage image, CameraDescription camera) {
    final quarter = camera.sensorOrientation % 180 != 0;
    return quarter
        ? Size(image.height.toDouble(), image.width.toDouble())
        : Size(image.width.toDouble(), image.height.toDouble());
  }

  void dispose() {
    _detector?.close();
    _detector = null;
  }
}

/// Проба лица, собранная из нескольких кадров видеопотока.
class FaceProbe {
  const FaceProbe({
    required this.descriptor,
    required this.framesUsed,
    required this.framesSeen,
    required this.faceFound,
    required this.latencyMs,
    this.faceSize = 0,
    this.yaw = 0,
    this.pitch = 0,
    this.roll = 0,
    this.failureReason,
  });

  /// Медианный дескриптор по пригодным кадрам, `null` — если их не набралось.
  final List<double>? descriptor;
  final int framesUsed;

  /// Сколько кадров было разобрано за время сбора.
  final int framesSeen;

  /// Лицо встретилось хотя бы в одном кадре.
  final bool faceFound;
  final int latencyMs;
  final double faceSize;
  final double yaw;
  final double pitch;
  final double roll;
  final String? failureReason;

  bool get ok => descriptor != null;

  /// Доля пригодных кадров среди разобранных.
  double get quality => framesSeen == 0 ? 0 : min(1, framesUsed / framesSeen);
}
