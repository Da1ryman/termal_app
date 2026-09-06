import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import '../core/app_logger.dart';

/// Результат распознавания лица и проверки всех требуемых анатомических областей.
class DetectedFaceFeatures {
  const DetectedFaceFeatures({
    required this.hasFace,
    required this.hasLeftEye,
    required this.hasRightEye,
    required this.hasNose,
    required this.hasLeftCheek,
    required this.hasRightCheek,
    required this.hasMouth,
    this.boundingBox,
    this.leftEyePos,
    this.rightEyePos,
    this.nosePos,
    this.leftCheekPos,
    this.rightCheekPos,
    this.mouthPos,
    this.faceContour = const [],
    this.leftEyeContour = const [],
    this.rightEyeContour = const [],
    this.noseBridgeContour = const [],
    this.noseBottomContour = const [],
    this.lipsContour = const [],
    this.failureReason,
    this.imageWidth,
    this.imageHeight,
  });

  final bool hasFace;
  final bool hasLeftEye;
  final bool hasRightEye;
  final bool hasNose;
  final bool hasLeftCheek;
  final bool hasRightCheek;
  final bool hasMouth;

  final Rect? boundingBox;
  final Point<int>? leftEyePos;
  final Point<int>? rightEyePos;
  final Point<int>? nosePos;
  final Point<int>? leftCheekPos;
  final Point<int>? rightCheekPos;
  final Point<int>? mouthPos;

  final List<Point<int>> faceContour;
  final List<Point<int>> leftEyeContour;
  final List<Point<int>> rightEyeContour;
  final List<Point<int>> noseBridgeContour;
  final List<Point<int>> noseBottomContour;
  final List<Point<int>> lipsContour;

  final String? failureReason;
  final double? imageWidth;
  final double? imageHeight;

  /// Все требуемые части лица (глаза, нос, щеки, рот) найдены.
  bool get isValid =>
      hasFace &&
      hasLeftEye &&
      hasRightEye &&
      hasNose &&
      hasLeftCheek &&
      hasRightCheek &&
      hasMouth;

  /// Список отсутствующих областей для вывода пользователю
  List<String> get missingParts {
    final list = <String>[];
    if (!hasFace) list.add('лицо');
    if (!hasLeftEye || !hasRightEye) list.add('глаза');
    if (!hasNose) list.add('нос');
    if (!hasLeftCheek || !hasRightCheek) list.add('щёки');
    if (!hasMouth) list.add('рот');
    return list;
  }
}

/// Сервис обнаружения лица и анатомических ориентиров через Google ML Kit.
class FaceDetectorService {
  FaceDetector? _detector;

  FaceDetector _getDetector() {
    return _detector ??= FaceDetector(
      options: FaceDetectorOptions(
        enableLandmarks: true,
        enableContours: true,
        enableClassification: false,
        performanceMode: FaceDetectorMode.accurate,
        minFaceSize: 0.15,
      ),
    );
  }

  /// Проверка доступности ML Kit на текущей платформе (Android/iOS)
  bool get isSupported {
    if (kIsWeb) return false;
    return Platform.isAndroid || Platform.isIOS;
  }

