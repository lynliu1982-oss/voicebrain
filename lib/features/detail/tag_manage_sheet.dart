/// 标签管理面板（缺陷表第 26 条）。
///
/// 用户要求：
/// - 全部标签那一栏默认有「工作」「生活」两个
/// - 右边有个「+」
/// - 可以自己加标签、也可以删标签
///
/// 删除标签只是把标签摘掉，**不会删任何录音**。
library;

import 'package:flutter/material.dart' hide Text;
import '../../i18n/ttext.dart';

import '../../data/recording_repository.dart';
import '../../i18n/strings.dart';

const _muted = Color(0xFF8A8A85);
const _ink = Color(0xFF1D1D1B);
const _green = Color(0xFF2E6B5E);

/// 弹出标签管理面板。有改动返回 true。
Future<bool?> showTagManageSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => const TagManageSheet(),
  );
}

class TagManageSheet extends StatefulWidget {
  const TagManageSheet({super.key});

  @override
  State<TagManageSheet> createState() => _TagManageSheetState();
}

class _TagManageSheetState extends State<TagManageSheet> {
  final _repo = RecordingRepository();
  final _ctrl = TextEditingController();

  List<String> _tags = const [];
  bool _loading = true;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final list = await _repo.tagDefs();
    if (!mounted) return;
    setState(() {
      _tags = list;
      _loading = false;
    });
  }

  Future<void> _add() async {
    final t = _ctrl.text.trim();
    if (t.isEmpty) return;
    if (_tags.contains(t)) {
      _ctrl.clear();
      return;
    }
    await _repo.addTag(t);
    _ctrl.clear();
    _changed = true;
    await _load();
  }

  Future<void> _remove(String t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete tag "$t"?'),
        content: const Text('Only this category is removed. None of your recordings are deleted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _repo.removeTag(t);
    _changed = true;
    await _load();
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
                'Manage tags',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              const Text(
                'Add the categories you use; you can delete them anytime.',
                style: TextStyle(fontSize: 12, color: _muted),
              ),
              const SizedBox(height: 16),

              // 新加标签
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      decoration: InputDecoration(
                        hintText: tr('New tag, e.g. "Meeting" or "Idea"'),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _add(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _add,
                    child: const Text('Add'),
                  ),
                ],
              ),

              const SizedBox(height: 18),
              const Text(
                'All tags',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _muted,
                ),
              ),
              const SizedBox(height: 10),

              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_tags.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'No tags yet',
                    style: TextStyle(fontSize: 13, color: _muted),
                  ),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _tags.map((t) {
                    return InputChip(
                      label: Text(t),
                      backgroundColor: const Color(0xFFEAF0ED),
                      labelStyle: const TextStyle(
                        fontSize: 13,
                        color: _green,
                        fontWeight: FontWeight.w600,
                      ),
                      deleteIconColor: _green,
                      deleteButtonTooltipMessage: 'Delete',
                      onDeleted: () => _remove(t),
                    );
                  }).toList(),
                ),

              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(_changed),
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
