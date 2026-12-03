/// AI 问答链路的调试追踪。
///
/// 需求：在手机上实测时，**每一步的真实返回值都要能看到**，
/// 而不是只看最终答案。
///
/// 这个文件**不改动正常问答流程**，而是按同样的四步走一遍，
/// 把每一步的原始数据都留下来：
///
///   Step 1 · 提关键词（发给模型的 prompt + 模型原始返回 + 解析结果）
///   Step 2 · 本地检索（检索词、命中条数、每条原文、最终选中哪几条）
///   Step 3 · 提交给大模型（完整 prompt + 请求参数，key 打码）
///   Step 4 · 模型返回（状态码 + 原始 JSON + 抽取文本 + 出处映射）
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../ai/ai_client.dart';
import '../../ai/ai_config.dart';
import '../../ai/ai_qa_service.dart';
import '../../ai/local_search.dart';
import '../../data/device_key_service.dart';
import '../../data/recording_repository.dart';

/// 单个步骤的执行结果。
class DebugStepResult {
  DebugStepResult({
    required this.title,
    required this.fields,
    this.error,
    this.failed = false,
  });

  /// 步骤标题，如 "Step 1 · LLM 返回的关键词"
  final String title;

  /// 要展示的字段（顺序即展示顺序）。值都是原始文本，界面上可选中复制。
  final List<DebugField> fields;

  /// 失败时的完整报错
  final String? error;

  final bool failed;
}

/// 一个展示字段。
class DebugField {
  const DebugField(this.label, this.value, {this.monospace = false});

  final String label;
  final String value;

  /// 是否等宽字体（JSON、prompt 原文之类）
  final bool monospace;
}

/// 整次调试的结果。
class AiDebugReport {
  AiDebugReport({required this.question, required this.steps});

  final String question;
  final List<DebugStepResult> steps;

  /// 把所有步骤拼成一段可复制的纯文本
  String toPlainText() {
    final buf = StringBuffer();
    buf.writeln('===== AI 问答链路调试报告 =====');
    buf.writeln('问题：$question');
    buf.writeln('时间：${DateTime.now().toIso8601String()}');
    buf.writeln('模型：${AiConfig.model}');
    buf.writeln('接口：${AiConfig.apiBaseUrl}');
    buf.writeln();

    for (final step in steps) {
      buf.writeln('───────── ${step.title} ─────────');
      if (step.failed) {
        buf.writeln('【失败】');
        buf.writeln(step.error ?? '（无错误详情）');
        buf.writeln();
        // 失败就停在这里，后面没执行的步骤不再输出
        break;
      }
      for (final f in step.fields) {
        buf.writeln('▸ ${f.label}');
        buf.writeln(f.value);
        buf.writeln();
      }
    }
    return buf.toString();
  }
}

class AiDebugService {
  AiDebugService({AiClient? client, RecordingRepository? repo})
      : _client = client ?? AiClient(),
        _repo = repo ?? RecordingRepository();

  final AiClient _client;
  final RecordingRepository _repo;

  /// 打码后的设备钥匙（只显示前 8 位），用于展示请求头
  static String maskedKey = '(未读取)';

