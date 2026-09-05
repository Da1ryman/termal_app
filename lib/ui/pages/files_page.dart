import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/app_logger.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models/vault_file.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';
import 'file_preview_page.dart';

/// Зашифрованное файловое хранилище.
class FilesPage extends StatefulWidget {
  const FilesPage({super.key});

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  String _query = '';
  VaultFileKind? _filter;
  bool _importing = false;

  static const _kindIcons = {
    VaultFileKind.thermal: Icons.thermostat,
    VaultFileKind.image: Icons.image_outlined,
    VaultFileKind.text: Icons.description_outlined,
    VaultFileKind.document: Icons.picture_as_pdf_outlined,
    VaultFileKind.archive: Icons.folder_zip_outlined,
    VaultFileKind.other: Icons.insert_drive_file_outlined,
  };

  static const _kindNames = {
    VaultFileKind.thermal: 'Термограммы',
    VaultFileKind.image: 'Изображения',
    VaultFileKind.text: 'Текст',
    VaultFileKind.document: 'Документы',
    VaultFileKind.archive: 'Архивы',
    VaultFileKind.other: 'Прочее',
  };

  static const _kindColors = {
    VaultFileKind.thermal: AppColors.hot,
    VaultFileKind.image: AppColors.cold,
    VaultFileKind.text: AppColors.mint,
    VaultFileKind.document: AppColors.amber,
    VaultFileKind.archive: AppColors.ember,
    VaultFileKind.other: AppColors.textDim,
  };

  Future<void> _import() async {
    final controller = context.read<VaultController>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _importing = true);
    AppLogger.step('FILES', 'Открытие диалога выбора файлов для импорта');
    try {
      final res = await FilePicker.pickFiles(allowMultiple: true, withData: true);
      if (res == null || res.files.isEmpty) {
        AppLogger.step('FILES', 'Импорт отменён пользователем');
        setState(() => _importing = false);
        return;
      }

      var added = 0;
      var totalBytes = 0;
      for (final f in res.files) {
        final Uint8List? bytes = f.bytes ?? (f.path != null ? await File(f.path!).readAsBytes() : null);
        if (bytes == null) continue;
        await controller.importFile(f.name, bytes);
        added++;
        totalBytes += bytes.length;
      }
      AppLogger.success('FILES', 'Импортировано $added файлов (${Fmt.bytes(totalBytes)})');
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            added == 0
                ? 'Не удалось прочитать выбранные файлы'
                : 'Сохранено ${Fmt.count(added, 'файл', 'файла', 'файлов')} '
                    '(${Fmt.bytes(totalBytes)})',
          ),
        ),
      );
    } catch (e) {
      AppLogger.err('FILES', 'Ошибка при импорте файлов', e);
      messenger.showSnackBar(SnackBar(content: Text('Ошибка импорта: $e')));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _confirmDelete(VaultFile file) async {
    final controller = context.read<VaultController>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить файл?'),
        content: Text(
          '«${file.name}» будет удалён вместе с зашифрованным содержимым. '
          'Действие необратимо.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить',
                style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
    if (ok == true) {
      await controller.deleteFile(file.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final all = controller.files.files;
    final filtered = all.where((f) {
      if (_filter != null && f.kind != _filter) return false;
      if (_query.isEmpty) return true;
      return f.name.toLowerCase().contains(_query.toLowerCase());
    }).toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Хранилище',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                                color: AppColors.text,
                              ),
                            ),
                            Text(
                              '${Fmt.count(all.length, 'файл', 'файла', 'файлов')} · '
                              '${Fmt.bytes(controller.files.totalSize)} под AES-256',
                              style: const TextStyle(
                                  fontSize: 11.5, color: AppColors.textFaint),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 150,
                        child: GradientButton(
                          label: 'Добавить',
                          icon: Icons.add,
                          height: 44,
                          loading: _importing,
                          onPressed: _importing ? null : _import,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    onChanged: (v) => setState(() => _query = v),
                    decoration: const InputDecoration(
                      hintText: 'Поиск по имени',
                      prefixIcon: Icon(Icons.search, size: 20),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 34,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _FilterChip(
                          label: 'Все',
                          active: _filter == null,
                          onTap: () => setState(() => _filter = null),
                        ),
                        ...VaultFileKind.values.map((k) {
                          final count = controller.files.byKind[k] ?? 0;
                          if (count == 0) return const SizedBox.shrink();
                          return _FilterChip(
                            label: '${_kindNames[k]} $count',
                            active: _filter == k,
                            color: _kindColors[k]!,
                            onTap: () => setState(
                                () => _filter = _filter == k ? null : k),
                          );
                        }),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? _EmptyState(hasFiles: all.isNotEmpty)
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 120),
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, i) {
                        final file = filtered[i];
                        return _FileRow(
                          file: file,
                          icon: _kindIcons[file.kind]!,
                          color: _kindColors[file.kind]!,
                          onOpen: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => FilePreviewPage(file: file),
                            ),
                          ),
                          onDelete: () => _confirmDelete(file),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.active,
    required this.onTap,
    this.color = AppColors.ember,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: active ? color.withValues(alpha: 0.16) : AppColors.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active ? color.withValues(alpha: 0.5) : AppColors.stroke,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? color : AppColors.textDim,
            ),
          ),
        ),
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.file,
    required this.icon,
    required this.color,
    required this.onOpen,
    required this.onDelete,
  });

  final VaultFile file;
  final IconData icon;
  final Color color;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final meta = file.thermalMeta;
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: onOpen,
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: color.withValues(alpha: 0.22)),
            ),
            child: Icon(icon, size: 20, color: color),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.name,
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
                  meta == null
                      ? '${file.sizeLabel} · ${Fmt.relative(file.createdAt)}'
                      : '${(meta['max'] as num).toStringAsFixed(1)} °C макс · '
                          '${file.sizeLabel} · ${Fmt.relative(file.createdAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: AppColors.textFaint),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onDelete,
            icon: const Icon(Icons.delete_outline, size: 19),
            color: AppColors.textFaint,
            tooltip: 'Удалить',
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.hasFiles});
  final bool hasFiles;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasFiles ? Icons.search_off : Icons.lock_outline,
              size: 46,
              color: AppColors.textFaint,
            ),
            const SizedBox(height: 14),
            Text(
              hasFiles ? 'Ничего не найдено' : 'Хранилище пустое',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppColors.textDim,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hasFiles
                  ? 'Измените запрос или снимите фильтр'
                  : 'Добавьте файлы или сохраните термограмму — '
                      'всё шифруется ключом сессии',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 12.5, color: AppColors.textFaint, height: 1.45),
            ),
          ],
        ),
      ),
    );
  }
}
