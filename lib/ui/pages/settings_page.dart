import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models/stats.dart';
import '../../thermal/recognition_service.dart';
import '../widgets/charts.dart';
import '../widgets/fusion_view.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';

/// Настройки и аналитика: входы, метрики модели, безопасность.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Настройки',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      color: AppColors.text,
                    ),
                  ),
                  Text(
                    'сессия открыта ${Fmt.relative(controller.sessionStarted)}',
                    style: const TextStyle(fontSize: 11.5, color: AppColors.textFaint),
                  ),
                  const SizedBox(height: 14),
                  _Segmented(
                    index: _tab,
                    labels: const ['Статистика', 'Модель', 'Защита'],
                    onChanged: (i) => setState(() => _tab = i),
                  ),
                ],
              ),
            ),
            Expanded(
              child: switch (_tab) {
                0 => _UsageTab(controller: controller),
                1 => _ModelTab(controller: controller),
                _ => _SecurityTab(controller: controller),
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Segmented extends StatelessWidget {
  const _Segmented({
    required this.index,
    required this.labels,
    required this.onChanged,
  });

  final int index;
  final List<String> labels;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.stroke),
      ),
      child: Row(
        children: List.generate(labels.length, (i) {
          final active = i == index;
          return Expanded(
            child: GestureDetector(
              onTap: () => onChanged(i),
              behavior: HitTestBehavior.opaque,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: BoxDecoration(
                  gradient: active ? AppColors.heat : null,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  labels[i],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? Colors.black87 : AppColors.textDim,
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

// --- Вкладка 1: входы и использование ---

class _UsageTab extends StatefulWidget {
  const _UsageTab({required this.controller});
  final VaultController controller;

  @override
  State<_UsageTab> createState() => _UsageTabState();
}

class _UsageTabState extends State<_UsageTab> {
  /// Считается один раз на открытие вкладки: обход каталога — операция
  /// с диском, повторять её на каждой перерисовке незачем.
  late final Future<int> _diskUsage = widget.controller.vault.diskUsage();

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final stats = controller.stats;
    final days = stats.loginsPerDay(14);
    final now = DateTime.now();
    final labels = List.generate(14, (i) {
      final d = now.subtract(Duration(days: 13 - i));
      return '${d.day}';
    });

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 120),
      children: [
        const SectionHeader('Входы в хранилище', icon: Icons.login),
        Row(
          children: [
            Expanded(
              child: MetricTile(
                label: 'Всего входов',
                value: '${stats.successfulLogins}',
                hint: 'попыток: ${stats.totalLogins}',
                icon: Icons.vpn_key_outlined,
                accent: AppColors.ember,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricTile(
                label: 'Успешность',
                value: Fmt.percent(stats.loginSuccessRate, digits: 0),
                hint: 'отказов: ${stats.failedLogins}',
                icon: Icons.verified_outlined,
                accent: AppColors.mint,
                progress: stats.loginSuccessRate,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: MetricTile(
                label: 'Распознано',
                value: '${stats.thermalLogins}',
                hint: 'отказов: ${stats.failedLogins}',
                icon: Icons.face_retouching_natural,
                accent: AppColors.cold,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricTile(
                label: 'Схожесть входа',
                value: stats.avgAcceptedScore == 0
                    ? '—'
                    : Fmt.percent(stats.avgAcceptedScore, digits: 0),
                icon: Icons.percent,
                accent: AppColors.mint,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricTile(
                label: 'Разблокировка',
                value: '${stats.avgUnlockMs.round()} мс',
                icon: Icons.timer_outlined,
                accent: AppColors.textDim,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Активность за 14 дней',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Pill('серия ${stats.activeStreak} дн.', color: AppColors.ember),
                ],
              ),
              const SizedBox(height: 14),
              ActivityBars(values: days, labels: labels),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Когда открывают хранилище',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text,
                ),
              ),
              const SizedBox(height: 14),
              HourStrip(values: stats.loginsByHour()),
            ],
          ),
        ),
        const SectionHeader('Последние события', icon: Icons.history),
        GlassCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Column(
            children: [
              _KeyValue('Текущий вход', Fmt.dateTime(stats.lastLogin)),
              _KeyValue('Предыдущий вход', Fmt.dateTime(stats.previousLogin)),
              _KeyValue('Хранилище создано', Fmt.dateTime(controller.vault.createdAt)),
              _KeyValue('Автоблокировок', '${stats.counters.autoLocks}'),
            ],
          ),
        ),
        const SectionHeader('Что внутри', icon: Icons.inventory_2_outlined),
        Row(
          children: [
            Expanded(
              child: MetricTile(
                label: 'Файлов',
                value: '${controller.files.count}',
                hint: Fmt.bytes(controller.files.totalSize),
                icon: Icons.folder_special_outlined,
                accent: AppColors.ember,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricTile(
                label: 'Заметок',
                value: '${controller.notes.count}',
                hint: '${controller.notes.totalWords} слов',
                icon: Icons.sticky_note_2_outlined,
                accent: AppColors.mint,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricTile(
                label: 'Снимков',
                value: '${stats.counters.captures}',
                hint: 'за всё время',
                icon: Icons.camera_outlined,
                accent: AppColors.hot,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        FutureBuilder<int>(
          future: _diskUsage,
          builder: (context, snapshot) => GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(
              children: [
                _KeyValue(
                  'Зашифровано на диске',
                  snapshot.hasData ? Fmt.bytes(snapshot.data!) : '…',
                ),
                _KeyValue('Открытий файлов', '${stats.counters.filesOpened}'),
                _KeyValue('Выгрузок копий', '${stats.counters.exports}'),
                _KeyValue('Создано заметок', '${stats.counters.notesCreated}'),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// --- Вкладка 2: модель распознавания ---

class _ModelTab extends StatefulWidget {
  const _ModelTab({required this.controller});
  final VaultController controller;

  @override
  State<_ModelTab> createState() => _ModelTabState();
}

class _ModelTabState extends State<_ModelTab> {
  late double _threshold = widget.controller.settings.matchThreshold;
  bool _busy = false;
  bool _testOk = false;
  String? _testMessage;

  /// Добавление эталона прямо из настроек: снимок делается тем же путём,
  /// что и вход, поэтому профиль пополняется сопоставимыми кадрами.
  Future<void> _addSample() async {
    final controller = widget.controller;
    setState(() {
      _busy = true;
      _testMessage = null;
    });
    try {
      final capture = await controller.captureFused();
      final signature = controller.recognizer.extract(capture.frame);
      if (signature.quality < 0.35) {
        setState(() {
          _busy = false;
          _testOk = false;
          _testMessage = 'Кадр не годится для эталона: качество '
              '${Fmt.percent(signature.quality, digits: 0)}.';
        });
        return;
      }
      await controller.bio.enroll(signature);
      setState(() {
        _busy = false;
        _testOk = true;
        _testMessage = 'Эталон добавлен, всего ${controller.bio.count}.';
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _testOk = false;
        _testMessage = 'Сенсор недоступен: $e';
      });
    }
  }

  /// Самопроверка: прогон кадра через модель без входа в хранилище.
  Future<void> _selfTest() async {
    final controller = widget.controller;
    setState(() {
      _busy = true;
      _testMessage = null;
    });
    try {
      final result = await controller.verifyThermal();
      setState(() {
        _busy = false;
        _testOk = result.accepted;
        _testMessage = result.accepted
            ? 'Узнан: схожесть ${Fmt.percent(result.score)} при пороге '
                '${Fmt.percent(result.threshold, digits: 0)}, ${result.latencyMs} мс.'
            : 'Не узнан: схожесть ${Fmt.percent(result.score)} ниже порога '
                '${Fmt.percent(result.threshold, digits: 0)}.';
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _testOk = false;
        _testMessage = 'Сенсор недоступен: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final metrics = controller.stats.metrics(
      threshold: controller.settings.matchThreshold,
      templateCount: controller.bio.count,
    );
    final events = controller.stats.recognitions.reversed.take(8).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 120),
      children: [
        const SectionHeader('Качество распознавания', icon: Icons.psychology_outlined),
        GlassCard(
          child: Row(
            children: [
              RingGauge(
                value: metrics.accuracy,
                caption: metrics.labeled == 0
                    ? '—'
                    : Fmt.percent(metrics.accuracy, digits: 0),
                label: 'accuracy',
                color: AppColors.mint,
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _KeyValue('Попыток', '${metrics.total}'),
                    _KeyValue('Размечено', '${metrics.labeled}'),
                    _KeyValue('Шаблонов', '${metrics.templateCount} / '
                        '${RecognitionService.maxTemplates}'),
                    _KeyValue('Вектор', '${RecognitionService.vectorDim} признаков'),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: MetricTile(
                label: 'FAR',
                value: metrics.labeled == 0 ? '—' : Fmt.percent(metrics.far),
                hint: 'чужой принят',
                icon: Icons.report_gmailerrorred_outlined,
                accent: AppColors.danger,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricTile(
                label: 'FRR',
                value: metrics.labeled == 0 ? '—' : Fmt.percent(metrics.frr),
                hint: 'свой отклонён',
                icon: Icons.block_outlined,
                accent: AppColors.cold,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricTile(
                label: 'EER',
                value: metrics.roc.isEmpty ? '—' : Fmt.percent(metrics.eer),
                hint: metrics.roc.isEmpty
                    ? 'мало данных'
                    : 'порог ${Fmt.percent(metrics.eerThreshold, digits: 0)}',
                icon: Icons.balance,
                accent: AppColors.amber,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: MetricTile(
                label: 'Precision',
                value: metrics.labeled == 0 ? '—' : metrics.precision.toStringAsFixed(3),
                icon: Icons.center_focus_strong_outlined,
                accent: AppColors.mint,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricTile(
                label: 'Recall',
                value: metrics.labeled == 0 ? '—' : metrics.recall.toStringAsFixed(3),
                icon: Icons.repeat,
                accent: AppColors.ember,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricTile(
                label: 'F1',
                value: metrics.labeled == 0 ? '—' : metrics.f1.toStringAsFixed(3),
                icon: Icons.functions,
                accent: AppColors.amber,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: MetricTile(
                label: 'Задержка, среднее',
                value: '${metrics.meanLatency.toStringAsFixed(1)} мс',
                hint: 'p95: ${metrics.p95Latency.toStringAsFixed(0)} мс',
                icon: Icons.speed,
                accent: AppColors.cold,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricTile(
                label: 'Разделимость d′',
                value: metrics.separation == 0
                    ? '—'
                    : metrics.separation.toStringAsFixed(2),
                hint: 'свои ${_fmtScore(metrics.meanGenuine)} · '
                    'чужие ${_fmtScore(metrics.meanImpostor)}',
                icon: Icons.compare_arrows,
                accent: AppColors.mint,
              ),
            ),
          ],
        ),
        const SectionHeader('Матрица ошибок', icon: Icons.grid_view),
        ConfusionMatrix(
          tp: metrics.truePositive,
          fp: metrics.falsePositive,
          fn: metrics.falseNegative,
          tn: metrics.trueNegative,
        ),
        const SectionHeader('Распределение схожести', icon: Icons.stacked_bar_chart),
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ScoreDistribution(
                genuine: metrics.genuineScores,
                impostor: metrics.impostorScores,
                threshold: controller.settings.matchThreshold,
              ),
              const SizedBox(height: 12),
              const ChartLegend(items: [
                ('свои', AppColors.mint),
                ('чужие', AppColors.danger),
                ('порог', AppColors.amber),
              ]),
            ],
          ),
        ),
        if (metrics.roc.isNotEmpty) ...[
          const SectionHeader('Ошибки в зависимости от порога',
              icon: Icons.show_chart),
          GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ErrorCurves(
                  thresholds: metrics.roc.map((p) => p.threshold).toList(),
                  far: metrics.roc.map((p) => p.far).toList(),
                  frr: metrics.roc.map((p) => p.frr).toList(),
                  current: controller.settings.matchThreshold,
                ),
                const SizedBox(height: 12),
                const ChartLegend(items: [
                  ('FAR — чужие приняты', AppColors.danger),
                  ('FRR — свои отклонены', AppColors.cold),
                ]),
              ],
            ),
          ),
        ],
        const SectionHeader('Порог принятия решения', icon: Icons.tune),
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Минимальная схожесть',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, color: AppColors.textDim),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    Fmt.percent(_threshold),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.amber,
                    ),
                  ),
                ],
              ),
              Slider(
                value: _threshold,
                min: 0.80,
                max: 0.995,
                divisions: 39,
                onChanged: (v) => setState(() => _threshold = v),
                onChangeEnd: (v) {
                  controller.settings.matchThreshold =
                      double.parse(v.toStringAsFixed(3));
                  controller.saveSettings();
                },
              ),
              const Text(
                'Выше порог — строже проверка: меньше ложных принятий (FAR), '
                'но больше отказов своему (FRR).',
                style: TextStyle(fontSize: 11.5, color: AppColors.textFaint, height: 1.4),
              ),
              if (metrics.roc.isNotEmpty) ...[
                const SizedBox(height: 14),
                OutlineButton(
                  label: 'Выставить порог по EER '
                      '(${Fmt.percent(metrics.eerThreshold, digits: 0)})',
                  icon: Icons.auto_fix_high,
                  color: AppColors.amber,
                  onPressed: () {
                    setState(() => _threshold = metrics.eerThreshold);
                    controller.settings.matchThreshold =
                        double.parse(metrics.eerThreshold.toStringAsFixed(3));
                    controller.saveSettings();
                  },
                ),
              ],
            ],
          ),
        ),
        const SectionHeader('Профиль владельца', icon: Icons.fingerprint),
        GlassCard(
          child: Column(
            children: [
              _KeyValue('Эталонов в профиле', '${controller.bio.count}'),
              _KeyValue('Последний снят', Fmt.relative(controller.bio.lastEnrolled)),
              _KeyValue(
                'Опорная температура сцены',
                controller.bio.isEnrolled
                    ? Fmt.temp(controller.bio.referenceAmbient)
                    : '—',
              ),
              const SizedBox(height: 12),
              OutlineButton(
                label: _busy ? 'Снимаем…' : 'Добавить эталон',
                icon: Icons.add_a_photo_outlined,
                color: AppColors.cold,
                onPressed: _busy ? null : _addSample,
              ),
              const SizedBox(height: 10),
              OutlineButton(
                label: _busy ? 'Проверяем…' : 'Проверить распознавание',
                icon: Icons.fact_check_outlined,
                onPressed: _busy ? null : _selfTest,
              ),
              if (_testMessage != null) ...[
                const SizedBox(height: 12),
                Text(
                  _testMessage!,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.4,
                    color: _testOk ? AppColors.mint : AppColors.amber,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              const Text(
                'Профиль пополняется автоматически при уверенном совпадении: '
                'модель подстраивается под изменения температуры и ракурса. '
                'Пароля нет, поэтому последний эталон удалить нельзя — иначе '
                'в хранилище будет не войти.',
                style: TextStyle(
                    fontSize: 11.5, color: AppColors.textFaint, height: 1.4),
              ),
            ],
          ),
        ),
        const SectionHeader('Эталоны', icon: Icons.photo_library_outlined),
        ...List.generate(controller.bio.templates.length, (i) {
          final template = controller.bio.templates[i];
          final canDelete = controller.bio.count > 1;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: GlassCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.fingerprint, size: 18, color: AppColors.cold),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Эталон ${i + 1}',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.text,
                          ),
                        ),
                        Text(
                          '${Fmt.dateTime(template.createdAt)} · фон '
                          '${Fmt.temp(template.ambient)}',
                          style: const TextStyle(
                              fontSize: 10.5, color: AppColors.textFaint),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: canDelete
                        ? 'Удалить эталон'
                        : 'Последний эталон удалить нельзя',
                    onPressed: canDelete
                        ? () async {
                            await controller.bio.remove(template.id);
                            if (context.mounted) setState(() {});
                          }
                        : null,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    color: AppColors.textFaint,
                  ),
                ],
              ),
            ),
          );
        }),
        const SectionHeader('Журнал распознаваний', icon: Icons.receipt_long),
        if (events.isEmpty)
          const GlassCard(
            child: Text(
              'Пока ни одной попытки. Включите проверку по термограмме '
              'в разделе «Защита» — метрики начнут накапливаться.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textFaint, height: 1.45),
            ),
          )
        else
          ...events.map((e) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _RecognitionRow(
                  event: e,
                  onMarkImpostor: () async {
                    final index = controller.stats.recognitions.indexOf(e);
                    await controller.stats.markAsImpostor(index);
                    if (context.mounted) setState(() {});
                  },
                ),
              )),
      ],
    );
  }

  static String _fmtScore(double v) =>
      v == 0 ? '—' : '${(v * 100).toStringAsFixed(1)}%';
}

class _RecognitionRow extends StatelessWidget {
  const _RecognitionRow({required this.event, required this.onMarkImpostor});

  final RecognitionEvent event;
  final VoidCallback onMarkImpostor;

  @override
  Widget build(BuildContext context) {
    final color = event.accepted ? AppColors.mint : AppColors.danger;
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Icon(
            event.accepted ? Icons.check_circle_outline : Icons.cancel_outlined,
            size: 19,
            color: color,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      Fmt.percent(event.score),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'порог ${Fmt.percent(event.threshold, digits: 0)}',
                      style: const TextStyle(fontSize: 11, color: AppColors.textFaint),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${Fmt.dateTime(event.timestamp)} · '
                  'качество ${Fmt.percent(event.quality, digits: 0)} · '
                  '${event.latencyMs} мс · '
                  '${_labelName(event.label)}',
                  style: const TextStyle(fontSize: 10.5, color: AppColors.textFaint),
                ),
              ],
            ),
          ),
          if (event.accepted && event.label != RecognitionLabel.impostor)
            IconButton(
              tooltip: 'Отметить как чужого',
              onPressed: onMarkImpostor,
              icon: const Icon(Icons.flag_outlined, size: 17),
              color: AppColors.textFaint,
            ),
        ],
      ),
    );
  }

  static String _labelName(RecognitionLabel label) => switch (label) {
        RecognitionLabel.genuine => 'свой',
        RecognitionLabel.impostor => 'чужой',
        RecognitionLabel.unknown => 'не размечено',
      };
}

