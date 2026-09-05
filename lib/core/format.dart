import 'package:intl/intl.dart';

/// Форматирование дат, размеров и метрик в едином стиле.
class Fmt {
  static final DateFormat _dateTime = DateFormat('dd.MM.yyyy, HH:mm', 'ru');
  static final DateFormat _time = DateFormat('HH:mm', 'ru');
  static final DateFormat _dayMonth = DateFormat('d MMM', 'ru');

  static String dateTime(DateTime? d) => d == null ? '—' : _dateTime.format(d);
  static String time(DateTime d) => _time.format(d);
  static String dayMonth(DateTime d) => _dayMonth.format(d);

  static String percent(double v, {int digits = 1}) =>
      '${(v * 100).toStringAsFixed(digits)}%';

  static String temp(double v) => '${v.toStringAsFixed(1)} °C';

  static String bytes(int size) {
    if (size < 1024) return '$size Б';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} КБ';
    if (size < 1024 * 1024 * 1024) {
      return '${(size / (1024 * 1024)).toStringAsFixed(2)} МБ';
    }
    return '${(size / (1024 * 1024 * 1024)).toStringAsFixed(2)} ГБ';
  }

  static String relative(DateTime? d) {
    if (d == null) return 'никогда';
    final diff = DateTime.now().difference(d);
    if (diff.inSeconds < 60) return 'только что';
    if (diff.inMinutes < 60) return '${diff.inMinutes} ${plural(diff.inMinutes, 'минуту', 'минуты', 'минут')} назад';
    if (diff.inHours < 24) return '${diff.inHours} ${plural(diff.inHours, 'час', 'часа', 'часов')} назад';
    if (diff.inDays < 30) return '${diff.inDays} ${plural(diff.inDays, 'день', 'дня', 'дней')} назад';
    return dateTime(d);
  }

  static String duration(Duration d) {
    if (d.inHours > 0) return '${d.inHours} ч ${d.inMinutes % 60} мин';
    if (d.inMinutes > 0) return '${d.inMinutes} мин ${d.inSeconds % 60} с';
    return '${d.inSeconds} с';
  }

  static String plural(int n, String one, String few, String many) {
    final mod10 = n % 10;
    final mod100 = n % 100;
    if (mod10 == 1 && mod100 != 11) return one;
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return few;
    return many;
  }

  static String count(int n, String one, String few, String many) =>
      '$n ${plural(n, one, few, many)}';
}
