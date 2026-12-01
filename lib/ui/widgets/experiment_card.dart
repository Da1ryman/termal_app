import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../app/vault_controller.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models/stats.dart';
import 'glass_card.dart';
import 'gradient_button.dart';

/// Серия опыта: сценарий следующих попыток, счётчики и выгрузка статистики.
/// Выгружать можно сколько угодно раз — опыт остаётся в истории.
class ExperimentCard extends StatefulWidget {
  const ExperimentCard({
    super.key,
    required this.controller,
    required this.experiment,
  });

  final VaultController controller;
  final int experiment;

  @override
  State<ExperimentCard> createState() => _ExperimentCardState();
}

class _ExperimentCardState extends State<ExperimentCard> {
  bool _busy = false;

  Future<void> _export() async {
    final controller = widget.controller;
    final messenger = ScaffoldMessenger.of(context);
    final report = controller.buildExperimentReport(widget.experiment);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Выгрузить опыт № ${report.experiment}?'),
        content: Text(
          'Будут сохранены два файла: ${report.csvFileName} — попытки '
          'построчно, и ${report.markdownFileName} — отчёт с описанием '
          'каждой метрики. Файлы сохраняются вне хранилища в открытом виде. '
          'Опыт останется в истории: в него можно добавлять попытки '
          'и выгружать снова.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Выгрузить',
                style: TextStyle(color: AppColors.amber)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      // BOM — чтобы Excel открыл CSV в UTF-8, а не в системной кодировке.
      final csv = await FilePicker.saveFile(
        fileName: report.csvFileName,
        bytes: Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(report.toCsv())]),
      );
      final markdown = await FilePicker.saveFile(
        fileName: report.markdownFileName,
        bytes: Uint8List.fromList(utf8.encode(report.toMarkdown())),
      );
      if (csv == null && markdown == null) {
        messenger.showSnackBar(const SnackBar(content: Text('Выгрузка отменена')));
        return;
      }
      await controller.completeExperimentExport(widget.experiment);
      messenger.showSnackBar(SnackBar(
        content: Text('Опыт № ${report.experiment} выгружен.'),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Не удалось выгрузить: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final settings = controller.settings;
    final attempts = controller.stats.attemptsFor(widget.experiment);
    final accepted = attempts.where((a) => a.success).length;
    final exportedAt = controller.experimentByNumber(widget.experiment)?.exportedAt;

    return GlassCard(
      accent: AppColors.amber,
      highlighted: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.science_outlined, size: 18, color: AppColors.amber),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Серия попыток',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text,
                  ),
                ),
              ),
              Pill(
                Fmt.count(attempts.length, 'попытка', 'попытки', 'попыток'),
                color: AppColors.amber,
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Сценарий следующих попыток',
            style: TextStyle(fontSize: 12.5, color: AppColors.textDim),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: ExperimentScenario.values.map((s) {
              final active = settings.experimentScenario == s;
              return GestureDetector(
                onTap: () async {
                  await controller.setExperimentScenario(s);
                  if (mounted) setState(() {});
                },
                child: Pill(
                  s.title,
                  color: active ? AppColors.amber : AppColors.textFaint,
                  icon: active ? Icons.check : null,
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          Text(
            settings.experimentScenario.description,
            style: const TextStyle(
                fontSize: 11.5, color: AppColors.textFaint, height: 1.4),
          ),
          const SizedBox(height: 10),
          _Row(
            'Входов разрешено',
            attempts.isEmpty ? '—' : '$accepted из ${attempts.length}',
          ),
          if (exportedAt != null) _Row('Последняя выгрузка', Fmt.dateTime(exportedAt)),
          const SizedBox(height: 12),
          OutlineButton(
            label: _busy ? 'Выгружаем…' : 'Выгрузить статистику (CSV + отчёт)',
            icon: Icons.ios_share,
            color: AppColors.amber,
            onPressed: _busy || attempts.isEmpty ? null : _export,
          ),
          if (attempts.isEmpty) ...[
            const SizedBox(height: 8),
            const Text(
              'Попыток ещё нет — выгружать нечего.',
              style: TextStyle(fontSize: 11.5, color: AppColors.textFaint),
            ),
          ],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: AppColors.textDim),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.text,
            ),
          ),
        ],
      ),
    );
  }
}
