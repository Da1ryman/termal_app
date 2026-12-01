import 'stats.dart';

/// Пользовательские настройки. Лежат внутри зашифрованного контейнера.
class AppSettings {
  AppSettings({
    this.paletteIndex = 0,
    this.autoLockSeconds = 120,
    this.demoMode = false,
    this.matchThreshold = 0.96,
    this.showGrid = false,
    this.smoothing = true,
    this.cameraEnabled = true,
    this.frontCamera = false,
    this.fusionOpacity = 0.65,
    this.thermalZoom = 1.0,
    this.identityThreshold = 0.95,
    this.experimentScenario = ExperimentScenario.unset,
  });

  /// Индекс тепловой палитры (Ironbow, Arctic, Rainbow, Grayscale, Lava).
  int paletteIndex;

  /// Автоблокировка при уходе приложения в фон, секунды (0 — мгновенно).
  int autoLockSeconds;

  /// Демо-источник кадров — когда физический сенсор недоступен.
  bool demoMode;

  /// Порог тепловой модели распознавания. Во входе больше не участвует:
  /// остался для самопроверки термограмм и старых журналов.
  double matchThreshold;

  /// Порог схожести геометрии лица для первого этапа входа.
  double identityThreshold;

  /// Сценарий текущей серии попыток — «истина» для разметки в отчёте.
  ExperimentScenario experimentScenario;

  bool showGrid;
  bool smoothing;

  /// Совмещать ли термограмму со снимком видимого диапазона.
  bool cameraEnabled;

  /// Фронтальная камера вместо тыловой (тепловой модуль стоит сзади,
  /// поэтому по умолчанию тыловая).
  bool frontCamera;

  /// Прозрачность теплового слоя поверх видимого кадра.
  double fusionOpacity;

  /// Масштаб теплового слоя: поля зрения объективов не совпадают.
  double thermalZoom;

  Map<String, dynamic> toJson() => {
        'paletteIndex': paletteIndex,
        'autoLockSeconds': autoLockSeconds,
        'demoMode': demoMode,
        'matchThreshold': matchThreshold,
        'showGrid': showGrid,
        'smoothing': smoothing,
        'cameraEnabled': cameraEnabled,
        'frontCamera': frontCamera,
        'fusionOpacity': fusionOpacity,
        'thermalZoom': thermalZoom,
        'identityThreshold': identityThreshold,
        'experimentScenario': experimentScenario.name,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
        paletteIndex: json['paletteIndex'] as int? ?? 0,
        autoLockSeconds: json['autoLockSeconds'] as int? ?? 120,
        demoMode: json['demoMode'] as bool? ?? false,
        matchThreshold: (json['matchThreshold'] as num?)?.toDouble() ?? 0.96,
        showGrid: json['showGrid'] as bool? ?? false,
        smoothing: json['smoothing'] as bool? ?? true,
        cameraEnabled: json['cameraEnabled'] as bool? ?? true,
        frontCamera: json['frontCamera'] as bool? ?? false,
        fusionOpacity: (json['fusionOpacity'] as num?)?.toDouble() ?? 0.65,
        thermalZoom: (json['thermalZoom'] as num?)?.toDouble() ?? 1.0,
        identityThreshold:
            (json['identityThreshold'] as num?)?.toDouble() ?? 0.95,
        experimentScenario: ExperimentScenario.values.firstWhere(
          (s) => s.name == json['experimentScenario'],
          orElse: () => ExperimentScenario.unset,
        ),
      );
}