  /// 跑完整四步。任何一步失败就返回（不静默继续）。
  ///
  /// [onStep] 每完成一步回调一次，界面可以逐步渲染。
  Future<AiDebugReport> run(
    String question, {
    void Function(AiDebugReport) ? onStep,
  }) async {
    final steps = <DebugStepResult>[];
    AiDebugReport report() => AiDebugReport(question: question, steps: steps);

    // 先读一次本机设备钥匙，请求头展示用（只显示前 8 位）
    maskedKey = DeviceKeyService.mask(
      await DeviceKeyService.instance.deviceKey(),
    );

    // ══════════ Step 1 · 提关键词 ══════════
    final s1Watch = Stopwatch()..start();
    final extractMessages = <Map<String, String>>[
      {'role': 'system', 'content': AiQaService.extractSystemPrompt},
      {'role': 'user', 'content': question},
    ];

    final raw1 = await _client.chatRaw(extractMessages, jsonMode: true);
    s1Watch.stop();
    final s1Ms = s1Watch.elapsedMilliseconds;

    if (!raw1.ok) {
      steps.add(DebugStepResult(
        title: 'Step 1 · LLM 返回的关键词',
        failed: true,
        error: 'HTTP ${raw1.statusCode}\n\n${raw1.rawJson}',
        fields: [
          DebugField('耗时', '$s1Ms ms'),
          DebugField('发给模型的请求（system + user）',
              _formatMessages(extractMessages), monospace: true),
        ],
      ));
      onStep?.call(report());
      return report();
    }

    final rawReturn1 = raw1.extractedContent!;
    final query = _parseQuery(rawReturn1, question);
    final usedFallback = _lastParseFellBack;

    steps.add(DebugStepResult(
      title: 'Step 1 · LLM 返回的关键词',
      fields: [
        DebugField('用户问题（原句，未加工）', question),
        DebugField('耗时', '$s1Ms ms'),
        DebugField('发给模型的 prompt（原文）',
            _formatMessages(extractMessages),
            monospace: true),
        DebugField('模型返回的原始字符串（未美化）', rawReturn1, monospace: true),
        DebugField('解析出的关键词', query.keywords.isEmpty
            ? '（空）'
            : query.keywords.map((k) => '· $k').join('\n')),
        DebugField('解析出的时间提示', (query.timeHint ?? '').isEmpty
            ? '（无）'
            : query.timeHint!),
        DebugField('解析出的人物', query.people.isEmpty
            ? '（无）'
            : query.people.map((p) => '· $p').join('\n')),
        DebugField(
            '是否退化为本地分词',
            usedFallback ? '是（JSON 解析失败，改用问题本身拆词）' : '否'),
        DebugField('HTTP 状态码', '${raw1.statusCode}'),
      ],
    ));
    onStep?.call(report());

    // ══════════ Step 2 · 本地检索 ══════════
    final s2Watch = Stopwatch()..start();
    final all = await _repo.allTranscribed();

    // 和正常流程完全一样：限制取 5 条
    final allHits = LocalSearch.search(all, query, limit: 999);
    final selected = allHits.take(AiConfig.maxSnippets).toList();
    final dropped = allHits.skip(AiConfig.maxSnippets).toList();
    s2Watch.stop();

    steps.add(DebugStepResult(
      title: 'Step 2 · 本地搜索结果',
      fields: [
        DebugField('耗时', '${s2Watch.elapsedMilliseconds} ms'),
        DebugField('检索逻辑', _describeSearchLogic(query)),
        DebugField('本地可检索的转录稿总数', '${all.length} 条'),
        DebugField('命中条数', '${allHits.length} 条'),
        DebugField(
          '最终喂给模型的',
          selected.isEmpty
              ? '（0 条 —— 后续步骤不会发问）'
              : '前 ${selected.length} 条（上限 ${AiConfig.maxSnippets}）',
        ),
        DebugField(
          '被丢弃的',
          dropped.isEmpty
              ? '（无）'
              : '${dropped.length} 条（超出上限）',
        ),
        DebugField('选中片段详情（只列标题）',
            _formatSnippets(selected, selected: true),
            monospace: true),
        if (dropped.isNotEmpty)
          DebugField('丢弃片段详情（只列标题，前 5 条）',
              _formatSnippets(dropped.take(5).toList(), selected: false),
              monospace: true),
      ],
    ));
    onStep?.call(report());

    // 没有命中：后面的步骤没意义，明确停在这里
    if (selected.isEmpty) {
      steps.add(DebugStepResult(
        title: 'Step 3 · 提交给大模型的内容',
        failed: true,
        error: '本地检索没有命中任何片段，正常流程到此结束、直接告诉用户「没有找到相应笔记」，'
            '不会调用大模型。\n\n'
            '可能原因：\n'
            '· 没有任何录音有转录稿\n'
            '· 关键词和转录稿内容不匹配\n'
            '建议：去设置页「测试数据」填入示例文本后再试。',
        fields: [
          DebugField('检索关键词', query.keywords.join('、')),
        ],
      ));
      onStep?.call(report());
      return report();
    }

    // ══════════ Step 3 · 提交给大模型 ══════════
    final s3Watch = Stopwatch()..start();
    final answerMessages = <Map<String, String>>[
      {'role': 'system', 'content': AiQaService.answerSystemPrompt},
      {
        'role': 'user',
        'content': AiQaService.buildAnswerUserMessage(question, selected),
      },
    ];
    final requestBody = AiClient.buildBody(answerMessages);

    final raw2 = await _client.chatRaw(answerMessages);
    s3Watch.stop();

    // 请求参数打码展示
    final bodyForDisplay = Map<String, Object>.from(requestBody);
    final headersForDisplay = {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $maskedKey',
    };

    steps.add(DebugStepResult(
      title: 'Step 3 · 提交给大模型的内容',
      fields: [
        DebugField('耗时', '${s3Watch.elapsedMilliseconds} ms（含等待模型返回）'),
        DebugField('接口地址', AiConfig.apiBaseUrl),
        DebugField('请求头（key 已打码）',
            const JsonEncoder.withIndent('  ').convert(headersForDisplay),
            monospace: true),
        DebugField('请求参数', _formatRequestBody(bodyForDisplay),
            monospace: true),
        DebugField('完整 prompt（system 全文）',
            AiQaService.answerSystemPrompt, monospace: true),
        DebugField('完整 prompt（user 全文）',
            answerMessages[1]['content']!, monospace: true),
      ],
    ));
    onStep?.call(report());

    // ══════════ Step 4 · 模型返回 ══════════
    if (!raw2.ok) {
      steps.add(DebugStepResult(
        title: 'Step 4 · 模型返回内容',
        failed: true,
        error: 'HTTP ${raw2.statusCode}\n\n${raw2.rawJson}',
        fields: [
          DebugField('HTTP 状态码', '${raw2.statusCode}'),
          DebugField('耗时', '${raw2.elapsedMs} ms'),
          DebugField('原始响应', raw2.rawJson, monospace: true),
        ],
      ));
      onStep?.call(report());
      return report();
    }

    final answerText = raw2.extractedContent!;
    final notFound = _isNotFound(answerText);
    final refs = _extractRefs(answerText, selected.length);

    steps.add(DebugStepResult(
      title: 'Step 4 · 模型返回内容',
      fields: [
        // 用户要求：模型返回什么就显示什么，不做提取和加工
        DebugField('模型返回的答案（原文，未加工）', answerText, monospace: true),
        DebugField('模型返回的思考过程 reasoning（原文）', _reasoningText(raw2.rawJson),
            monospace: true),
        DebugField('HTTP 状态码', '${raw2.statusCode}'),
        DebugField('耗时', '${raw2.elapsedMs} ms'),
        DebugField('返回的原始 JSON', raw2.rawJson, monospace: true),
        DebugField('是否带 [n] 角标', notFound ? '否' : '是'),
        DebugField(
          '解析出的出处',
          notFound
              ? '（答案里没有 [n] 角标，不配出处；答案原文照样展示）'
              : (refs.isEmpty
                  ? '（答案里没有任何 [n] 角标 —— 这条回答仍会原样显示，只是不带出处）'
                  : refs.map((i) {
                      final s = selected[i];
                      return '[${i + 1}] 录音 #${s.recordingId} '
                          '${s.dateLabel} 《${s.title}》\n'
                          '     命中关键词：${s.matchedKeyword ?? "（无）"}';
                    }).join('\n')),
          monospace: true,
        ),
      ],
    ));
    onStep?.call(report());
    return report();
  }

