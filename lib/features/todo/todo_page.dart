/// 待办页：从笔记的要点里勾选进来的待办。
///
/// 排序规则（用户要求）：
/// - 未办（To do）全在上面，左边绿色竖条
/// - 已办（Done）沉到下面，左边灰色竖条
/// - 每张卡片右边一个勾选框，勾上就变 Done 并自动沉底
library;

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';

import '../../data/todo_repository.dart';
import 'system_calendar.dart';
import '../../i18n/strings.dart';

const _ink = Color(0xFF1C1C1A);
const _muted = Color(0xFF8A8A85);
const _cream = Color(0xFFFAF7EF);
const _green = Color(0xFF1F6F52);
const _gray = Color(0xFFB4B4AE);

class TodoPage extends StatefulWidget {
  const TodoPage({super.key});

  @override
  State<TodoPage> createState() => _TodoPageState();
}

class _TodoPageState extends State<TodoPage> {
  final _repo = TodoRepository();
  List<TodoItem> _items = const [];
  bool _loading = true;

  /// 这一次已经写进系统日历的待办（不落库，重启就重置，只是按钮变个样）
  final Set<int> _inCalendar = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await _repo.all();
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  Future<void> _toggle(TodoItem item) async {
    await _repo.setDone(item.id, !item.done);
    await _load();
  }

  Future<void> _remove(TodoItem item) async {
    await _repo.remove(item.id);
    await _load();
  }

