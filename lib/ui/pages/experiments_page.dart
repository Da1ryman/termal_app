import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models/experiment.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';
import 'experiment_page.dart';
import 'new_experiment_page.dart';

/// Вкладка «Опыты»: история опытов и создание нового.
class ExperimentsPage extends StatelessWidget {
  const ExperimentsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final history = controller.experimentHistory;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 120),
          children: [
            _Header(onLock: () => controller.lock()),
            const SizedBox(height: 16),
            GradientButton(
              label: 'Новый опыт',
              icon: Icons.add,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const NewExperimentPage()),
              ),
            ),
            const SectionHeader('История опытов', icon: Icons.history),
            if (history.isEmpty)
              const GlassCard(
                child: Text(
                  'Опытов пока нет. Создайте опыт: снимите эталоны участника — '
                  'и можно проводить попытки.',
                  style: TextStyle(
                      fontSize: 12.5, color: AppColors.textFaint, height: 1.45),
                ),
              )
            else
              ...history.map((e) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _ExperimentTile(
                      experiment: e,
                      controller: controller,
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => ExperimentPage(number: e.number),
                      )),
                    ),
                  )),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onLock});
  final VoidCallback onLock;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.amber.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: AppColors.amber.withValues(alpha: 0.35)),
          ),
          child: const Icon(Icons.science_outlined, size: 22, color: AppColors.amber),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Опыты',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                  color: AppColors.text,
                ),
              ),
              Text(
                'эталоны участника → попытки → выгрузка',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: AppColors.textFaint),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Заблокировать',
          onPressed: onLock,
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

/// Строка истории: номер, название, счётчики и отметка о выгрузке.
class _ExperimentTile extends StatelessWidget {
  const _ExperimentTile({
    required this.experiment,
    required this.controller,
    required this.onTap,
  });

  final Experiment experiment;
  final VaultController controller;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final attempts = controller.stats.attemptSummary(experiment.number);
    final accepted = attempts.accepted;
    final templates = controller.experimentTemplates(experiment.number).length;
    final exported = experiment.exportedAt != null;

    return GlassCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.cold.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.cold.withValues(alpha: 0.3)),
            ),
            child: Text(
              '№${experiment.number}',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.cold,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  experiment.name.isEmpty
                      ? 'Опыт № ${experiment.number}'
                      : experiment.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${Fmt.dateTime(experiment.createdAt)} · '
                  '${Fmt.count(attempts.total, 'попытка', 'попытки', 'попыток')} · '
                  'входов $accepted · эталонов $templates',
                  style: const TextStyle(fontSize: 11, color: AppColors.textFaint),
                ),
              ],
            ),
          ),
          if (exported) ...[
            const SizedBox(width: 8),
            const Pill('выгружен', color: AppColors.mint),
          ],
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right, color: AppColors.textFaint),
        ],
      ),
    );
  }
}
