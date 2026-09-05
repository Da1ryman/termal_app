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
  });

  /// Индекс тепловой палитры (Ironbow, Arctic, Rainbow, Grayscale, Lava).
  int paletteIndex;

  /// Автоблокировка при уходе приложения в фон, секунды (0 — мгновенно).
  int autoLockSeconds;

  /// Демо-источник кадров — когда физический сенсор недоступен.
  bool demoMode;

  /// Порог косинусной близости для принятия решения моделью.
  double matchThreshold;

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
      );
}
