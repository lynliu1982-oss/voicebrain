/// 转录稿编辑页（全屏）。
///
/// 为什么必须有：转写出错、识别失败、或者用户想补充内容，都得能改。
/// 改完的内容会写回数据库，列表页预览、AI 检索都会跟着用新内容。
library;

import 'package:flutter/material.dart' hide Text;
import '../../i18n/strings.dart';
import '../../../i18n/ttext.dart';

class TranscriptEditorPage extends StatefulWidget {
  const TranscriptEditorPage({
    super.key,
    required this.initialText,
    required this.title,
  });

  final String initialText;
  final String title;

  @override
  State<TranscriptEditorPage> createState() => _TranscriptEditorPageState();
}

class _TranscriptEditorPageState extends State<TranscriptEditorPage> {
  late final TextEditingController _ctrl;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialText);
    _ctrl.addListener(_onChanged);
  }

  void _onChanged() {
    final changed = _ctrl.text != widget.initialText;
    if (changed != _dirty) {
      setState(() => _dirty = changed);
    }
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onChanged);
    _ctrl.dispose();
    super.dispose();
  }

  void _save() {
    Navigator.of(context).pop(_ctrl.text);
  }

  Future<void> _confirmDiscard() async {
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('Your changes are not saved yet.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Edit transcript'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: _confirmDiscard,
          ),
          actions: [
            TextButton(
              onPressed: _dirty ? _save : null,
              child: Text(
                'Save',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: _dirty ? scheme.primary : scheme.outline,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.outline,
                        ),
                      ),
                    ),
                    Text(
                      trArgs('{0} chars', [_ctrl.text.length]),
                      style: TextStyle(fontSize: 12, color: scheme.outline),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  child: TextField(
                    controller: _ctrl,
                    autofocus: widget.initialText.isEmpty,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    keyboardType: TextInputType.multiline,
                    style: const TextStyle(fontSize: 16, height: 1.6),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      hintText: widget.initialText.isEmpty
                          ? 'No text here yet. Type or paste the content.'
                          : null,
                      hintStyle: TextStyle(
                        fontSize: 15,
                        color: scheme.outline,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