  /// 右滑删除：和首页录音卡片一致，往右滑到底就删
  Widget _swipeable(TodoItem t, Widget child) {
    return Dismissible(
      key: ValueKey('todo-${t.id}'),
      direction: DismissDirection.startToEnd,
      background: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 20),
        decoration: BoxDecoration(
          color: const Color(0xFFC8453B),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Icon(Icons.delete_outline_rounded, color: Colors.white),
      ),
      onDismissed: (_) => _remove(t),
      child: child,
    );
  }

  /// 用户点「加入日历」：把这一条写进系统日历（默认不写，只有点了才写）
  Future<void> _addToCalendar(TodoItem item) async {
    final result = await SystemCalendar.addTodo(
      title: item.title,
      notes: item.location.trim().isEmpty
          ? ''
          : trArgs('Place: {0}', [item.location.trim()]),
      start: item.dueAt,
    );
    if (!mounted) return;

    final String message;
    switch (result) {
      case CalendarAddStatus.added:
        setState(() => _inCalendar.add(item.id));
        message = tr('Added to Calendar');
      case CalendarAddStatus.denied:
        message = tr('Calendar access denied. Allow it in Settings.');
      case CalendarAddStatus.noCalendar:
        message = tr('No calendar available on this iPhone.');
      case CalendarAddStatus.failed:
        message = tr('Could not add to Calendar.');
      case CalendarAddStatus.unsupported:
        message = tr('Calendar is only available on iOS.');
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  /// 手动新增一条待办
  Future<void> _addNew() async {
    final draft = await _openSheet();
    if (draft == null) return;
    await _repo.add(
      title: draft.title,
      dueAt: draft.dueAt,
      location: draft.place,
    );
    await _load();
  }

  /// 点卡片 → 改标题 / 时间 / 地点
  Future<void> _edit(TodoItem item) async {
    final draft = await _openSheet(initial: item);
    if (draft == null) return;
    await _repo.update(
      item.id,
      title: draft.title,
      dueAt: draft.dueAt,
      location: draft.place,
    );
    await _load();
  }

  Future<_TodoDraft?> _openSheet({TodoItem? initial}) {
    return showModalBottomSheet<_TodoDraft>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _cream,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: _AddTodoSheet(initial: initial),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = _items.where((t) => !t.done).toList();
    final done = _items.where((t) => t.done).toList();

    return Scaffold(
      backgroundColor: _cream,
      appBar: AppBar(
        backgroundColor: _cream,
        elevation: 0,
        foregroundColor: _ink,
        title: Text(tr('To-dos')),
        actions: [
          IconButton(
            tooltip: tr('Add to-do'),
            icon: const Icon(Icons.add_circle_outline, color: _green),
            onPressed: _addNew,
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const _Empty()
              : ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                  children: [
                    _GroupLabel(
                      text: tr('To do'),
                      count: pending.length,
                      color: _green,
                    ),
                    const SizedBox(height: 8),
                    for (final t in pending) ...[
                      _swipeable(
                        t,
                        _TodoCard(
                          item: t,
                          onToggle: () => _toggle(t),
                          onDelete: () => _remove(t),
                          onEdit: () => _edit(t),
                          onAddToCalendar: () => _addToCalendar(t),
                          inCalendar: _inCalendar.contains(t.id),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (done.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _GroupLabel(
                        text: tr('Done'),
                        count: done.length,
                        color: _muted,
                      ),
                      const SizedBox(height: 8),
                      for (final t in done) ...[
                        _swipeable(
                          t,
                          _TodoCard(
                            item: t,
                            onToggle: () => _toggle(t),
                            onDelete: () => _remove(t),
                            onEdit: () => _edit(t),
                            onAddToCalendar: () => _addToCalendar(t),
                            inCalendar: _inCalendar.contains(t.id),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                    ],
                  ],
                ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel({
    required this.text,
    required this.count,
    required this.color,
  });

  final String text;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 7),
        Text(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '$count',
          style: const TextStyle(fontSize: 12, color: _muted),
        ),
      ],
    );
  }
}

class _TodoCard extends StatelessWidget {
  const _TodoCard({
    required this.item,
    required this.onToggle,
    required this.onDelete,
    required this.onEdit,
    required this.onAddToCalendar,
    required this.inCalendar,
  });

  final TodoItem item;
  final VoidCallback onToggle;
  final VoidCallback onDelete;

  /// 点卡片任意位置 → 改标题 / 时间 / 地点
  final VoidCallback onEdit;

  /// 点日历图标 → 把这一条写进系统日历（用户手动触发）
  final VoidCallback onAddToCalendar;

  /// 这次是否已经加进日历，加过就显示成实心图标
  final bool inCalendar;

  @override
  Widget build(BuildContext context) {
    final bar = item.done ? _gray : _green;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE7E3D8)),
      ),
      child: IntrinsicHeight(
        child: Row(
          children: [
            // 左边竖条：待办绿、已办灰
            Container(
              width: 4,
              decoration: BoxDecoration(
                color: bar,
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(13),
                ),
              ),
            ),
            Expanded(
              child: InkWell(
                onTap: onEdit,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
                  child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.done ? tr('Done') : tr('To do'),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                        color: bar,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.title,
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.35,
                        color: item.done ? _muted : _ink,
                        decoration:
                            item.done ? TextDecoration.lineThrough : null,
                        decorationColor: _muted,
                      ),
                    ),
                    // 时间 / 地点小标签：有就写内容，没有写 No time / No place
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _MetaChip(
                          icon: Icons.schedule,
                          text: item.timeText,
                          known: item.dueLabel.isNotEmpty,
                          faded: item.done,
                        ),
                        _MetaChip(
                          icon: Icons.place_outlined,
                          text: item.placeText,
                          known: item.location.trim().isNotEmpty,
                          faded: item.done,
                        ),
                      ],
                    ),
                  ],
                ),
                ),
              ),
            ),
            // 加入系统日历：只 iOS 有，未办事项才显示；点一次才写一次
            if (defaultTargetPlatform == TargetPlatform.iOS && !item.done)
              IconButton(
                tooltip: inCalendar
                    ? tr('Added to Calendar')
                    : tr('Add to Calendar'),
                onPressed: inCalendar ? null : onAddToCalendar,
                iconSize: 20,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                icon: Icon(
                  inCalendar ? Icons.event_available : Icons.event_available_outlined,
                  color: inCalendar ? _green : _muted,
                ),
              ),
            // 右边勾选框
            IconButton(
              tooltip: item.done ? tr('Mark as to do') : tr('Mark as done'),
              onPressed: onToggle,
              iconSize: 24,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              icon: Icon(
                item.done ? Icons.check_circle : Icons.radio_button_unchecked,
                color: item.done ? _green : _gray,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    required this.icon,
    required this.text,
    required this.known,
    this.faded = false,
  });

  final IconData icon;
  final String text;

  /// true = 纪要里确实提到了；false = 显示 No time / No place
  final bool known;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    final fg = faded ? _gray : (known ? _green : _muted);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: known && !faded ? const Color(0xFFF1F6F1) : const Color(0xFFF3F1EA),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11.5, color: fg),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              fontSize: 11,
              height: 1.25,
              color: fg,
              fontWeight: known ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.checklist_rounded, size: 34, color: _gray),
            SizedBox(height: 12),
            Text(
              tr('No to-dos yet'),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: _ink,
              ),
            ),
            SizedBox(height: 6),
            Text(
              tr('Generate key points on a note — anything you still have to do shows up at the top of that section. Tick it and add it here. You can also tap + to add one yourself.'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, height: 1.5, color: _muted),
            ),
          ],
        ),
      ),
    );
  }
}

