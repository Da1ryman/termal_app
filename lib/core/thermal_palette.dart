import 'dart:typed_data';
import 'dart:ui';

/// Тепловая палитра: набор опорных цветов, между которыми
/// интерполируется нормализованная температура 0..1.
class ThermalPalette {
  const ThermalPalette(this.name, this.stops);

  final String name;
  final List<Color> stops;

  Color sample(double t) {
    final v = t.isNaN ? 0.0 : t.clamp(0.0, 1.0);
    if (stops.length == 1) return stops.first;
    final pos = v * (stops.length - 1);
    final i = pos.floor().clamp(0, stops.length - 2);
    final f = pos - i;
    return Color.lerp(stops[i], stops[i + 1], f)!;
  }

  /// Предрасчитанная таблица цветов — быстрее, чем lerp на каждый пиксель.
  List<int> lut([int size = 256]) => List<int>.generate(size, (i) {
        final c = sample(i / (size - 1));
        // ARGB -> ABGR для ui.decodeImageFromPixels (rgba8888).
        return (0xFF << 24) |
            ((c.b * 255).round() << 16) |
            ((c.g * 255).round() << 8) |
            (c.r * 255).round();
      });

  static final Map<String, Uint32List> _luts = {};

  /// Таблица на 256 цветов — строится один раз на палитру.
  Uint32List get lut256 => _luts[name] ??= Uint32List.fromList(lut());

  /// Первые [count] температур -> пиксели rgba8888 для
  /// `ui.decodeImageFromPixels`.
  Uint32List colorize(Float32List data, int count, double minTemp, double span) {
    final table = lut256;
    final pixels = Uint32List(count);
    final n = count < data.length ? count : data.length;
    final scale = 255 / span;
    for (var i = 0; i < n; i++) {
      final v = (data[i] - minTemp) * scale;
      // То же, что round(clamp(norm, 0, 1) * 255), без вызовов на пиксель.
      final idx = v.isNaN || v <= 0 ? 0 : (v >= 255 ? 255 : (v + 0.5).toInt());
      pixels[i] = table[idx];
    }
    return pixels;
  }

  static const List<ThermalPalette> all = [
    ThermalPalette('Ironbow', [
      Color(0xFF000010),
      Color(0xFF32006E),
      Color(0xFF9C1B6B),
      Color(0xFFE8452F),
      Color(0xFFFFA000),
      Color(0xFFFFE97F),
      Color(0xFFFFFFFF),
    ]),
    ThermalPalette('Arctic', [
      Color(0xFF00131F),
      Color(0xFF00456B),
      Color(0xFF0089C4),
      Color(0xFF48D0F5),
      Color(0xFFC9F6FF),
      Color(0xFFFFFFFF),
    ]),
    ThermalPalette('Rainbow', [
      Color(0xFF000030),
      Color(0xFF0038FF),
      Color(0xFF00D2C6),
      Color(0xFF5BD500),
      Color(0xFFFFE600),
      Color(0xFFFF5A00),
      Color(0xFFFF0033),
    ]),
    ThermalPalette('Grayscale', [
      Color(0xFF000000),
      Color(0xFF7A7A7A),
      Color(0xFFFFFFFF),
    ]),
    ThermalPalette('Lava', [
      Color(0xFF0A0000),
      Color(0xFF5C0000),
      Color(0xFFB81D0E),
      Color(0xFFFF7A00),
      Color(0xFFFFD166),
      Color(0xFFFFFFFF),
    ]),
  ];

  static ThermalPalette byIndex(int index) =>
      all[index.clamp(0, all.length - 1)];
}
