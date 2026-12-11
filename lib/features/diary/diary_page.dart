/// 日记页：一天一张卡，默认显示「今日未写日记」。
///
/// 每张卡右上：绿铅笔 +「AI write diary」，点了让模型写（每天最多 3 次，后写覆盖）；
/// 有内容时下面多一行「Edit my own diary」+ 钢笔（蓝色），点进去手动改文字。
/// 正文折叠只露两行，点卡片任意位置展开，再点收回。
library;

import 'package:flutter/material.dart' hide Text;
import '../../../i18n/strings.dart';
import '../../../i18n/ttext.dart';

import '../../data/diary_repository.dart';
import '../paywall/ai_gate.dart';
import 'diary_edit_page.dart';
import 'diary_service.dart';

const _ink = Color(0xFF1C1C1A);
const _muted = Color(0xFF8A8A85);
const _cream = Color(0xFFFAF7EF);
const _green = Color(0xFF1F6F52);
const _blue = Color(0xFF1E6FD9);
const _line = Color(0xFFE7E3D8);

class DiaryPage extends StatefulWidget {
  const DiaryPage({super.key});

  @override
  State<DiaryPage> createState() => _DiaryPageState();
}

class _DiaryPageState extends State<DiaryPage> {
  final _repo = DiaryRepository();
  List<DiaryEntry> _items = const [];
  bool _loading = true;

  /// 正在写哪一天（'YYYY-MM-DD'）
  String? _writingDay;

  /// 顶部筛选：年（默认当年） / 月（默认当月） / 日（默认空 = 不限）
  int? _year;
  int? _month;
  int? _day;

  /// 年份只给近五年（含当年），倒序
  List<int> get _yearOptions {
    final y = _today.year;
    return List<int>.generate(5, (i) => y - i);
  }

  DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _year = now.year;
    _month = now.month;
    _day = null;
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

