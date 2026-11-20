/// 【临时诊断页】语音识别能力自检 —— 排查"转写不出字"的根因。
///
/// 用途：按用户要求做两个实验，拿到真实数据后再决定技术路线。
/// 排查完可以整个删掉，不影响主流程。
///
/// 测试 A：列出系统支持的全部识别语言（有没有中文？）
/// 测试 B：**只开识别、不录音**，对着手机说话，看能不能出正常文字
///         （如果能出 → 说明"边录边识别抢麦克风"是根因）
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';

class SpeechDiagnosticsPage extends StatefulWidget {
  const SpeechDiagnosticsPage({super.key});

  @override
  State<SpeechDiagnosticsPage> createState() => _SpeechDiagnosticsPageState();
}

class _SpeechDiagnosticsPageState extends State<SpeechDiagnosticsPage> {
  final _speech = SpeechToText();
  final _log = <String>[];

  bool _initOk = false;
  bool _listening = false;
  String _liveText = '';
  List<LocaleName> _locales = const [];
  String _currentStatus = '-';
  String? _lastError;

  @override
  void dispose() {
    _speech.cancel();
    super.dispose();
  }

  void _append(String line) {
    final t = DateTime.now();
    final ts = '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}:'
        '${t.second.toString().padLeft(2, '0')}';
    setState(() => _log.insert(0, '[$ts] $line'));
  }

  // ─────────────────── 测试 A：初始化 + 语言列表 ───────────────────

  Future<void> _runTestA() async {
    _append('--- 测试 A 开始 ---');
    try {
      final ok = await _speech.initialize(
        onError: (e) {
          _append('ERROR 回调: ${e.errorMsg} '
              '(permanent=${e.permanent})');
          setState(() => _lastError = e.errorMsg);
        },
        onStatus: (s) {
          _append('状态回调: $s');
          setState(() => _currentStatus = s);
        },
        debugLogging: true,
      );
      setState(() => _initOk = ok);
      _append('initialize() 返回: $ok');

      if (!ok) {
        _append('❌ 识别服务初始化失败，后面的测试没意义');
        return;
      }

      final locales = await _speech.locales();
      setState(() => _locales = locales);
      _append('locales() 返回 ${locales.length} 个：');
      for (final l in locales) {
        _append('   ${l.localeId}  (${l.name})');
      }

      final hasZh = locales.any((l) {
        final id = l.localeId.toLowerCase();
        return id.startsWith('zh') || id.contains('cmn');
      });
      _append(hasZh ? '✅ 找到中文识别语言' : '❌ 没有中文识别语言！');
    } catch (e) {
      _append('❌ 异常: $e');
    }
  }

  // ─────────────────── 测试 B：只识别，不录音 ───────────────────

  Future<void> _runTestB() async {
    if (!_initOk) {
      _append('请先跑测试 A');
      return;
    }
    _append('--- 测试 B 开始（只识别，不录音）---');
    _liveText = '';

    // 优先中文，其次任何含 zh 的，最后交给系统默认
    String? locale;
    for (final cand in const ['zh_CN', 'zh-CN', 'cmn_Hans_CN']) {
      for (final l in _locales) {
        if (l.localeId == cand) {
          locale = l.localeId;
          break;
        }
      }
      if (locale != null) break;
    }
    if (locale == null) {
      for (final l in _locales) {
        if (l.localeId.toLowerCase().contains('zh')) {
          locale = l.localeId;
          break;
        }
      }
    }
    _append('使用的语言: ${locale ?? "系统默认"}');

    setState(() => _listening = true);

    try {
      await _speech.listen(
        onResult: (r) {
          setState(() => _liveText = r.recognizedWords);
          _append('结果(final=${r.finalResult}): "${r.recognizedWords}"');
        },
        listenOptions: SpeechListenOptions(
          partialResults: true,
          cancelOnError: false,
          listenMode: ListenMode.dictation,
          localeId: locale,
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 5),
        ),
      );
      _append('listen() 已调用，请现在对着手机说一句中文');
    } catch (e) {
      _append('❌ listen 异常: $e');
      setState(() => _listening = false);
    }
  }

  Future<void> _stopB() async {
    await _speech.stop();
    setState(() => _listening = false);
    _append('已停止。最终文字: "$_liveText"');
    _append(_liveText.trim().isEmpty
        ? '❌ 没识别到任何字'
        : '✅ 识别到内容，长度 ${_liveText.trim().length}');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('语音识别诊断（临时）')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: _runTestA,
                        child: const Text('测试 A：查语言'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: _listening ? _stopB : _runTestB,
                        style: FilledButton.styleFrom(
                          backgroundColor:
                              _listening ? scheme.error : null,
                        ),
                        child: Text(_listening ? '停止' : '测试 B：只识别'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest
                        .withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('初始化: ${_initOk ? "成功" : "未执行/失败"}',
                          style: const TextStyle(fontSize: 13)),
                      Text('状态: $_currentStatus',
                          style: const TextStyle(fontSize: 13)),
                      Text('语言数: ${_locales.length}',
                          style: const TextStyle(fontSize: 13)),
                      if (_lastError != null)
                        Text('最后错误: $_lastError',
                            style: TextStyle(
                                fontSize: 13, color: scheme.error)),
                      const SizedBox(height: 8),
                      Text(
                        _liveText.isEmpty ? '（识别中文字显示在这里）' : _liveText,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: _liveText.isEmpty
                              ? scheme.outline
                              : scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: _log.length,
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  _log[i],
                  style: const TextStyle(
                      fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
