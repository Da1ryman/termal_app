import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:pointycastle/export.dart';

/// Низкоуровневая криптография хранилища.
///
/// Все контейнеры (заметки, файлы, статистика, биошаблоны) шифруются одним
/// ключом данных в режиме AES-256-GCM. Формат блоба:
/// `[версия:1][nonce:12][шифротекст+тег]`.
///
/// Сам ключ данных не выводится из пароля — его заворачивает устройство,
/// см. `platform/device_key_service.dart`.
class CryptoService {
  static const int _nonceLength = 12;
  static const int _keyLength = 32;
  static const int _macBits = 128;
  static const int _blobVersion = 1;

  static final Random _rng = Random.secure();

  static Uint8List randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _rng.nextInt(256);
    }
    return out;
  }

  static Uint8List newKey() => randomBytes(_keyLength);

  static Uint8List encrypt(Uint8List key, Uint8List plain, {Uint8List? aad}) {
    final nonce = randomBytes(_nonceLength);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters(
          KeyParameter(key),
          _macBits,
          nonce,
          aad ?? Uint8List(0),
        ),
      );
    final body = cipher.process(plain);
    final out = Uint8List(1 + _nonceLength + body.length);
    out[0] = _blobVersion;
    out.setRange(1, 1 + _nonceLength, nonce);
    out.setRange(1 + _nonceLength, out.length, body);
    return out;
  }

  static Uint8List decrypt(Uint8List key, Uint8List blob, {Uint8List? aad}) {
    if (blob.length < 1 + _nonceLength + 16) {
      throw const FormatException('Повреждённый контейнер: слишком короткий');
    }
    if (blob[0] != _blobVersion) {
      throw FormatException('Неизвестная версия контейнера: ${blob[0]}');
    }
    final nonce = blob.sublist(1, 1 + _nonceLength);
    final body = blob.sublist(1 + _nonceLength);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        false,
        AEADParameters(
          KeyParameter(key),
          _macBits,
          nonce,
          aad ?? Uint8List(0),
        ),
      );
    return cipher.process(body);
  }

  static Uint8List encryptJson(Uint8List key, Object? value) =>
      encrypt(key, Uint8List.fromList(utf8.encode(jsonEncode(value))));

  static dynamic decryptJson(Uint8List key, Uint8List blob) =>
      jsonDecode(utf8.decode(decrypt(key, blob)));

  static String sha256Base64(List<int> data) =>
      base64Encode(c.sha256.convert(data).bytes);
}