// --- Вкладка 3: защита ---

class _SecurityTab extends StatefulWidget {
  const _SecurityTab({required this.controller});
  final VaultController controller;

  @override
  State<_SecurityTab> createState() => _SecurityTabState();
}

class _SecurityTabState extends State<_SecurityTab> {
  static const _lockOptions = <int, String>{
    0: 'сразу',
    30: '30 секунд',
    120: '2 минуты',
    300: '5 минут',
    900: '15 минут',
  };

  Future<void> _wipe() async {
    final controller = widget.controller;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Стереть хранилище?'),
        content: const Text(
          'Будут безвозвратно удалены все файлы, заметки, статистика, '
          'тепловой профиль и ключевой материал. Восстановления нет — '
          'пароля, которым можно было бы открыть копию, не существует.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Стереть всё',
                style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await controller.wipeEverything();
    }
  }

  Future<void> _resetStats() async {
    final controller = widget.controller;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Сбросить статистику?'),
        content: const Text(
          'Журналы входов и распознаваний будут очищены. '
          'Файлы, заметки и профиль останутся на месте.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Сбросить',
                style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await controller.stats.reset();
      if (mounted) setState(() {});
    }
  }

  Future<void> _toggleCamera(bool value) async {
    final controller = widget.controller;
    controller.settings.cameraEnabled = value;
    await controller.saveSettings();
    if (value) {
      await controller.startCamera();
    } else {
      await controller.stopCamera();
    }
    if (mounted) setState(() {});
  }

