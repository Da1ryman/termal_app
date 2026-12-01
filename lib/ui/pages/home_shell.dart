import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'experiments_page.dart';
import 'files_page.dart';
import 'notes_page.dart';
import 'settings_page.dart';

/// Каркас разблокированного приложения: четыре раздела и нижняя навигация.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  /// Разделы строятся при первом открытии и дальше живут в IndexedStack:
  /// вход не платит за сборку тех вкладок, которые ещё не открывали.
  final List<bool> _visited = [true, false, false, false];

  static const _tabs = [
    (icon: Icons.science_outlined, label: 'Опыты'),
    (icon: Icons.folder_special_outlined, label: 'Файлы'),
    (icon: Icons.sticky_note_2_outlined, label: 'Заметки'),
    (icon: Icons.tune, label: 'Настройки'),
  ];

  static const List<Widget> _pages = [
    ExperimentsPage(),
    FilesPage(),
    NotesPage(),
    SettingsPage(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      body: IndexedStack(
        index: _index,
        children: [
          for (var i = 0; i < _pages.length; i++)
            // Скрытые вкладки не тикают анимациями.
            TickerMode(
              enabled: i == _index,
              child: _visited[i] ? _pages[i] : const SizedBox.shrink(),
            ),
        ],
      ),
      bottomNavigationBar: _NavBar(
        index: _index,
        items: _tabs,
        onChanged: (i) => setState(() {
          _index = i;
          _visited[i] = true;
        }),
      ),
    );
  }
}

class _NavBar extends StatelessWidget {
  const _NavBar({
    required this.index,
    required this.items,
    required this.onChanged,
  });

  final int index;
  final List<({IconData icon, String label})> items;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        12 + MediaQuery.of(context).padding.bottom * 0.4,
      ),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.stroke),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 26,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        children: List.generate(items.length, (i) {
          final active = i == index;
          final item = items[i];
          return Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: BoxDecoration(
                  gradient: active
                      ? LinearGradient(
                          colors: [
                            AppColors.hot.withValues(alpha: 0.20),
                            AppColors.ember.withValues(alpha: 0.12),
                          ],
                        )
                      : null,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: active ? AppColors.ember.withValues(alpha: 0.35) : Colors.transparent,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      item.icon,
                      size: 20,
                      color: active ? AppColors.amber : AppColors.textFaint,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: active ? AppColors.text : AppColors.textFaint,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}
