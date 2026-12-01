import 'dart:math';
import 'dart:typed_data';

/// Один радиометрический кадр: температура каждого пикселя в °C.
class ThermalFrame {
  factory ThermalFrame({
    required Float32List data,
    required int width,
    required int height,
    required DateTime capturedAt,
    String source = 'sensor',
  }) {
    // Минимум, максимум, их положение и среднее — за один проход по кадру.
    var minIndex = 0;
    var maxIndex = 0;
    var sum = 0.0;
    if (data.isNotEmpty) {
      var mn = data[0];
      var mx = mn;
      for (var i = 0; i < data.length; i++) {
        final v = data[i];
        if (v < mn) {
          mn = v;
          minIndex = i;
        }
        if (v > mx) {
          mx = v;
          maxIndex = i;
        }
        sum += v;
      }
    }
    return ThermalFrame._(
      data: data,
      width: width,
      height: height,
      capturedAt: capturedAt,
      source: source,
      minIndex: minIndex,
      maxIndex: maxIndex,
      avgTemp: data.isEmpty ? 0 : sum / data.length,
    );
  }

  ThermalFrame._({
    required this.data,
    required this.width,
    required this.height,
    required this.capturedAt,
    required this.source,
    required this.minIndex,
    required this.maxIndex,
    required this.avgTemp,
  })  : minTemp = data.isEmpty ? 0 : data[minIndex],
        maxTemp = data.isEmpty ? 0 : data[maxIndex];

  final Float32List data;
  final int width;
  final int height;
  final DateTime capturedAt;
  final String source;

  final double minTemp;
  final double maxTemp;
  final double avgTemp;

  /// Индексы самого холодного и самого горячего пикселя (первые по порядку).
  final int minIndex;
  final int maxIndex;

  double get span => (maxTemp - minTemp).abs() < 1e-6 ? 1 : maxTemp - minTemp;

  int get pixelCount => data.length;

  double at(int x, int y) {
    final xi = x.clamp(0, width - 1);
    final yi = y.clamp(0, height - 1);
    return data[yi * width + xi];
  }

  /// Медиана — устойчивая оценка фона сцены. Считается один раз
  /// (её спрашивают и детектор, и журнал попыток) выбором за O(n),
  /// без полной сортировки кадра.
  late final double medianTemp = _select(data, data.length ~/ 2);

  /// Верхний процентиль для сегментации при выбросах горячих пикселей.
  late final double warmPercentile = _select(data, (data.length * 0.99).floor());

  late final double stdDev = _stdDev();

  double _stdDev() {
    if (data.length < 2) return 0;
    var sum = 0.0;
    for (final v in data) {
      final d = v - avgTemp;
      sum += d * d;
    }
    return sqrt(sum / (data.length - 1));
  }

  static double _select(Float32List data, int k) {
    if (data.isEmpty) return 0;
    final a = Float32List.fromList(data);
    var lo = 0;
    var hi = a.length - 1;
    while (lo < hi) {
      final pivot = a[(lo + hi) >> 1];
      var i = lo;
      var j = hi;
      while (i <= j) {
        while (a[i] < pivot) {
          i++;
        }
        while (a[j] > pivot) {
          j--;
        }
        if (i <= j) {
          final t = a[i];
          a[i] = a[j];
          a[j] = t;
          i++;
          j--;
        }
      }
      if (k <= j) {
        hi = j;
      } else if (k >= i) {
        lo = i;
      } else {
        break;
      }
    }
    return a[k];
  }

  /// Собирает кадр из плоского списка, пришедшего из нативного слоя.
  /// FLIR SDK отдаёт 640x480 (307200 значений) после апскейлинга.
  factory ThermalFrame.fromFlat(
    List<double> values, {
    int? width,
    int? height,
    String source = 'sensor',
  }) {
    var w = width;
    var h = height;
    if (w == null || h == null) {
      if (values.length == 307200) {
        w = 640;
        h = 480;
      } else if (values.length == 19200) {
        w = 160;
        h = 120;
      } else {
        // Предполагаем соотношение сторон 4:3.
        w = sqrt(values.length * 4 / 3).round();
        h = w == 0 ? 0 : values.length ~/ w;
      }
    }
    return ThermalFrame(
      data: Float32List.fromList(values),
      width: w,
      height: h,
      capturedAt: DateTime.now(),
      source: source,
    );
  }

