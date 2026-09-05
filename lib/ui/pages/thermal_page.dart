import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../core/thermal_palette.dart';
import '../../thermal/thermal_frame.dart';
import '../widgets/charts.dart';
import '../widgets/fusion_view.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';
import '../widgets/thermal_view.dart';

/// Основной экран: захват кадра с FLIR Lepton, просмотр и сохранение.
class ThermalPage extends StatefulWidget {
  const ThermalPage({super.key});

  @override
  State<ThermalPage> createState() => _ThermalPageState();
}

class _ThermalPageState extends State<ThermalPage> {
  bool _busy = false;
  String? _error;
  bool _savedCurrent = false;

  @override
  void initState() {
    super.initState();
    // Видоискатель нужен сразу: снимок камеры делается синхронно с тепловым.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => context.read<VaultController>().startCamera());
  }

  Future<void> _capture() async {
    final controller = context.read<VaultController>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await controller.captureAndRemember();
      if (mounted) {
        setState(() {
          _busy = false;
          _savedCurrent = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  Future<void> _save(ThermalFrame frame) async {
    final controller = context.read<VaultController>();
    final messenger = ScaffoldMessenger.of(context);
    final file = await controller.saveFrameToVault(
      frame,
      photo: controller.lastPhoto,
    );
    if (!mounted) return;
    setState(() => _savedCurrent = true);
    messenger.showSnackBar(
      SnackBar(content: Text('Зашифровано и сохранено: ${file.name}')),
    );
  }

  Future<void> _enroll(ThermalFrame frame) async {
    final controller = context.read<VaultController>();
    final messenger = ScaffoldMessenger.of(context);
    final signature = controller.recognizer.extract(frame);
    if (signature.quality < 0.3) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Кадр слабо подходит для профиля (качество '
            '${Fmt.percent(signature.quality, digits: 0)}). Подойдите ближе '
            'и уберите горячие предметы из кадра.',
          ),
        ),
      );
      return;
    }
    await controller.enrollFrame(frame);
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Шаблон добавлен в профиль (всего ${controller.bio.count})',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final frame = controller.lastFrame;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 120),
          children: [
            _Header(controller: controller),
            const SizedBox(height: 18),
            GlassCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  FusionView(
                    frame: frame,
                    photo: controller.lastPhoto,
                    preview: frame == null ? controller.camera.controller : null,
                    opacity: controller.settings.fusionOpacity,
                    zoom: controller.settings.thermalZoom,
                    paletteIndex: controller.settings.paletteIndex,
                    smoothing: controller.settings.smoothing,
                    showGrid: controller.settings.showGrid,
                    placeholder: _EmptyPreview(busy: _busy),
                  ),
                  const SizedBox(height: 14),
                  ThermalScaleBar(
                    minTemp: frame?.minTemp ?? 20,
                    maxTemp: frame?.maxTemp ?? 40,
                    paletteIndex: controller.settings.paletteIndex,
                  ),
                  if (frame != null && controller.lastPhoto != null) ...[
                    const SizedBox(height: 10),
                    const Divider(),
                    const SizedBox(height: 4),
                    FusionControls(
                      opacity: controller.settings.fusionOpacity,
                      zoom: controller.settings.thermalZoom,
                      onOpacity: (v) => setState(
                          () => controller.settings.fusionOpacity = v),
                      onZoom: (v) =>
                          setState(() => controller.settings.thermalZoom = v),
                      onCommit: controller.saveSettings,
                    ),
                  ],
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              _ErrorCard(message: _error!),
            ],
            const SizedBox(height: 16),
            GradientButton(
              label: frame == null ? 'Сделать тепловой снимок' : 'Новый снимок',
              icon: Icons.camera_alt_outlined,
              loading: _busy,
              onPressed: _busy ? null : _capture,
            ),
            if (frame != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlineButton(
                      label: _savedCurrent ? 'Сохранено' : 'В хранилище',
                      icon: _savedCurrent
                          ? Icons.check_rounded
                          : Icons.lock_outline,
                      color: _savedCurrent ? AppColors.mint : AppColors.textDim,
                      onPressed: _savedCurrent ? null : () => _save(frame),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlineButton(
                      label: 'В профиль',
                      icon: Icons.person_add_alt,
                      color: AppColors.cold,
                      onPressed: () => _enroll(frame),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const SectionHeader('Параметры кадра', icon: Icons.analytics_outlined),
              _FrameStats(frame: frame),
            ],
            const SectionHeader('Палитра', icon: Icons.gradient),
            _PaletteRow(controller: controller),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.controller});
  final VaultController controller;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            gradient: AppColors.heat,
            borderRadius: BorderRadius.circular(13),
          ),
          child: const Icon(Icons.thermostat, size: 22, color: Colors.black87),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Термограф',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                  color: AppColors.text,
                ),
              ),
              Text(
                'FLIR Lepton 3.5 · '
                '${controller.settings.demoMode ? 'демо-источник' : 'сенсор'}'
                '${controller.camera.isReady ? ' + камера' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: AppColors.textFaint),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Заблокировать',
          onPressed: () => controller.lock(),
          icon: const Icon(Icons.lock_outline, color: AppColors.textDim),
          style: IconButton.styleFrom(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: AppColors.stroke),
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyPreview extends StatelessWidget {
  const _EmptyPreview({required this.busy});
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(color: AppColors.bgAlt),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              busy ? Icons.sensors : Icons.blur_on,
              size: 46,
              color: busy ? AppColors.ember : AppColors.textFaint,
            ),
            const SizedBox(height: 12),
            Text(
              busy ? 'Опрос сенсора…' : 'Кадр ещё не снят',
              style: const TextStyle(fontSize: 13.5, color: AppColors.textDim),
            ),
            const SizedBox(height: 4),
            const Text(
              'FLIR SDK возвращает 640×480 значений температуры',
              style: TextStyle(fontSize: 11.5, color: AppColors.textFaint),
            ),
          ],
        ),
      ),
    );
  }
}