  // ─────────────────────── 辅助 ───────────────────────

  /// 解析关键词的最近一次结果是否退化过（供 Step 1 展示）
  bool _lastParseFellBack = false;

  /// 和 [AiQaService] 的私有解析逻辑保持一致。
  SearchQuery _parseQuery(String raw, String question) {
    _lastParseFellBack = false;
    try {
      var s = raw.trim();
      if (s.startsWith('```')) {
        s = s
            .replaceAll(RegExp(r'^```[a-zA-Z]*\s*'), '')
            .replaceAll(RegExp(r'```\s*$'), '');
      }
      final decoded = jsonDecode(s.trim());
      if (decoded is! Map) {
        _lastParseFellBack = true;
        return SearchQuery(keywords: AiQaService.naiveTokens(question));
      }
      final kws = <String>[];
      final rawKws = decoded['keywords'];
      if (rawKws is List) {
        for (final k in rawKws) {
          final v = LocalSearch.normalizeTerm(k?.toString() ?? '');
          if (v.isNotEmpty) kws.add(v);
        }
      }
      final people = <String>[];
      final rawPeople = decoded['people'];
      if (rawPeople is List) {
        for (final p in rawPeople) {
          final v = LocalSearch.normalizeTerm(p?.toString() ?? '');
          if (v.isNotEmpty) people.add(v);
        }
      }
      final timeHint =
          LocalSearch.normalizeTerm(decoded['time_hint']?.toString() ?? '');

      if (kws.isEmpty && people.isEmpty && timeHint.isEmpty) {
        _lastParseFellBack = true;
        return SearchQuery(keywords: AiQaService.naiveTokens(question));
      }
      return SearchQuery(
        keywords: kws,
        timeHint: timeHint.isEmpty ? null : timeHint,
        people: people,
      );
    } catch (e) {
      debugPrint('调试页解析关键词失败: $e');
      _lastParseFellBack = true;
      return SearchQuery(keywords: AiQaService.naiveTokens(question));
    }
  }

