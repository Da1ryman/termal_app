import 'package:flutter/services.dart';

/// Как защищён ключ хранилища.
enum KeyProtection {
  /// Ключ-обёртка живёт в AndroidKeyStore и не покидает защищённый элемент.
  hardware,

  /// KeyStore есть, но ключ реализован программно.
  keystoreSoftware,

  /// KeyStore недоступен (не Android): обёртка лежит файлом рядом с данными.
  file,
}

/// Обёртка ключа данных средствами устройства.
///
/// Пароля в приложении нет, поэтому ключ шифрования данных нельзя вывести
/// из того, что помнит человек. Вместо этого он заворачивается в ключ
/// AndroidKeyStore: тот не извлекается из устройства и не работает, пока
/// экран заблокирован. Скопированные файлы приложения без этого устройства
/// бесполезны.
class DeviceKeyService {
  static const MethodChannel _channel =
      MethodChannel('com.example.thermal/channel');

  KeyProtection? _protection;
  KeyProtection get protection => _protection ?? KeyProtection.file;

  bool get isHardwareBacked => _protection == KeyProtection.hardware;

  /// Проверяет доступность KeyStore. Результат кэшируется на сессию.
  Future<KeyProtection> probe() async {
    final cached = _protection;
    if (cached != null) return cached;
    try {
      final info = await _channel.invokeMapMethod<String, dynamic>('keystoreInfo');
      if (info == null || info['available'] != true) {
        return _protection = KeyProtection.file;
      }
      return _protection = (info['hardwareBacked'] == true)
          ? KeyProtection.hardware
          : KeyProtection.keystoreSoftware;
    } on MissingPluginException {
      return _protection = KeyProtection.file;
    } on PlatformException {
      return _protection = KeyProtection.file;
    }
  }

  /// Заворачивает ключ. null — KeyStore недоступен, нужен файловый резерв.
  Future<Uint8List?> wrap(Uint8List data) async {
    if (await probe() == KeyProtection.file) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('secureWrap', data);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<Uint8List?> unwrap(Uint8List blob) async {
    if (await probe() == KeyProtection.file) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('secureUnwrap', blob);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  String get description => switch (protection) {
        KeyProtection.hardware =>
          'AndroidKeyStore, аппаратный элемент, требует разблокированного экрана',
        KeyProtection.keystoreSoftware =>
          'AndroidKeyStore, программная реализация',
        KeyProtection.file => 'файл на устройстве (KeyStore недоступен)',
      };
}
