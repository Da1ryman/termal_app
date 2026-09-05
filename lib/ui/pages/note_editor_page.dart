import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models/note.dart';
import 'notes_page.dart';

/// Редактор заметки с автосохранением: текст уходит в контейнер
/// через секунду после последнего нажатия клавиши.
class NoteEditorPage extends StatefulWidget {
  const NoteEditorPage({super.key, required this.noteId});

  final String noteId;

  @override
  State<NoteEditorPage> createState() => _NoteEditorPageState();
}

class _NoteEditorPageState extends State<NoteEditorPage> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  Timer? _debounce;
  bool _dirty = false;
  bool _saved = false;
  Note? _note;

  @override
  void initState() {
    super.initState();
    final controller = context.read<VaultController>();
    final found = controller.notes.notes.where((n) => n.id == widget.noteId).toList();
    _note = found.isEmpty ? null : found.first;
    _title = TextEditingController(text: _note?.title ?? '');
    _body = TextEditingController(text: _note?.body ?? '');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _onChanged() {
    setState(() {
      _dirty = true;
      _saved = false;
    });
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 1), _save);
  }

  Future<void> _save() async {
    final note = _note;
    if (note == null || !_dirty) return;
    final controller = context.read<VaultController>();
    final updated = note.copyWith(
      title: _title.text,
      body: _body.text,
      updatedAt: DateTime.now(),
    );
    await controller.notes.update(updated);
    if (!mounted) return;
    setState(() {
      _note = updated;
      _dirty = false;
      _saved = true;
    });
  }

  Future<void> _delete() async {
    final controller = context.read<VaultController>();
    final navigator = Navigator.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить заметку?'),
        content: const Text('Восстановить её будет нельзя.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить', style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
    if (ok == true) {
      _debounce?.cancel();
      _dirty = false;
      await controller.notes.delete(widget.noteId);
      navigator.pop();
    }
  }

  Future<void> _pickColor() async {
    final note = _note;
    if (note == null) return;
    final controller = context.read<VaultController>();
    final index = await showModalBottomSheet<int>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Цвет заметки',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: List.generate(
                  noteAccents.length,
                  (i) => GestureDetector(
                    onTap: () => Navigator.pop(context, i),
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: noteAccents[i].withValues(alpha: 0.25),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: noteAccents[i],
                          width: note.colorIndex == i ? 2.5 : 1,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
    if (index == null) return;
    final updated = note.copyWith(colorIndex: index, updatedAt: DateTime.now());
    await controller.notes.update(updated);
    if (mounted) setState(() => _note = updated);
  }

  @override
  Widget build(BuildContext context) {
    final note = _note;
    final accent = noteAccents[(note?.colorIndex ?? 0) % noteAccents.length];
    final words = _body.text.trim().isEmpty
        ? 0
        : _body.text.trim().split(RegExp(r'\s+')).length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        _debounce?.cancel();
        final navigator = Navigator.of(context);
        await _save();
        navigator.pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
              ),
              const SizedBox(width: 10),
              Text(
                _dirty ? 'Изменено' : (_saved ? 'Сохранено' : 'Заметка'),
                style: TextStyle(
                  fontSize: 15,
                  color: _dirty
                      ? AppColors.amber
                      : (_saved ? AppColors.mint : AppColors.textDim),
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Цвет',
              onPressed: _pickColor,
              icon: const Icon(Icons.palette_outlined),
            ),
            IconButton(
              tooltip: 'Удалить',
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _title,
                  onChanged: (_) => _onChanged(),
                  textCapitalization: TextCapitalization.sentences,
                  style: const TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                    color: AppColors.text,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'Заголовок',
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    hintStyle: TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textFaint,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text(
                      note == null
                          ? ''
                          : 'создана ${Fmt.dateTime(note.createdAt)}',
                      style: const TextStyle(fontSize: 11, color: AppColors.textFaint),
                    ),
                    const Spacer(),
                    Text(
                      '$words ${Fmt.plural(words, 'слово', 'слова', 'слов')}',
                      style: const TextStyle(fontSize: 11, color: AppColors.textFaint),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(),
                Expanded(
                  child: TextField(
                    controller: _body,
                    onChanged: (_) => _onChanged(),
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    keyboardType: TextInputType.multiline,
                    textCapitalization: TextCapitalization.sentences,
                    style: const TextStyle(
                      fontSize: 15,
                      height: 1.55,
                      color: AppColors.text,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Текст заметки…',
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