  /// Анализ фото из файла с проверкой всех ключевых областей
  Future<DetectedFaceFeatures> analyzeImageFile(String filePath) async {
    AppLogger.step('FACE_ML', 'Запуск анализа снимка лица через Google ML Kit', filePath);

    if (!isSupported) {
      AppLogger.warn('FACE_ML', 'Платформа не поддерживает нативный ML Kit (демо-режим входа)');
      return _generateDemoFace();
    }

    try {
      final inputImage = InputImage.fromFilePath(filePath);
      final detector = _getDetector();
      final faces = await detector.processImage(inputImage);

      if (faces.isEmpty) {
        AppLogger.warn('FACE_AUTH', 'Лицо не обнаружено в кадре!');
        return const DetectedFaceFeatures(
          hasFace: false,
          hasLeftEye: false,
          hasRightEye: false,
          hasNose: false,
          hasLeftCheek: false,
          hasRightCheek: false,
          hasMouth: false,
          failureReason: 'Лицо не обнаружено в кадре. Пожалуйста, посмотрите в камеру.',
        );
      }

      // Выбираем самое крупное лицо (главный пользователь перед камерой)
      faces.sort((a, b) =>
          (b.boundingBox.width * b.boundingBox.height)
              .compareTo(a.boundingBox.width * a.boundingBox.height));
      final face = faces.first;
      final box = face.boundingBox;

      AppLogger.step('FACE_ML', 'Обнаружено лиц: ${faces.length}. Основное лицо: [${box.width.toInt()}x${box.height.toInt()} на (${box.left.toInt()}, ${box.top.toInt()})]');

      // 1. Ориентиры (Landmarks)
      final leftEyeLm = face.landmarks[FaceLandmarkType.leftEye]?.position;
      final rightEyeLm = face.landmarks[FaceLandmarkType.rightEye]?.position;
      final noseLm = face.landmarks[FaceLandmarkType.noseBase]?.position;
      final leftCheekLm = face.landmarks[FaceLandmarkType.leftCheek]?.position;
      final rightCheekLm = face.landmarks[FaceLandmarkType.rightCheek]?.position;
      final mouthBottomLm = face.landmarks[FaceLandmarkType.bottomMouth]?.position;
      final mouthLeftLm = face.landmarks[FaceLandmarkType.leftMouth]?.position;
      final mouthRightLm = face.landmarks[FaceLandmarkType.rightMouth]?.position;

      // 2. Контуры (Contours)
      final faceContour = face.contours[FaceContourType.face]?.points ?? const [];
      final leftEyeContour = face.contours[FaceContourType.leftEye]?.points ?? const [];
      final rightEyeContour = face.contours[FaceContourType.rightEye]?.points ?? const [];
      final noseBridgeContour = face.contours[FaceContourType.noseBridge]?.points ?? const [];
      final noseBottomContour = face.contours[FaceContourType.noseBottom]?.points ?? const [];
      final upperLipTop = face.contours[FaceContourType.upperLipTop]?.points ?? const [];
      final lowerLipBottom = face.contours[FaceContourType.lowerLipBottom]?.points ?? const [];
      final lipsContour = [...upperLipTop, ...lowerLipBottom];

      // Валидация областей
      final hasLeftEye = leftEyeLm != null || leftEyeContour.isNotEmpty;
      final hasRightEye = rightEyeLm != null || rightEyeContour.isNotEmpty;
      final hasNose = noseLm != null || noseBottomContour.isNotEmpty || noseBridgeContour.isNotEmpty;
      final hasLeftCheek = leftCheekLm != null || faceContour.length > 20;
      final hasRightCheek = rightCheekLm != null || faceContour.length > 20;
      final hasMouth = mouthBottomLm != null || mouthLeftLm != null || mouthRightLm != null || lipsContour.isNotEmpty;

      // Определение центра рта
      final mouthPos = mouthBottomLm ??
          (mouthLeftLm != null && mouthRightLm != null
              ? Point<int>((mouthLeftLm.x + mouthRightLm.x) ~/ 2, (mouthLeftLm.y + mouthRightLm.y) ~/ 2)
              : (lipsContour.isNotEmpty ? lipsContour.first : null));

      // Подробный лог анатомических ориентиров
      AppLogger.step('FACE_ML', 'Результаты проверки анатомических областей:');
      AppLogger.step('FACE_ML', '  • Овал лица: ${faceContour.isNotEmpty ? "НАЙДЕН (${faceContour.length} точек)" : "Рамка [${box.width.toInt()}x${box.height.toInt()}]"}');
      AppLogger.step('FACE_ML', '  • Глаза: ${hasLeftEye && hasRightEye ? "НАЙДЕНЫ (Левый: ${leftEyeLm?.x},${leftEyeLm?.y}; Правый: ${rightEyeLm?.x},${rightEyeLm?.y})" : "НЕ НАЙДЕНЫ (Левый: $hasLeftEye, Правый: $hasRightEye)"}');
      AppLogger.step('FACE_ML', '  • Нос: ${hasNose ? "НАЙДЕН (Основание: ${noseLm?.x},${noseLm?.y})" : "НЕ НАЙДЕН"}');
      AppLogger.step('FACE_ML', '  • Щёки: ${hasLeftCheek && hasRightCheek ? "НАЙДЕНЫ (L: ${leftCheekLm?.x},${leftCheekLm?.y}; R: ${rightCheekLm?.x},${rightCheekLm?.y})" : "НЕ НАЙДЕНЫ"}');
      AppLogger.step('FACE_ML', '  • Рот: ${hasMouth ? "НАЙДЕН (Координаты: ${mouthPos?.x},${mouthPos?.y})" : "НЕ НАЙДЕН"}');

      final result = DetectedFaceFeatures(
        hasFace: true,
        hasLeftEye: hasLeftEye,
        hasRightEye: hasRightEye,
        hasNose: hasNose,
        hasLeftCheek: hasLeftCheek,
        hasRightCheek: hasRightCheek,
        hasMouth: hasMouth,
        boundingBox: box,
        leftEyePos: leftEyeLm,
        rightEyePos: rightEyeLm,
        nosePos: noseLm,
        leftCheekPos: leftCheekLm,
        rightCheekPos: rightCheekLm,
        mouthPos: mouthPos,
        faceContour: faceContour,
        leftEyeContour: leftEyeContour,
        rightEyeContour: rightEyeContour,
        noseBridgeContour: noseBridgeContour,
        noseBottomContour: noseBottomContour,
        lipsContour: lipsContour,
        imageWidth: inputImage.metadata?.size.width,
        imageHeight: inputImage.metadata?.size.height,
      );

      if (result.isValid) {
        AppLogger.success('FACE_AUTH', 'Все анатомические области лица (глаза, нос, щеки, рот) подтверждены! Доступ разрешен.');
      } else {
        AppLogger.warn('FACE_AUTH', 'Доступ отклонен: не видны области -> ${result.missingParts.join(", ")}');
      }

      return result;
    } catch (e) {
      AppLogger.err('FACE_ML', 'Исключение при анализе ML Kit', e);
      return DetectedFaceFeatures(
        hasFace: false,
        hasLeftEye: false,
        hasRightEye: false,
        hasNose: false,
        hasLeftCheek: false,
        hasRightCheek: false,
        hasMouth: false,
        failureReason: 'Ошибка анализа изображения: $e',
      );
    }
  }

  /// Демо-лицо для эмуляторов и тестов без физической камеры и Google Play Services
  DetectedFaceFeatures generateDemoFace() {
    AppLogger.success('FACE_AUTH', '[ДЕМО-РЕЖИМ] Синтезированы эталонные ориентиры лица (глаза, нос, щеки, рот). Вход разрешен.');
    return const DetectedFaceFeatures(
      hasFace: true,
      hasLeftEye: true,
      hasRightEye: true,
      hasNose: true,
      hasLeftCheek: true,
      hasRightCheek: true,
      hasMouth: true,
      boundingBox: Rect.fromLTWH(100, 150, 400, 500),
      leftEyePos: Point(220, 300),
      rightEyePos: Point(380, 300),
      nosePos: Point(300, 390),
      leftCheekPos: Point(200, 430),
      rightCheekPos: Point(400, 430),
      mouthPos: Point(300, 490),
    );
  }

  DetectedFaceFeatures _generateDemoFace() => generateDemoFace();

  void dispose() {
    _detector?.close();
    _detector = null;
  }
}
