import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../thermal/thermal_service.dart';

/// Индикатор связи с тепловизором: на каком шаге сейчас соединение
/// и идут ли кадры. Показывается там, где есть видоискатель.
class ThermalLinkBadge extends StatelessWidget {
  const ThermalLinkBadge({
    super.key,
    required this.status,
    this.demoMode = false,
  });

  final ThermalLinkStatus status;

  /// В демо-режиме сенсор не опрашивается — честно об этом пишем.
  final bool demoMode;

  Color get _color {
    if (demoMode) return AppColors.amber;
    switch (status.stage) {
      case ThermalLinkStage.live:
        return AppColors.mint;
      case ThermalLinkStage.error:
        return AppColors.danger;
      case ThermalLinkStage.idle:
        return AppColors.textFaint;
      default:
        return AppColors.cold;
    }
  }

  String get _label => demoMode ? 'Демо-источник кадров' : status.label;

  @override
  Widget build(BuildContext context) {
    final color = _color;
    final busy = !demoMode && status.isBusy;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.32)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 12,
            height: 12,
            child: busy
                ? CircularProgressIndicator(strokeWidth: 1.6, color: color)
                : _Dot(color: color),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              _label,
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(color: color.withValues(alpha: 0.55), blurRadius: 7),
          ],
        ),
      ),
    );
  }
}