  Future<void> _switchLens(bool front) async {
    final controller = widget.controller;
    controller.settings.frontCamera = front;
    await controller.saveSettings();
    await controller.startCamera();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final settings = controller.settings;

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 120),
      children: [
        const SectionHeader('Вход', icon: Icons.lock_outline),
        GlassCard(
          accent: AppColors.cold,
          highlighted: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.face_retouching_natural,
                      size: 18, color: AppColors.cold),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Только термограмма',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text,
                      ),
                    ),
                  ),
                  Pill('${controller.bio.count} эталонов', color: AppColors.cold),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Пароля в приложении нет. Ключ шифрования заворачивает само '
                'устройство, а отдать его приложению разрешает только '
                'распознавание владельца по тепловому кадру.',
                style: TextStyle(
                    fontSize: 12.5, color: AppColors.textDim, height: 1.45),
              ),
              const SizedBox(height: 14),
              _KeyValue('Защита ключа', controller.vault.protectionDescription),
              _KeyValue('Неудачных подряд',
                  '${controller.vault.lockout.failedAttempts}'),
              _KeyValue(
                'Пауза после серии ошибок',
                'от 15 секунд до 15 минут',
              ),
            ],
          ),
        ),
        const SectionHeader('Автоблокировка', icon: Icons.timer_outlined),
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _KeyValue(
                'Закрывать при уходе в фон',
                _lockOptions[settings.autoLockSeconds] ??
                    '${settings.autoLockSeconds} с',
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _lockOptions.entries
                    .map((e) => GestureDetector(
                          onTap: () {
                            settings.autoLockSeconds = e.key;
                            controller.saveSettings();
                            setState(() {});
                          },
                          child: Pill(
                            e.value,
                            color: settings.autoLockSeconds == e.key
                                ? AppColors.ember
                                : AppColors.textFaint,
                          ),
                        ))
                    .toList(),
              ),
            ],
          ),
        ),
        const SectionHeader('Камера и совмещение', icon: Icons.camera_outlined),
        GlassCard(
          child: Column(
            children: [
              _SwitchRow(
                title: 'Совмещать с камерой',
                subtitle: controller.camera.isReady
                    ? 'Видоискатель помогает навестись, снимок ложится под термограмму'
                    : (controller.camera.lastError ?? 'Камера не запущена'),
                value: settings.cameraEnabled,
                onChanged: _toggleCamera,
              ),
              const Divider(height: 22),
              _SwitchRow(
                title: 'Фронтальная камера',
                subtitle: 'Тепловой модуль стоит сзади — по умолчанию тыловая',
                value: settings.frontCamera,
                onChanged: settings.cameraEnabled ? _switchLens : null,
              ),
              const Divider(height: 18),
              FusionControls(
                opacity: settings.fusionOpacity,
                zoom: settings.thermalZoom,
                onOpacity: (v) => setState(() => settings.fusionOpacity = v),
                onZoom: (v) => setState(() => settings.thermalZoom = v),
                onCommit: controller.saveSettings,
              ),
              const Text(
                'Поля зрения объективов не совпадают: масштаб подбирается '
                'один раз под конкретное устройство.',
                style: TextStyle(
                    fontSize: 11.5, color: AppColors.textFaint, height: 1.4),
              ),
            ],
          ),
        ),
        const SectionHeader('Изображение', icon: Icons.image_outlined),
        GlassCard(
          child: Column(
            children: [
              _SwitchRow(
                title: 'Сглаживание кадра',
                subtitle: 'Билинейная интерполяция при отрисовке',
                value: settings.smoothing,
                onChanged: (v) {
                  settings.smoothing = v;
                  controller.saveSettings();
                },
              ),
              const Divider(height: 22),
              _SwitchRow(
                title: 'Сетка кадра',
                subtitle: 'Разметка 3×3 поверх термограммы',
                value: settings.showGrid,
                onChanged: (v) {
                  settings.showGrid = v;
                  controller.saveSettings();
                },
              ),
              const Divider(height: 22),
              _SwitchRow(
                title: 'Демо-источник кадров',
                subtitle: 'Синтетические термограммы, когда сенсор недоступен. '
                    'Профиль, снятый в демо-режиме, работает только в нём',
                value: settings.demoMode,
                onChanged: (v) {
                  settings.demoMode = v;
                  controller.saveSettings();
                },
              ),
            ],
          ),
        ),
        const SectionHeader('Криптография', icon: Icons.shield_outlined),
        GlassCard(
          child: Column(
            children: [
              _KeyValue('Шифр контейнеров', 'AES-256-GCM'),
              _KeyValue('Ключ данных', '256 бит, случайный'),
              _KeyValue('Обёртка ключа', controller.vault.protectionDescription),
              _KeyValue('Ключ в памяти',
                  controller.isUnlocked ? 'да, только сессия' : 'нет'),
              _KeyValue('Проверка целостности', 'GCM-тег 128 бит'),
              const SizedBox(height: 12),
              const Text(
                'Заметки, метаданные файлов, их содержимое, статистика и '
                'тепловые эталоны лежат в отдельных контейнерах, зашифрованных '
                'одним ключом данных. Сам ключ приложение не хранит: его '
                'разворачивает устройство, и только при разблокированном экране.',
                style: TextStyle(
                    fontSize: 11.5, color: AppColors.textFaint, height: 1.45),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        OutlineButton(
          label: 'Заблокировать сейчас',
          icon: Icons.lock_clock,
          color: AppColors.cold,
          onPressed: () => controller.lock(),
        ),
        const SectionHeader('Опасная зона', icon: Icons.warning_amber_rounded),
        OutlineButton(
          label: 'Сбросить статистику',
          icon: Icons.restart_alt,
          color: AppColors.amber,
          onPressed: _resetStats,
        ),
        const SizedBox(height: 10),
        OutlineButton(
          label: 'Стереть хранилище полностью',
          icon: Icons.delete_forever_outlined,
          color: AppColors.danger,
          onPressed: _wipe,
        ),
        const SizedBox(height: 22),
        Center(
          child: Text(
            'Thermal Vault · FLIR Lepton 3.5 · '
            '${RecognitionService.vectorDim} признаков модели',
            style: const TextStyle(fontSize: 11, color: AppColors.textFaint),
          ),
        ),
      ],
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 2,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textFaint,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Switch(value: value, onChanged: onChanged),
      ],
    );
  }
}

class _KeyValue extends StatelessWidget {
  const _KeyValue(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: AppColors.textDim),
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
