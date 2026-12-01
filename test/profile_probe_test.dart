import 'package:flutter_test/flutter_test.dart';
import 'package:thermal_app/thermal/thermal_service.dart';

/// Диагностика: профиль ширины тёплой области по строкам демо-кадра.
void main() {
  test('профиль ширины тёплой области', () {
    final frame = ThermalService().demoFrame();
    final ambient = frame.medianTemp;
    final contrast = frame.maxTemp - ambient;
    final threshold = ambient + contrast * 0.45;

    // ignore: avoid_print
    print('фон ${ambient.toStringAsFixed(1)}, макс '
        '${frame.maxTemp.toStringAsFixed(1)}, порог '
        '${threshold.toStringAsFixed(1)}');

    final widths = <int>[];
    for (var y = 0; y < frame.height; y++) {
      var count = 0;
      for (var x = 0; x < frame.width; x++) {
        if (frame.at(x, y) >= threshold) count++;
      }
      widths.add(count);
    }
    for (var y = 0; y < frame.height; y += 4) {
      // ignore: avoid_print
      print('y=$y  ширина=${widths[y]}');
    }
    expect(widths, isNotEmpty);
  });
}