class _FrameStats extends StatelessWidget {
  const _FrameStats({required this.frame});
  final ThermalFrame frame;

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.12,
      children: [
        MetricTile(
          label: 'Минимум',
          value: Fmt.temp(frame.minTemp),
          icon: Icons.ac_unit,
          accent: AppColors.cold,
        ),
        MetricTile(
          label: 'Среднее',
          value: Fmt.temp(frame.avgTemp),
          icon: Icons.horizontal_rule,
          accent: AppColors.mint,
        ),
        MetricTile(
          label: 'Максимум',
          value: Fmt.temp(frame.maxTemp),
          icon: Icons.local_fire_department_outlined,
          accent: AppColors.hot,
        ),
        MetricTile(
          label: 'Разрешение',
          value: '${frame.width}×${frame.height}',
          icon: Icons.grid_on,
          accent: AppColors.amber,
        ),
        MetricTile(
          label: 'Разброс',
          value: Fmt.temp(frame.maxTemp - frame.minTemp),
          icon: Icons.stacked_line_chart,
          accent: AppColors.ember,
        ),
        MetricTile(
          label: 'СКО',
          value: frame.stdDev.toStringAsFixed(2),
          icon: Icons.show_chart,
          accent: AppColors.textDim,
        ),
      ],
    );
  }
}

class _PaletteRow extends StatelessWidget {
  const _PaletteRow({required this.controller});
  final VaultController controller;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 62,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: ThermalPalette.all.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final palette = ThermalPalette.all[i];
          final active = controller.settings.paletteIndex == i;
          return GestureDetector(
            onTap: () {
              controller.settings.paletteIndex = i;
              controller.saveSettings();
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 108,
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(15),
                border: Border.all(
                  color: active ? AppColors.amber : AppColors.stroke,
                  width: active ? 1.4 : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 16,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: palette.stops),
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    palette.name,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? AppColors.text : AppColors.textDim,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.danger.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.sensors_off, size: 18, color: AppColors.danger),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Сенсор недоступен',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.danger,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  message,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textDim,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