  Future<void> _write(DateTime day) async {
    final key = DiaryService.key(day);
    if (_writingDay != null) return;

    // 日记生成也走同一套额度与订阅闸门
    final ok = await ensureAiAccess(context);
    if (!mounted) return;
    if (!ok) return;

    setState(() => _writingDay = key);

    final result = await DiaryService.write(day);
    if (!mounted) return;
    setState(() => _writingDay = null);
    await _load();
    if (!mounted) return;

    final text = switch (result) {
      DiaryWriteResult.written => tr('Diary written'),
      DiaryWriteResult.limitReached =>
        tr('Limit reached — 3 writes per day (later writes replace earlier ones)'),
      DiaryWriteResult.noNotes => tr('No notes on this day to write from'),
      DiaryWriteResult.failed => tr('Could not write the diary, try again'),
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  Future<void> _edit(DiaryEntry entry) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => DiaryEditPage(entry: entry)),
    );
    if (saved == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final todayKey = DiaryService.key(_today);

    // 三个筛选列：年 / 月 / 日；为 null 表示该项不限（全部时间）
    final filtered = <DiaryEntry>[];
    for (final e in _items) {
      final parts = e.day.split('-');
      final y = int.tryParse(parts.isNotEmpty ? parts[0] : '');
      final m = int.tryParse(parts.length > 1 ? parts[1] : '');
      final d = int.tryParse(parts.length > 2 ? parts[2] : '');
      if (_year != null && y != _year) continue;
      if (_month != null && m != _month) continue;
      if (_day != null && d != _day) continue;
      filtered.add(e);
    }
    // 按日期倒序（同一天只可能有一条）
    filtered.sort((a, b) => b.day.compareTo(a.day));

    final showToday = _matches(_today);
    DiaryEntry? todayEntry;
    for (final e in filtered) {
      if (e.day == todayKey) {
        todayEntry = e;
        break;
      }
    }

    return Scaffold(
      backgroundColor: _cream,
      appBar: AppBar(
        backgroundColor: _cream,
        elevation: 0,
        foregroundColor: _ink,
        title: Text(tr('Diary')),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 40),
              children: [
                _DateFilter(
                  years: _yearOptions,
                  months: List<int>.generate(12, (i) => i + 1),
                  days: List<int>.generate(31, (i) => i + 1),
                  year: _year,
                  month: _month,
                  day: _day,
                  onYear: (v) => setState(() => _year = v),
                  onMonth: (v) => setState(() => _month = v),
                  onDay: (v) => setState(() => _day = v),
                ),
                const SizedBox(height: 14),

                if (showToday)
                  _DiaryCard(
                    date: _today,
                    entry: todayEntry,
                    isToday: true,
                    busy: _writingDay == todayKey,
                    onWrite: () => _write(_today),
                    onEdit: () {
                      final e = todayEntry;
                      if (e != null) _edit(e);
                    },
                  ),

                for (final e in filtered)
                  if (e.day != todayKey) ...[
                    const SizedBox(height: 14),
                    _DiaryCard(
                      date: DateTime.tryParse(e.day) ?? _today,
                      entry: e,
                      busy: _writingDay == e.day,
                      onWrite: () => _write(DateTime.tryParse(e.day) ?? _today),
                      onEdit: () => _edit(e),
                    ),
                  ],

                if (!showToday && filtered.isEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: 40),
                    child: Center(
                      child: Text(
                        tr('No diary on this date'),
                        style: TextStyle(fontSize: 13, color: _muted),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  /// 某个日期是否落在当前筛选条件内
  bool _matches(DateTime d) {
    if (_year != null && d.year != _year) return false;
    if (_month != null && d.month != _month) return false;
    if (_day != null && d.day != _day) return false;
    return true;
  }
}

/// 顶部三列日期筛选：年 / 月 / 日，空 = 全部时间
class _DateFilter extends StatelessWidget {
  const _DateFilter({
    required this.years,
    required this.months,
    required this.days,
    required this.year,
    required this.month,
    required this.day,
    required this.onYear,
    required this.onMonth,
    required this.onDay,
  });

  final List<int> years;
  final List<int> months;
  final List<int> days;
  final int? year;
  final int? month;
  final int? day;
  final ValueChanged<int?> onYear;
  final ValueChanged<int?> onMonth;
  final ValueChanged<int?> onDay;

  @override
  Widget build(BuildContext context) {
    // 下拉菜单最多占屏幕一半，超出滚动
    final menuHeight = MediaQuery.of(context).size.height * 0.5;
    return Row(
      children: [
        Expanded(
          child: _col(
            value: year,
            hint: 'Year',
            allLabel: tr('All'),
            items: years,
            menuHeight: menuHeight,
            onChanged: onYear,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _col(
            value: month,
            hint: 'Month',
            allLabel: tr('All Month'),
            items: months,
            menuHeight: menuHeight,
            onChanged: onMonth,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _col(
            value: day,
            hint: 'Day',
            allLabel: tr('All Days'),
            items: days,
            menuHeight: menuHeight,
            onChanged: onDay,
          ),
        ),
      ],
    );
  }

  Widget _col({
    required int? value,
    required String hint,
    required String allLabel,
    required List<int> items,
    required double menuHeight,
    required ValueChanged<int?> onChanged,
  }) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _line),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int?>(
          value: value,
          isExpanded: true,
          menuMaxHeight: menuHeight,
          icon: const Icon(Icons.expand_more, size: 16, color: _muted),
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: _ink,
          ),
          hint: Text(hint, style: const TextStyle(fontSize: 13, color: _muted)),
          items: [
            DropdownMenuItem<int?>(
              value: null,
              child: Text(
                allLabel,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: _muted,
                ),
              ),
            ),
            for (final i in items)
              DropdownMenuItem<int?>(value: i, child: Text('$i')),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _DiaryCard extends StatefulWidget {
  const _DiaryCard({
    required this.date,
    required this.entry,
    required this.busy,
    required this.onWrite,
    required this.onEdit,
    this.isToday = false,
  });

  final DateTime date;
  final DiaryEntry? entry;
  final bool busy;
  final VoidCallback onWrite;
  final VoidCallback onEdit;
  final bool isToday;

  @override
  State<_DiaryCard> createState() => _DiaryCardState();
}

class _DiaryCardState extends State<_DiaryCard> {
  /// 折叠时只露两行，点整张卡展开，再点收回
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final hasContent = e != null && e.content.trim().isNotEmpty;
    final used = e?.writes ?? 0;
    final left = kDiaryWritesPerDay - used;

    final label = widget.isToday
        ? trArgs('Today · {0}', [_dayLabel(widget.date)])
        : trArgs('{0} · {1}', [
            e?.dayLabel ?? _dayLabel(widget.date),
            e?.weekdayLabel ?? '',
          ]);

    final meta = hasContent
        ? trArgs('{0} notes · {1} of {2} writes left',
            [e.sourceCount, left, kDiaryWritesPerDay])
        : trArgs('Not written yet · {0} of {1} writes left',
            [left, kDiaryWritesPerDay]);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: hasContent ? () => setState(() => _expanded = !_expanded) : null,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(18, 12, 14, 16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: hasContent || widget.isToday
                              ? _green
                              : _muted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        meta,
                        style: const TextStyle(fontSize: 11, color: _muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // 绿铅笔 + AI write diary
                _CardAction(
                  icon: Icons.edit_outlined,
                  label: tr('AI write diary'),
                  color: left <= 0 ? _muted : _green,
                  busy: widget.busy,
                  enabled: !widget.busy && left > 0,
                  onTap: widget.onWrite,
                ),
              ],
            ),

            // 有日记才显示：钢笔 + Edit my own diary（蓝色，与 AI write diary 右对齐）
            if (hasContent) ...[
              const SizedBox(height: 2),
              Align(
                alignment: Alignment.centerRight,
                child: _CardAction(
                  icon: Icons.create_outlined,
                  label: tr('Edit my own diary'),
                  color: _blue,
                  iconSize: 13,
                  fontSize: 11.5,
                  onTap: widget.onEdit,
                ),
              ),
            ],

            const SizedBox(height: 8),
            if (hasContent)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (e.title.trim().isNotEmpty) ...[
                    Text(
                      e.title,
                      style: const TextStyle(
                        fontSize: 18,
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOut,
                    alignment: Alignment.topCenter,
                    child: _expanded
                        ? Text(
                            e.content,
                            style: const TextStyle(
                              fontSize: 14.5,
                              height: 1.75,
                              color: _ink,
                            ),
                          )
                        : SizedBox(
                            height: _collapsedBodyHeight,
                            child: ClipRect(
                              child: OverflowBox(
                                maxHeight: double.infinity,
                                alignment: Alignment.topCenter,
                                child: Text(
                                  e.content,
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    height: 1.75,
                                    color: _ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ],
              )
            else
              Text(
                widget.isToday
                    ? tr('Tap “AI write diary” to write today’s diary.')
                    : tr('Tap “AI write diary” to write this day’s diary.'),
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: _muted,
                  fontStyle: FontStyle.italic,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 折叠时露出的高度（约两行）
  static const _collapsedBodyHeight = 52.0;

  static String _dayLabel(DateTime d) {
    final months = [
      tr('Jan'), tr('Feb'), tr('Mar'), tr('Apr'), tr('May'), tr('Jun'),
      tr('Jul'), tr('Aug'), tr('Sep'), tr('Oct'), tr('Nov'), tr('Dec'),
    ];
    return trArgs('{0} {1}', [months[(d.month - 1).clamp(0, 11)], '${d.day}']);
  }
}

/// 卡片上的一行小动作：图标 + 文字（自绘，避免按钮自带内边距把行撑开）
class _CardAction extends StatelessWidget {
  const _CardAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.busy = false,
    this.enabled = true,
    this.iconSize = 17,
    this.fontSize = 12,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool busy;
  final bool enabled;
  final double iconSize;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              SizedBox(
                width: iconSize,
                height: iconSize,
                child: const CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(icon, size: iconSize, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
