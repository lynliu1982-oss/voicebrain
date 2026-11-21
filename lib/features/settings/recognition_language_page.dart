/// 识别语言选择页：默认跟系统，也可以固定成设备支持的任意一种语言。
///
/// 为什么单独一页：可选项是苹果返回的整套支持语言（几十种），塞在设置页里
/// 会太长，也容易误触。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../recorder/speech_locale.dart';

class RecognitionLanguagePage extends StatefulWidget {
  const RecognitionLanguagePage({super.key});

  @override
  State<RecognitionLanguagePage> createState() =>
      _RecognitionLanguagePageState();
}

class _RecognitionLanguagePageState extends State<RecognitionLanguagePage> {
  String? _selected;
  List<String> _locales = const [];
  String _query = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _selected = SpeechLocaleStore.current;
    unawaited(_load());
  }

  Future<void> _load() async {
    final list = await SpeechLocaleStore.supported();
    if (!mounted) return;
    setState(() {
      _locales = list;
      _loading = false;
    });
  }

  List<String> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _locales;
    return _locales
        .where((id) =>
            id.toLowerCase().contains(q) ||
            SpeechLocaleStore.displayName(id, id).toLowerCase().contains(q))
        .toList();
  }

  Future<void> _pick(String? id) async {
    await SpeechLocaleStore.save(id);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Recognition language')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '搜索 / Search',
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    children: [
                      // 跟系统
                      if (_query.trim().isEmpty)
                        ListTile(
                          leading: Icon(Icons.phone_iphone, color: scheme.primary),
                          title: const Text('跟系统 / System'),
                          subtitle: const Text(
                              'Follow your phone language (default)'),
                          trailing: _selected == null
                              ? Icon(Icons.check, color: scheme.primary)
                              : null,
                          onTap: () => _pick(null),
                        ),
                      const Divider(height: 1),
                      for (final id in _filtered)
                        ListTile(
                          title: Text(
            SpeechLocaleStore.displayName(id, id),
                            style: const TextStyle(fontSize: 14),
                          ),
                          trailing: _selected == id
                              ? Icon(Icons.check, color: scheme.primary)
                              : null,
                          onTap: () => _pick(id),
                        ),
                      const SizedBox(height: 24),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          'List comes from the speech engine on this device. '
                          'If your language is missing, set the phone language '
                          'to it and leave this on System.',
                          style:
                              TextStyle(fontSize: 12, color: scheme.outline),
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
