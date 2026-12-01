import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models/stats.dart';
import '../../vision/face_identity_service.dart';
import '../widgets/auth_viewfinder.dart';
import '../widgets/experiment_card.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';
import 'face_sample_page.dart';
import 'new_experiment_page.dart';

/// Страница опыта: попытки против эталонов этого опыта, серия и выгрузка.
///
/// Попытка проходит те же два этапа, что и вход (живость по тепловизору,
/// затем лицо по обычной камере), и пишется в статистику опыта, но хранилище
/// остаётся открытым — попытки можно делать сколько нужно, подряд.
class ExperimentPage extends StatefulWidget {
  const ExperimentPage({super.key, required this.number});

  final int number;

  @override
  State<ExperimentPage> createState() => _ExperimentPageState();
}

class _ExperimentPageState extends State<ExperimentPage> {
  /// Ссылка берётся заранее: в dispose() обращаться к предкам уже нельзя.
  late final VaultController _controller;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _controller = context.read<VaultController>();
    // Тепловизор держим подключённым заранее: живость проверяется первой.
    WidgetsBinding.instance.addPostFrameCallback((_) => _controller.startPreview());
  }

  @override
  void dispose() {
    _controller.stopPreview();
    super.dispose();
  }

  Future<void> _attempt() async {
    setState(() => _busy = true);
    await _controller.experimentAttempt(widget.number);
    if (mounted) setState(() => _busy = false);
  }

  /// Ещё один эталон участника — снимок обычной камерой.
  Future<void> _addTemplate() async {
    final probe = await Navigator.of(context).push<FaceProbe>(MaterialPageRoute(
      builder: (_) => FaceSamplePage(
        title: 'Эталон для опыта № ${widget.number}',
        action: 'Снять эталон',
      ),
    ));
    if (probe == null || !mounted) return;
    await _controller.addExperimentTemplate(widget.number, probe);
  }

  Future<void> _clearTemplates() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Очистить эталоны опыта?'),
        content: Text(
          'Эталоны опыта № ${widget.number} будут удалены, и следующие попытки '
          'пойдут по профилю владельца, пока вы не добавите новые. Попытки, '
          'уже записанные в статистику, останутся.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Очистить', style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
    if (confirm == true) await _controller.clearExperimentTemplates(widget.number);
  }

  void _newExperiment() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const NewExperimentPage()),
    );
  }

  String _buttonLabel(AuthStage stage) {
    if (!_busy) return 'Сделать попытку';
    return switch (stage) {
      AuthStage.identifying => 'Идентификация…',
      AuthStage.dual => 'Проверяем живость и лицо…',
      AuthStage.liveness => 'Проверка живости…',
      AuthStage.idle => 'Сохраняем…',
    };
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final experiment = controller.experimentByNumber(widget.number);
    final attempts =
        controller.stats.attemptsFor(widget.number).reversed.take(20).toList();
    final last = controller.lastExperimentResult;

    return Scaffold(
      appBar: AppBar(
        title: Text(experiment?.title ?? 'Опыт № ${widget.number}'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
          children: [
            GlassCard(
              padding: const EdgeInsets.all(12),
              child: AuthViewfinder(controller: controller),
            ),
            const SizedBox(height: 12),
            AuthStatusRow(controller: controller),
            const SizedBox(height: 16),
            GradientButton(
              label: _buttonLabel(controller.authStage),
              icon: Icons.science_outlined,
              loading: _busy,
              onPressed: _busy ? null : _attempt,
            ),
            if (last != null && last.record.experiment == widget.number) ...[
              const SizedBox(height: 14),
              _ResultCard(record: last.record),
            ],
            const SectionHeader('Эталоны опыта', icon: Icons.face_retouching_natural),
            _TemplatesCard(
              controller: controller,
              experiment: widget.number,
              onAdd: _busy ? null : _addTemplate,
              onClear: _busy ? null : _clearTemplates,
            ),
            const SectionHeader('Серия', icon: Icons.tune),
            ExperimentCard(controller: controller, experiment: widget.number),
            const SizedBox(height: 10),
            OutlineButton(
              label: 'Начать новый опыт',
              icon: Icons.add,
              onPressed: _busy ? null : _newExperiment,
            ),
            const SectionHeader('Попытки', icon: Icons.history),
            if (attempts.isEmpty)
              const GlassCard(
                child: Text(
                  'В этом опыте попыток пока нет. Выберите сценарий серии '
                  'и нажмите «Сделать попытку».',
                  style: TextStyle(
                      fontSize: 12.5, color: AppColors.textFaint, height: 1.45),
                ),
              )
            else
              ...attempts.map((a) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _AttemptRow(attempt: a),
                  )),
          ],
        ),
      ),
    );
  }
}

