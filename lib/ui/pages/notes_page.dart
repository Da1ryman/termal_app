import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/vault_controller.dart';
import '../../core/app_logger.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models/note.dart';
import '../widgets/glass_card.dart';
import 'note_editor_page.dart';

/// Палитра акцентов для заметок.
const noteAccents = [
  AppColors.ember,
  AppColors.cold,
  AppColors.mint,
  AppColors.amber,
  AppColors.hot,
  Color(0xFF9B8CFF),
];

/// Зашифрованные текстовые заметки.
class NotesPage extends StatefulWidget {
  const NotesPage({super.key});

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  String _query = '';

  Future<void> _open(Note? note) async {
    final controller = context.read<VaultController>();
    AppLogger.step('NOTES', note == null ? 'Создание новой заметки' : 'Открытие заметки: ${note.title}');
    final target = note ?? await controller.notes.create();
    if (note == null) {
      await controller.stats.bump((c) => c.notesCreated++);
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => NoteEditorPage(noteId: target.id)),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final all = controller.notes.notes;
    final notes = _query.isEmpty
        ? all
        : all
            .where((n) =>
                n.title.toLowerCase().contains(_query.toLowerCase()) ||
                n.body.toLowerCase().contains(_query.toLowerCase()))
            .toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(null),
        backgroundColor: AppColors.ember,
        foregroundColor: Colors.black87,
        icon: const Icon(Icons.edit_outlined, size: 20),
        label: const Text('Заметка',
            style: TextStyle(fontWeight: FontWeight.w700)),
      ),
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
                    'Заметки',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      color: AppColors.text,
                    ),
                  ),
                  Text(
                    '${Fmt.count(all.length, 'запись', 'записи', 'записей')} · '
                    '${Fmt.count(controller.notes.totalWords, 'слово', 'слова', 'слов')}',
                    style: const TextStyle(fontSize: 11.5, color: AppColors.textFaint),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    onChanged: (v) => setState(() => _query = v),
                    decoration: const InputDecoration(
                      hintText: 'Поиск по тексту',
                      prefixIcon: Icon(Icons.search, size: 20),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: notes.isEmpty
                  ? _EmptyNotes(searching: _query.isNotEmpty)
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 130),
                      itemCount: notes.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, i) => _NoteCard(
                        note: notes[i],
                        onTap: () => _open(notes[i]),
                        onPin: () async {
                          await controller.notes.togglePin(notes[i].id);
                          if (context.mounted) setState(() {});
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.note, required this.onTap, required this.onPin});

  final Note note;
  final VoidCallback onTap;
  final VoidCallback onPin;

  @override
  Widget build(BuildContext context) {
    final accent = noteAccents[note.colorIndex % noteAccents.length];
    return GlassCard(
      onTap: onTap,
      accent: accent,
      highlighted: note.pinned,
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 3,
            height: 42,
            margin: const EdgeInsets.only(right: 13, top: 2),
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  note.title.trim().isEmpty ? 'Без названия' : note.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: note.title.trim().isEmpty
                        ? AppColors.textFaint
                        : AppColors.text,
                  ),
                ),
                if (note.preview.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    note.preview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textDim,
                      height: 1.4,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  '${Fmt.relative(note.updatedAt)} · '
                  '${Fmt.count(note.wordCount, 'слово', 'слова', 'слов')}',
                  style: const TextStyle(fontSize: 11, color: AppColors.textFaint),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onPin,
            icon: Icon(
              note.pinned ? Icons.push_pin : Icons.push_pin_outlined,
              size: 18,
              color: note.pinned ? accent : AppColors.textFaint,
            ),
            tooltip: note.pinned ? 'Открепить' : 'Закрепить',
          ),
        ],
      ),
    );
  }
}

class _EmptyNotes extends StatelessWidget {
  const _EmptyNotes({required this.searching});
  final bool searching;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              searching ? Icons.search_off : Icons.edit_note,
              size: 46,
              color: AppColors.textFaint,
            ),
            const SizedBox(height: 14),
            Text(
              searching ? 'Ничего не найдено' : 'Заметок пока нет',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppColors.textDim,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Текст сохраняется в тот же зашифрованный контейнер, '
              'что и файлы: без распознавания владельца он нечитаем',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: AppColors.textFaint, height: 1.45),
            ),
          ],
        ),
      ),
    );
  }
}
