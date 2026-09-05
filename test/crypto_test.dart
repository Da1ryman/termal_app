import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:thermal_app/crypto/crypto_service.dart';

void main() {
  group('CryptoService', () {
    test('шифрование и расшифровка возвращают исходные данные', () {
      final key = CryptoService.newKey();
      final plain = Uint8List.fromList(utf8.encode('секретная заметка'));
      final blob = CryptoService.encrypt(key, plain);

      expect(blob, isNot(equals(plain)));
      expect(CryptoService.decrypt(key, blob), equals(plain));
    });

    test('чужой ключ не расшифровывает контейнер', () {
      final blob = CryptoService.encrypt(
        CryptoService.newKey(),
        Uint8List.fromList([1, 2, 3, 4]),
      );
      expect(
        () => CryptoService.decrypt(CryptoService.newKey(), blob),
        throwsA(anything),
      );
    });

    test('изменение байта в шифротексте ломает GCM-тег', () {
      final key = CryptoService.newKey();
      final blob = CryptoService.encrypt(
        key,
        Uint8List.fromList(List.generate(64, (i) => i)),
      );
      blob[20] = blob[20] ^ 0xFF;
      expect(() => CryptoService.decrypt(key, blob), throwsA(anything));
    });

    test('каждый вызов использует новый nonce', () {
      final key = CryptoService.newKey();
      final plain = Uint8List.fromList([9, 9, 9]);
      final a = CryptoService.encrypt(key, plain);
      final b = CryptoService.encrypt(key, plain);
      expect(a, isNot(equals(b)));
    });

    test('ключи генерируются длиной 256 бит и не повторяются', () {
      final a = CryptoService.newKey();
      final b = CryptoService.newKey();
      expect(a.length, 32);
      expect(a, isNot(equals(b)));
    });

    test('JSON проходит цикл через контейнер', () {
      final key = CryptoService.newKey();
      final value = {
        'notes': [
          {'id': 'a', 'title': 'Тест', 'pinned': true}
        ],
        'count': 1,
      };
      final blob = CryptoService.encryptJson(key, value);
      expect(CryptoService.decryptJson(key, blob), equals(value));
    });
  });
}