/// 手动新增待办时填的内容
class _TodoDraft {
  const _TodoDraft({required this.title, this.dueAt, this.place = ''});

  final String title;
  final DateTime? dueAt;
  final String place;
}

/// 底部弹层：标题 + 地点 + 可选时间（新增与编辑共用）
class _AddTodoSheet extends StatefulWidget {
  const _AddTodoSheet({this.initial});

  /// 传了就进编辑模式，字段按这条待办预填
  final TodoItem? initial;

  @override
  State<_AddTodoSheet> createState() => _AddTodoSheetState();
}

class _AddTodoSheetState extends State<_AddTodoSheet> {
  late final _titleCtrl = TextEditingController(text: widget.initial?.title ?? '');
  late final _placeCtrl =
      TextEditingController(text: widget.initial?.location ?? '');
  late DateTime? _due = widget.initial?.dueAt;

  bool get _isEdit => widget.initial != null;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _placeCtrl.dispose();
    super.dispose();
  }

  String get _dueText {
    final d = _due;
    if (d == null) return tr('No time');
    final mm = d.month.toString().padLeft(2, '0');
    final dd = d.day.toString().padLeft(2, '0');
    final hh = d.hour.toString().padLeft(2, '0');
    final mi = d.minute.toString().padLeft(2, '0');
    return '${d.year}-$mm-$dd $hh:$mi';
  }

  Future<void> _pickTime() async {
    final now = DateTime.now();
    final base = _due ?? now;
    final date = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 5),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(base),
    );
    if (time == null || !mounted) return;
    setState(() {
      _due = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  void _save() {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) return;
    Navigator.of(context).pop(
      _TodoDraft(
        title: title,
        dueAt: _due,
        place: _placeCtrl.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _isEdit ? tr('Edit to-do') : tr('Add to-do'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
              ),
              if (_isEdit)
                TextButton(
                  onPressed: () => setState(() => _due = null),
                  child: Text(
                    tr('Clear time'),
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
                ),
              TextButton(
                onPressed: _save,
                child: Text(
                  tr('Save'),
                  style: TextStyle(
                    color: _green,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _titleCtrl,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: tr('What needs to be done'),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _placeCtrl,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              labelText: tr('Place (optional)'),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          InkWell(
            onTap: _pickTime,
            child: Row(
              children: [
                const Icon(Icons.schedule, size: 16, color: _muted),
                const SizedBox(width: 6),
                Text(
                  _dueText,
                  style: const TextStyle(fontSize: 13, color: _muted),
                ),
                const SizedBox(width: 10),
                Text(
                  tr('Set time'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _green,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _green),
              onPressed: _save,
              child: Text(tr('Add to-do')),
            ),
          ),
        ],
      ),
    );
  }
}
