import 'package:flutter/foundation.dart';

/// Централизованное логирование основных этапов работы приложения.
/// Позволяет отслеживать жизненный цикл, проверки блокировки, аутентификацию
/// и операции с данными без избыточного шума.
class AppLogger {
  static void step(String module, String action, [String? details]) {
    final now = DateTime.now().toIso8601String().substring(11, 19);
    final detailStr = details != null && details.isNotEmpty ? ' -> $details' : '';
    debugPrint('🔷 [$now] [ШАГ] [$module] $action$detailStr');
  }

  static void success(String module, String action, [String? details]) {
    final now = DateTime.now().toIso8601String().substring(11, 19);
    final detailStr = details != null && details.isNotEmpty ? ' -> $details' : '';
    debugPrint('✅ [$now] [УСПЕХ] [$module] $action$detailStr');
  }

  static void warn(String module, String action, [String? details]) {
    final now = DateTime.now().toIso8601String().substring(11, 19);
    final detailStr = details != null && details.isNotEmpty ? ' -> $details' : '';
    debugPrint('⚠️ [$now] [ВНИМАНИЕ] [$module] $action$detailStr');
  }

  static void err(String module, String action, dynamic error) {
    final now = DateTime.now().toIso8601String().substring(11, 19);
    debugPrint('❌ [$now] [ОШИБКА] [$module] $action: $error');
  }
}