  /// Размер заголовка кратен 4 байтам: иначе Float32List.sublistView
  /// не сможет читать данные напрямую из буфера.
  static const int headerV1Bytes = 24;
  static const int headerV2Bytes = 32;

  /// Бинарная сериализация для хранения в шифрованном контейнере.
  ///
  /// Версия 2: `'THRM' | ver | резерв | width | height | timestamp |
  /// длина JPEG | резерв | float32[] | JPEG`.
  /// Снимок видимого диапазона лежит в том же файле, чтобы совмещённый кадр
  /// нельзя было разорвать на две части.
  Uint8List toBytes({Uint8List? photo}) {
    final header = ByteData(headerV2Bytes);
    header.setUint8(0, 0x54); // T
    header.setUint8(1, 0x48); // H
    header.setUint8(2, 0x52); // R
    header.setUint8(3, 0x4D); // M
    header.setUint8(4, 2);
    header.setInt32(8, width, Endian.little);
    header.setInt32(12, height, Endian.little);
    header.setInt64(16, capturedAt.millisecondsSinceEpoch, Endian.little);
    header.setInt32(24, photo?.length ?? 0, Endian.little);

    final out = Uint8List(
      headerV2Bytes + data.lengthInBytes + (photo?.length ?? 0),
    );
    out.setRange(0, headerV2Bytes, header.buffer.asUint8List());
    out.setRange(
      headerV2Bytes,
      headerV2Bytes + data.lengthInBytes,
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    if (photo != null) {
      out.setRange(headerV2Bytes + data.lengthInBytes, out.length, photo);
    }
    return out;
  }

  static bool _hasMagic(Uint8List b) =>
      b.length > 5 &&
      b[0] == 0x54 &&
      b[1] == 0x48 &&
      b[2] == 0x52 &&
      b[3] == 0x4D;

  static ThermalFrame? tryParse(Uint8List bytes) {
    if (!_hasMagic(bytes)) return null;
    final version = bytes[4];
    final headerBytes = version >= 2 ? headerV2Bytes : headerV1Bytes;
    if (bytes.length < headerBytes) return null;

    final bd = ByteData.sublistView(bytes);
    final width = bd.getInt32(8, Endian.little);
    final height = bd.getInt32(12, Endian.little);
    final ts = bd.getInt64(16, Endian.little);
    if (width <= 0 || height <= 0) return null;

    final pixelBytes = width * height * 4;
    final end = headerBytes + pixelBytes;
    if (bytes.length < end) return null;

    // Одно копирование прямо в выровненный буфер: смещение пикселей
    // в исходном массиве может быть не кратно 4.
    final floats = Float32List(width * height);
    floats.buffer.asUint8List().setRange(0, pixelBytes, bytes, headerBytes);
    return ThermalFrame(
      data: floats,
      width: width,
      height: height,
      capturedAt: DateTime.fromMillisecondsSinceEpoch(ts),
      source: 'vault',
    );
  }

  /// Достаёт снимок камеры из того же контейнера, если он там есть.
  static Uint8List? tryParsePhoto(Uint8List bytes) {
    if (!_hasMagic(bytes) || bytes[4] < 2 || bytes.length < headerV2Bytes) {
      return null;
    }
    final bd = ByteData.sublistView(bytes);
    final width = bd.getInt32(8, Endian.little);
    final height = bd.getInt32(12, Endian.little);
    final photoLength = bd.getInt32(24, Endian.little);
    if (photoLength <= 0) return null;

    final start = headerV2Bytes + width * height * 4;
    if (bytes.length < start + photoLength) return null;
    return bytes.sublist(start, start + photoLength);
  }
}
