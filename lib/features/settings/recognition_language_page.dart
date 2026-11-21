/// 识别语言选择页：默认跟系统，也可以固定成设备支持的任意一种语言。
///
/// 视觉沿用引导页第 1 页的绿色渐变底；列表用单选圆点 + 全称
/// （English (United States)），不用 en-US 这种简称。
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../recorder/speech_locale.dart';

const _accent = Color(0xFF2E6B5E);
const _ink = Color(0xFF1B1B1B);
const _muted = Color(0xFF7C8A80);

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
            SpeechLocaleStore.fullName(id).toLowerCase().contains(q))
        .toList();
  }

  Future<void> _pick(String? id) async {
    await SpeechLocaleStore.save(id);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F3EA),
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment(-0.13, -1),
            end: Alignment(0.13, 1),
            colors: [Color(0xFFDEEFE6), Color(0xFFF1F3EA), Color(0xFFFAEEDA)],
            stops: [0.0, 0.42, 1.0],
          ),
        ),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 顶部：返回 + 标题
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Row(
                  children: [
                    _BackButton(onTap: () => Navigator.of(context).pop()),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Text(
                        'Recognition language',
                        style: TextStyle(
                          fontSize: 21,
                          height: 1.1,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: _ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 10, 32, 0),
                child: Text(
                  'Words are written down in this language. System follows your iPhone.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: _muted,
                  ),
                ),
              ),

              // 搜索
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Container(
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE3E5DA)),
                  ),
                  child: TextField(
                    onChanged: (v) => setState(() => _query = v),
                    style: const TextStyle(fontSize: 14.5, color: _ink),
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: 'Search language',
                      hintStyle:
                          TextStyle(fontSize: 14.5, color: Color(0xFFA6AFA5)),
                      prefixIcon:
                          Icon(Icons.search_rounded, size: 19, color: _muted),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(vertical: 13),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 14),

              Expanded(
                child: _loading
                    ? const Center(
                        child: CircularProgressIndicator(color: _accent))
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                        children: [
                          // 跟随系统
                          if (_query.trim().isEmpty) ...[
                            _Card(
                              children: [
                                _LanguageTile(
                                  title: 'Follow system language',
                                  subtitle: SpeechLocaleStore.fullName(
                                      Platform.localeName),
                                  icon: Icons.phone_iphone_rounded,
                                  selected: _selected == null,
                                  onTap: () => _pick(null),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                          ],

                          // 全部支持语言
                          _Card(
                            children: [
                              for (var i = 0; i < _filtered.length; i++) ...[
                                if (i > 0) const _Divider(),
                                _LanguageTile(
                                  title: SpeechLocaleStore.fullName(
                                      _filtered[i]),
                                  selected: _selected == _filtered[i],
                                  onTap: () => _pick(_filtered[i]),
                                ),
                              ],
                            ],
                          ),

                          if (!_loading && _filtered.isEmpty)
                            const Padding(
                              padding: EdgeInsets.only(top: 28),
                              child: Center(
                                child: Text(
                                  'No language matches that search.',
                                  style:
                                      TextStyle(fontSize: 13, color: _muted),
                                ),
                              ),
                            ),

                          const Padding(
                            padding: EdgeInsets.fromLTRB(6, 18, 6, 0),
                            child: Text(
                              'The list comes from the speech engine on this device. If your language '
                              'is missing, set the iPhone language to it and keep System selected.',
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.5,
                                color: Color(0xFF8B958C),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 半透明白卡片
class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE6E9DE)),
        boxShadow: [
          BoxShadow(
            color: _accent.withValues(alpha: 0.06),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Column(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(left: 52),
      child: Divider(height: 1, thickness: 1, color: Color(0xFFEDEFE6)),
    );
  }
}

/// 一行语言：单选圆点 + 全称
class _LanguageTile extends StatelessWidget {
  const _LanguageTile({
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.icon,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          color: selected
              ? _accent.withValues(alpha: 0.09)
              : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              _RadioDot(selected: selected),
              const SizedBox(width: 12),
              if (icon != null) ...[
                Icon(icon, size: 17, color: selected ? _accent : _muted),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.25,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: _ink,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: _muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (selected)
                const Icon(Icons.check_rounded, size: 17, color: _accent),
            ],
          ),
        ),
      ),
    );
  }
}

class _RadioDot extends StatelessWidget {
  const _RadioDot({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 21,
      height: 21,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white,
        border: Border.all(
          color: selected ? _accent : const Color(0xFFCBCBBF),
          width: selected ? 2 : 1.3,
        ),
      ),
      child: selected
          ? Center(
              child: Container(
                width: 9,
                height: 9,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: _accent,
                ),
              ),
            )
          : null,
    );
  }
}

class _BackButton extends StatelessWidget {
  const _BackButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.78),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFFDFE3D8)),
        ),
        child: const Icon(Icons.arrow_back_ios_new_rounded,
            size: 15, color: _ink),
      ),
    );
  }
}
