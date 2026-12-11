/// 手动改日记：进到这个页面改标题和正文，保存回原卡。
library;

import 'package:flutter/material.dart' hide Text;
import '../../../i18n/ttext.dart';

import '../../data/diary_repository.dart';
import '../../i18n/strings.dart';

const _ink = Color(0xFF1C1C1A);
const _muted = Color(0xFF8A8A85);
const _cream = Color(0xFFFAF7EF);
const _green = Color(0xFF1F6F52);

class DiaryEditPage extends StatefulWidget {
  const DiaryEditPage({super.key, required this.entry});

  final DiaryEntry entry;

  @override
  State<DiaryEditPage> createState() => _DiaryEditPageState();
}

class _DiaryEditPageState extends State<DiaryEditPage> {
  late final TextEditingController _titleCtrl =
      TextEditingController(text: widget.entry.title);
  late final TextEditingController _bodyCtrl =
      TextEditingController(text: widget.entry.content);
  bool _saving = false;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    await DiaryRepository().update(
      id: widget.entry.id,
      title: _titleCtrl.text.trim(),
      content: _bodyCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _cream,
      appBar: AppBar(
        backgroundColor: _cream,
        elevation: 0,
        foregroundColor: _ink,
        title: Text(trArgs('Edit · {0}', [widget.entry.dayLabel])),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(
              _saving ? tr('Saving…') : tr('Save'),
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: _green,
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 40),
        children: [
          TextField(
            controller: _titleCtrl,
            decoration: InputDecoration(
              labelText: tr('Title'),
              labelStyle: TextStyle(color: _muted),
            ),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _bodyCtrl,
            minLines: 12,
            maxLines: null,
            keyboardType: TextInputType.multiline,
            decoration: InputDecoration(
              labelText: tr('Diary'),
              labelStyle: TextStyle(color: _muted),
              alignLabelWithHint: true,
            ),
            style: const TextStyle(fontSize: 15, height: 1.7),
          ),
        ],
      ),
    );
  }
}
