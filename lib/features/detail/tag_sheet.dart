/// 标签编辑面板（缺陷表第 23 条）。
///
/// 用户要求：能分类管理，加标签、新建标签。
///
/// 做法：一条录音可以挂多个标签，标签存在录音自己那一行里。
/// 新建标签就是直接输入一个新词；已有的标签点一下就能取消。
library;

import 'package:flutter/material.dart' hide Text;
import '../../../i18n/ttext.dart';
import '../../i18n/strings.dart';

const _muted = Color(0xFF8A8A85);
const _ink = Color(0xFF1D1D1B);
const _green = Color(0xFF2E6B5E);

/// 弹出标签编辑面板。返回新的标签列表；用户取消返回 null。
Future<List<String>?> showTagSheet(
  BuildContext context, {
  required List<String> current,
  required List<String> allTags,
}) {
  return showModalBottomSheet<List<String>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _TagSheet(current: current, allTags: allTags),
  );
}

class _TagSheet extends StatefulWidget {
  const _TagSheet({required this.current, required this.allTags});

  final List<String> current;
  final List<String> allTags;

  @override
  State<_TagSheet> createState() => _TagSheetState();
}

class _TagSheetState extends State<_TagSheet> {
  late List<String> _selected = List<String>.from(widget.current);
  late final TextEditingController _ctrl = TextEditingController();
  late List<String> _pool = List<String>.from(widget.allTags);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _toggle(String tag) {
    setState(() {
      if (_selected.contains(tag)) {
        _selected.remove(tag);
      } else {
        _selected.add(tag);
      }
    });
  }

  void _addNew() {
    final t = _ctrl.text.trim();
    if (t.isEmpty) return;
    setState(() {
      if (!_pool.contains(t)) _pool = [..._pool, t];
      if (!_selected.contains(t)) _selected.add(t);
      _ctrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0DCD2),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Tags',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              const Text(
                'Tag this note to find it faster later.',
                style: TextStyle(fontSize: 12, color: _muted),
              ),
              const SizedBox(height: 16),

              // 新建标签
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      decoration: InputDecoration(
                        hintText: tr('New tag, e.g. "Work" or "Meeting"'),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _addNew(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _addNew,
                    child: const Text('Add'),
                  ),
                ],
              ),

              if (_pool.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text(
                  'Existing tags',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _muted,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _pool.map((t) {
                    final on = _selected.contains(t);
                    return FilterChip(
                      label: Text(t),
                      selected: on,
                      selectedColor: _green.withValues(alpha: 0.15),
                      checkmarkColor: _green,
                      labelStyle: TextStyle(
                        fontSize: 13,
                        color: on ? _green : _ink,
                        fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                      ),
                      onSelected: (_) => _toggle(t),
                    );
                  }).toList(),
                ),
              ],

              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(_selected),
                      child: const Text('Save'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
