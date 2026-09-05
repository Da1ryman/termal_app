import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models/vault_file.dart';
import '../../thermal/thermal_frame.dart';
import '../widgets/charts.dart';
import '../widgets/fusion_view.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';
import '../widgets/thermal_view.dart';

/// Просмотр файла: содержимое расшифровывается в память только на время показа.
class FilePreviewPage extends StatefulWidget {
  const FilePreviewPage({super.key, required this.file});

  final VaultFile file;

  @override
  State<FilePreviewPage> createState() => _FilePreviewPageState();
}

class _FilePreviewPageState extends State<FilePreviewPage> {
  Uint8List? _bytes;
  ThermalFrame? _frame;
  Uint8List? _framePhoto;
  String? _text;
  double _opacity = 0.65;
  String? _error;
  bool? _integrity;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final controller = context.read<VaultController>();
    try {
      final bytes = await controller.openFile(widget.file);
      if (bytes == null) {
        setState(() => _error = 'Содержимое не найдено на диске');
        return;
      }
      ThermalFrame? frame;
      Uint8List? photo;
      String? text;
      if (widget.file.kind == VaultFileKind.thermal) {
        frame = ThermalFrame.tryParse(bytes);
        photo = ThermalFrame.tryParsePhoto(bytes);
      } else if (widget.file.kind == VaultFileKind.text) {
        try {
          text = utf8.decode(bytes);
        } catch (_) {
          text = null;
        }
      }
      if (!mounted) return;
      setState(() {
        _bytes = bytes;
        _frame = frame;
        _framePhoto = photo;
        _text = text;
        _opacity = context.read<VaultController>().settings.fusionOpacity;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Расшифровка не удалась: $e');
    }
  }

  Future<void> _verify() async {
    final controller = context.read<VaultController>();
    final ok = await controller.files.verify(widget.file);
    if (!mounted) return;
    setState(() => _integrity = ok);
  }

  Future<void> _export() async {
    final bytes = _bytes;
    if (bytes == null) return;
    final controller = context.read<VaultController>();
    final messenger = ScaffoldMessenger.of(context);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выгрузить копию?'),
        content: const Text(
          'Файл будет сохранён вне хранилища в открытом, незашифрованном виде. '
          'За его дальнейшую сохранность приложение не отвечает.',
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

    try {
      final saved = await FilePicker.saveFile(
        fileName: widget.file.name,
        bytes: bytes,
      );
      if (saved != null) {
        await controller.stats.bump((c) => c.exports++);
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            saved == null ? 'Выгрузка отменена' : 'Сохранено: ${saved.path}',
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Не удалось выгрузить: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final file = widget.file;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          file.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 17),
        ),
        actions: [
          IconButton(
            tooltip: 'Проверить целостность',
            onPressed: _verify,
            icon: const Icon(Icons.verified_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
        children: [
          if (_error != null)
            _Message(icon: Icons.lock_person_outlined, text: _error!, color: AppColors.danger)
          else if (_bytes == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 60),
              child: Center(
                child: CircularProgressIndicator(color: AppColors.ember),
              ),
            )
          else
            _buildPreview(controller),
          const SectionHeader('Свойства', icon: Icons.info_outline),
          GlassCard(
            child: Column(
              children: [
                _Row(label: 'Тип', value: file.extension.isEmpty ? '—' : '.${file.extension}'),
                _Row(label: 'Размер', value: file.sizeLabel),
                _Row(label: 'Добавлен', value: Fmt.dateTime(file.createdAt)),
                _Row(label: 'Шифр', value: 'AES-256-GCM'),
                if (_framePhoto != null)
                  _Row(
                    label: 'Снимок камеры',
                    value: Fmt.bytes(_framePhoto!.length),
                  ),
                _Row(
                  label: 'SHA-256',
                  value: file.sha256.length > 16
                      ? '${file.sha256.substring(0, 16)}…'
                      : file.sha256,
                  mono: true,
                ),
                if (_integrity != null)
                  _Row(
                    label: 'Целостность',
                    value: _integrity! ? 'подтверждена' : 'нарушена',
                    valueColor: _integrity! ? AppColors.mint : AppColors.danger,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          OutlineButton(
            label: 'Выгрузить расшифрованную копию',
            icon: Icons.download_outlined,
            color: AppColors.amber,
            onPressed: _bytes == null ? null : _export,
          ),
        ],
      ),
    );
  }

  Widget _buildPreview(VaultController controller) {
    final frame = _frame;
    if (frame != null) {
      return Column(
        children: [
          GlassCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                FusionView(
                  frame: frame,
                  photo: _framePhoto,
                  opacity: _opacity,
                  zoom: controller.settings.thermalZoom,
                  paletteIndex: controller.settings.paletteIndex,
                  smoothing: controller.settings.smoothing,
                ),
                const SizedBox(height: 12),
                ThermalScaleBar(
                  minTemp: frame.minTemp,
                  maxTemp: frame.maxTemp,
                  paletteIndex: controller.settings.paletteIndex,
                ),
                if (_framePhoto != null) ...[
                  const SizedBox(height: 8),
                  const Divider(),
                  FusionControls(
                    opacity: _opacity,
                    zoom: controller.settings.thermalZoom,
                    onOpacity: (v) => setState(() => _opacity = v),
                    onZoom: (v) => setState(
                        () => controller.settings.thermalZoom = v),
                    onCommit: controller.saveSettings,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: MetricTile(
                  label: 'Мин',
                  value: Fmt.temp(frame.minTemp),
                  accent: AppColors.cold,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MetricTile(
                  label: 'Сред',
                  value: Fmt.temp(frame.avgTemp),
                  accent: AppColors.mint,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MetricTile(
                  label: 'Макс',
                  value: Fmt.temp(frame.maxTemp),
                  accent: AppColors.hot,
                ),
              ),
            ],
          ),
        ],
      );
    }

    if (widget.file.kind == VaultFileKind.image) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Image.memory(
          _bytes!,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => const _Message(
            icon: Icons.broken_image_outlined,
            text: 'Изображение не читается',
            color: AppColors.textDim,
          ),
        ),
      );
    }

    final text = _text;
    if (text != null) {
      return GlassCard(
        child: SelectableText(
          text.length > 20000 ? '${text.substring(0, 20000)}\n…' : text,
          style: const TextStyle(
            fontSize: 13,
            height: 1.5,
            fontFamily: 'monospace',
            color: AppColors.text,
          ),
        ),
      );
    }

    return const _Message(
      icon: Icons.description_outlined,
      text: 'Предпросмотр для этого формата недоступен. '
          'Содержимое хранится зашифрованным; его можно выгрузить копией.',
      color: AppColors.textDim,
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, required this.color});
  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 13, color: color, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.label,
    required this.value,
    this.mono = false,
    this.valueColor,
  });

  final String label;
  final String value;
  final bool mono;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 13, color: AppColors.textDim)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFamily: mono ? 'monospace' : null,
                color: valueColor ?? AppColors.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
