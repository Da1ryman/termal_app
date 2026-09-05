# Memory Vault

## Архитектура проекта Thermal Vault

### 1. Нативный слой (Android)
- **Файл**: `android/app/src/main/kotlin/com/example/thermal_app/MainActivity.kt`
- **FLAG_SECURE**: Блокировка скриншотов и превью в недавних приложениях.
- **FLIR SDK**: Интеграция `ThermalSdkAndroid.init()`, сканирование интерфейсов камеры (кроме EMULATOR), таймаут 8 сек, захват температур `ArrayList<Double>` в Цельсиях.
- **AndroidKeyStore**:
  - Алиас: `thermal_vault_dek_wrapper` (AES/GCM/NoPadding, 256 бит, `setUnlockedDeviceRequired(true)`).
  - Методы MethodChannel (`com.example.thermal/channel`):
    - `getThermalSnapshot`: Запуск сканирования и получение 1 кадра с FLIR.
    - `keystoreInfo`: Доступность и аппаратная защита (KeyStore vs Software).
    - `secureWrap`: Заворачивание 256-битного DEK.
    - `secureUnwrap`: Разворачивание DEK.

### 2. Слой состояния и оркестрации
- **Файл**: `lib/app/vault_controller.dart` (`VaultController`):
  - Координирует `VaultService`, `ThermalService`, `CameraService`, `RecognitionService`.
  - Управляет состоянием замка: `loading`, `needsEnrollment`, `locked`, `unlocked`.
  - Отвечает за сессию, автоблокировку, сбор совмещенного кадра `captureFused()`.

### 3. Криптография и хранилище данных
- **`lib/crypto/crypto_service.dart`**: AES-256-GCM шифрование контейнеров через PointyCastle (nonce 12 байт, tag 128 бит).
- **`lib/platform/device_key_service.dart`**: Вызов нативного MethodChannel для wrap/unwrap DEK.
- **`lib/data/vault_service.dart`**:
  - Файловая структура в `app_documents/vault/`: `header.json`, `*.bin` (заметки, файлы, статистика, биометрия), `blobs/<id>.bin`.
  - Защита от подбора: экспоненциальная блокировка после 4 неудачных попыток (15с - 15мин).
- **Репозитории**:
  - `BioRepository`: шаблоны термограмм (до 12 шт).
  - `FilesRepository`: зашифрованные пользовательские файлы и `.thermal`.
  - `NotesRepository`: зашифрованные заметки.
  - `StatsRepository`: аналитика входов, метрик модели и действий.

### 4. Тепловизор и модель биометрии
- **`lib/thermal/thermal_frame.dart`**: Модель кадра, min/max/median/avg, бинарный формат `.thermal` v2 со вложенным JPEG.
- **`lib/thermal/thermal_service.dart`**: Вызов нативного канала или синтетический генератор `demoFrame()`.
- **`lib/thermal/camera_service.dart`**: Видоискатель через плагин `camera`.
- **`lib/thermal/recognition_service.dart`**:
  - Извлечение вектора (сетка 16x16, high-pass filter, 12-bin гистограмма, квадранты = 272-мерный вектор).
  - Косинусная близость + центроид зарегистрированных шаблонов.
  - ВНИМАНИЕ: Нет компьютерного зрения для детекции лица (Face Landmarks/Mesh); распознавание чисто по тепловому порогу ROI.

### 5. Пользовательский интерфейс (UI)
- `EnrollPage`: Регистрация 5 эталонов без возможности задать пароль.
- `LockPage`: Экран разблокировки только по термограмме.
- `HomeShell`: Каркас с 4 вкладками:
  1. `ThermalPage`: Захват с Lepton, видоискатель, совмещение слоев, сохранение в хранилище.
  2. `FilesPage` + `FilePreviewPage`: Зашифрованное файловое хранилище.
  3. `NotesPage` + `NoteEditorPage`: Зашифрованные заметки Markdown.
  4. `SettingsPage`: 3 вкладки (Аналитика/графики, Настройка модели и палитр, Безопасность/KeyStore).