/// Эталоны опыта: с ними сравниваются попытки на этой странице.
/// Вход в хранилище по-прежнему идёт по профилю владельца.
class _TemplatesCard extends StatelessWidget {
  const _TemplatesCard({
    required this.controller,
    required this.experiment,
    required this.onAdd,
    required this.onClear,
  });

  final VaultController controller;
  final int experiment;
  final VoidCallback? onAdd;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final set = controller.experimentTemplates(experiment);
    final own = set.isNotEmpty;

    return GlassCard(
      accent: own ? AppColors.cold : null,
      highlighted: own,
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
                  'Эталоны участника',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text,
                  ),
                ),
              ),
              Pill(
                own ? Fmt.count(set.length, 'эталон', 'эталона', 'эталонов') : 'нет',
                color: own ? AppColors.cold : AppColors.textFaint,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            own
                ? 'Попытки этого опыта сравниваются с этими эталонами. Вход '
                    'в хранилище по-прежнему идёт по профилю владельца. '
                    'Последний добавлен ${Fmt.relative(set.last.createdAt)}.'
                : 'Эталонов нет — попытки сравниваются с профилем владельца '
                    '(${Fmt.count(controller.bio.faceCount, 'эталон', 'эталона', 'эталонов')}). '
                    'Добавьте эталоны участника, чтобы опыт шёл по ним.',
            style: const TextStyle(fontSize: 12, color: AppColors.textDim, height: 1.45),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlineButton(
                  label: 'Добавить эталон',
                  icon: Icons.add_a_photo_outlined,
                  color: AppColors.cold,
                  onPressed: onAdd,
                ),
              ),
              if (own) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: OutlineButton(
                    label: 'Очистить',
                    icon: Icons.delete_outline,
                    color: AppColors.danger,
                    onPressed: onClear,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Итог только что сделанной попытки.
class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.record});
  final AuthAttempt record;

  @override
  Widget build(BuildContext context) {
    final color = record.success ? AppColors.mint : AppColors.danger;
    final score = record.identityScore;

    return GlassCard(
      accent: color,
      highlighted: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                record.success ? Icons.check_circle_outline : Icons.cancel_outlined,
                size: 19,
                color: color,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Попытка № ${record.attempt}: ${record.outcome.title}',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            record.reason,
            style: const TextStyle(fontSize: 12, color: AppColors.textDim, height: 1.4),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (record.livenessChecked)
                Pill(
                  'зон ${record.thermalZones.length}/6',
                  color: record.livenessPassed ? AppColors.mint : AppColors.danger,
                ),
              Pill(
                score == null ? 'лицо —' : 'лицо ${Fmt.percent(score)}',
                color: record.identityAccepted ? AppColors.mint : AppColors.textFaint,
              ),
              Pill(
                'кадров ${record.framesUsed}/${record.framesSeen}',
                color: AppColors.textDim,
              ),
              Pill(
                '${record.templateSource.title}: ${record.templateCount}',
                color: AppColors.cold,
              ),
              Pill('${record.totalMs} мс', color: AppColors.textDim),
            ],
          ),
        ],
      ),
    );
  }
}

class _AttemptRow extends StatelessWidget {
  const _AttemptRow({required this.attempt});
  final AuthAttempt attempt;

  @override
  Widget build(BuildContext context) {
    final color = attempt.success ? AppColors.mint : AppColors.danger;
    final score = attempt.identityScore;

    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Icon(
            attempt.success ? Icons.check_circle_outline : Icons.cancel_outlined,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '№ ${attempt.attempt} · ${attempt.outcome.title}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${Fmt.time(attempt.timestamp)} · ${attempt.scenario.title}'
                  '${attempt.templateSource == TemplateSource.profile ? ' · по профилю' : ''}'
                  '${score == null ? '' : ' · лицо ${Fmt.percent(score)}'}',
                  style: const TextStyle(fontSize: 10.5, color: AppColors.textFaint),
                ),
              ],
            ),
          ),
          Text(
            '${attempt.totalMs} мс',
            style: const TextStyle(fontSize: 11, color: AppColors.textFaint),
          ),
        ],
      ),
    );
  }
}