  /// 判断模型是否明确说没找到（与正常流程的规则一致）
  static bool _isNotFound(String answer) {
    if (!RegExp(r'\[\d+\]').hasMatch(answer)) return true;
    return false;
  }

  /// 提取答案里的 [n] 角标，转成 0-based 下标
  static List<int> _extractRefs(String answer, int available) {
    final found = <int>{};
    for (final m in RegExp(r'\[(\d+)\]').allMatches(answer)) {
      final n = int.tryParse(m.group(1)!);
      if (n != null && n >= 1 && n <= available) found.add(n - 1);
    }
    return (found.toList()..sort()).take(3).toList();
  }

  /// 从原始响应里取 reasoning_content（思考过程），取不到就是空
  static String _reasoningText(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map) {
        final choices = decoded['choices'];
        if (choices is List && choices.isNotEmpty) {
          final first = choices.first;
          final message = first is Map ? first['message'] : null;
          final reasoning =
              message is Map ? message['reasoning_content'] : null;
          if (reasoning is String && reasoning.trim().isNotEmpty) {
            return reasoning;
          }
        }
      }
    } catch (_) {}
    return '（模型没有返回 reasoning_content）';
  }

  static String _formatMessages(List<Map<String, String>> messages) {    final buf = StringBuffer();
    for (final m in messages) {
      buf.writeln('【${m['role']}】');
      buf.writeln(m['content']);
      buf.writeln();
    }
    return buf.toString().trimRight();
  }

  static String _formatRequestBody(Map<String, Object> body) {
    try {
      // messages 太长，单独在别的字段里展示了，这里只列参数
      final shallow = Map<String, Object>.from(body);
      shallow.remove('messages');
      shallow['messages'] = '（${(body['messages'] as List?)?.length ?? 0} 条，'
          '全文见下方 prompt）';
      return const JsonEncoder.withIndent('  ').convert(shallow);
    } catch (e) {
      return body.toString();
    }
  }

  static String _describeSearchLogic(SearchQuery q) {
    final buf = StringBuffer();
    buf.writeln('匹配字段：录音标题（title）、转录稿全文（text）');
    buf.writeln('关键词：${q.keywords.isEmpty ? "（无）" : q.keywords.join("、")}');
    if ((q.timeHint ?? '').isNotEmpty) {
      buf.writeln('时间提示：${q.timeHint}（按年月日模糊匹配加分）');
    }
    if (q.people.isNotEmpty) {
      buf.writeln('人物/对象：${q.people.join("、")}');
    }
    buf.writeln('打分规则：命中关键词 +10；出现多次额外加分；命中人物 +8；'
        '时间提示命中 +5');
    buf.writeln('结果按分数倒序，同分时新的在前；取前 ${AiConfig.maxSnippets} 条发给模型');
    return buf.toString().trimRight();
  }

  /// 列搜索结果：**只列标题**，不展开原文。
  ///
  /// 原文太长（一条几百上千字），调试时看标题、分数、命中词
  /// 就足够判断"搜得对不对"，原文交给 Step 3 去核对。
  static String _formatSnippets(
    List<Snippet> list, {
    required bool selected,
  }) {
    if (list.isEmpty) return '（无）';
    final buf = StringBuffer();
    for (var i = 0; i < list.length; i++) {
      final s = list[i];
      final mark = selected ? '[${i + 1}]' : '[丢弃${i + 1}]';
      buf.writeln('$mark ${s.title}'
          '　· ${s.score.toStringAsFixed(1)} 分'
          '　· 命中：${s.matchedKeyword ?? "（无）"}');
    }
    return buf.toString().trimRight();
  }

  void dispose() => _client.dispose();
}
