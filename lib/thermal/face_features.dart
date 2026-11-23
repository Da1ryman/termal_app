import 'dart:math';
import 'dart:ui';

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
