/// AI 问答链路（审批表第 10 项）。
///
/// 严格按四步走，**不是**把录音全传上去：
///
///   ① 用户提问
///   ② 只把【问题】发给大模型 → 拿回检索关键词
///   ③ 手机本地用关键词搜转录稿，挑最相关 3–5 段
///   ④ 只把【问题 + 这几段原文】发给大模型 → 拿回答案
///
/// 隐私保证：1000 条录音，每次也只出去几段。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'ai_client.dart';
import 'ai_config.dart';
import 'local_search.dart';
/// 一条出处。
class AnswerSource {
  const AnswerSource({
    required this.recordingId,
    required this.title,
    required this.dateLabel,
    required this.quote,
    this.quoteOffset,
  });

  final int recordingId;
  final String title;
  final String dateLabel;

  /// 命中的原句（第 13 条：显示给用户看的原文）
  final String quote;

  /// 原句在录音全文中的字符位置，用于详情页滚动定位。
  /// 为 null 时只打开全文、不滚动。
  final int? quoteOffset;

  /// 界面上展示的一行出处文案
  String get label => '$dateLabel 那条录音';
}

/// 一次问答的结果。
class AskResult {
  const AskResult({
    required this.answer,
    required this.sources,
    this.notFound = false,
  });

  final String answer;
  final List<AnswerSource> sources;

  /// 模型明确说了"资料里没找到"
  final bool notFound;
}

class AiQaService {
  AiQaService({AiClient? client}) : _client = client ?? AiClient();

  final AiClient _client;

  // ───────────────────────── 第一步：提关键词 ─────────────────────────

  static const extractSystemPrompt = '''
你是一个检索条件提取器。用户会给出一句问题，你的任务**只是**从问题里提取用来在本地笔记里搜索的条件。

严格要求：
1. **绝对不要回答问题**，不要解释，不要寒暄。
2. 只输出一个 JSON 对象，不要输出任何其它文字，不要用 markdown 代码块包裹。
3. JSON 格式固定为：
{"keywords": ["关键词1", "关键词2"], "time_hint": "时间说法或空字符串", "people": ["人名或空数组"]}

说明：
- keywords：从问题里抽出的、最可能出现在原始笔记里的实词。2–6 个。去掉"我""的""吗"这类虚词。
- **每个关键词只写词本身，不要加任何引号、书名号、括号、句号，也不要带前后空格。**
  例：要输出 大象 ，不要输出 "大象" 或 「大象」 或 “大象” 或 大象。
- time_hint：如果问题里带时间（如"上个月""上周""10月"），原样放进来；没有就填空字符串。
- people：问题里出现的具体人名、公司名、项目名。没有就空数组。同样不要加引号。
''';

  /// 用问题换检索条件。失败时返回一个退化的查询（直接把问题拆成词），保证流程不中断。
  Future<SearchQuery> extractQuery(String question) async {
    try {
      final raw = await _client.chat(
        [
          {'role': 'system', 'content': extractSystemPrompt},
          {'role': 'user', 'content': question},
        ],
        jsonMode: true,
        tag: 'ask.keywords',
      );
      return _parseQuery(raw, question);
    } catch (e) {
      debugPrint('提关键词失败，退化为本地分词: $e');
      return SearchQuery(keywords: naiveTokens(question));
    }
  }

  SearchQuery _parseQuery(String raw, String question) {
    try {
      // 模型有时会包一层 ```json ```
      var s = raw.trim();
      if (s.startsWith('```')) {
        s = s.replaceAll(RegExp(r'^```[a-zA-Z]*\s*'), '').replaceAll(RegExp(r'```\s*$'), '');
      }
      final decoded = jsonDecode(s.trim());
      if (decoded is! Map) {
        return SearchQuery(keywords: naiveTokens(question));
      }
      final kws = <String>[];
      final rawKws = decoded['keywords'];
      if (rawKws is List) {
        for (final k in rawKws) {
          final s = _cleanTerm(k?.toString() ?? '');
          if (s.isNotEmpty) kws.add(s);
        }
      }
      final people = <String>[];
      final rawPeople = decoded['people'];
      if (rawPeople is List) {
        for (final p in rawPeople) {
          final s = _cleanTerm(p?.toString() ?? '');
          if (s.isNotEmpty) people.add(s);
        }
      }
      final timeHint = _cleanTerm(decoded['time_hint']?.toString() ?? '');

      if (kws.isEmpty && people.isEmpty && timeHint.isEmpty) {
        return SearchQuery(keywords: naiveTokens(question));
      }
      return SearchQuery(
        keywords: kws,
        timeHint: timeHint.isEmpty ? null : timeHint,
        people: people,
      );
    } catch (e) {
      debugPrint('解析检索条件失败: $e');
      return SearchQuery(keywords: naiveTokens(question));
    }
  }

  /// 清洗模型返回的词：去掉各种引号、括号、句号、首尾空白。
  ///
  /// 模型经常把 ["大象"] 写成 ["\"大象\""] 或 ["「大象」"] 或 ["大象。"],
  /// 这些带装饰的词拿去本地匹配永远匹配不上，所以统一剃干净。
  /// 具体规则见 [LocalSearch.normalizeTerm]，两处保持一致。
  static String _cleanTerm(String raw) => LocalSearch.normalizeTerm(raw);

  /// 兜底分词：去掉虚词，按空格/标点切开。粗糙但保证能用。
  ///
  /// 调试页复用同一份，保证两边行为一致。
  static List<String> naiveTokens(String q) {
    const stop = {
      '我', '的', '了', '吗', '呢', '是', '在', '有', '和', '与', '都',
      '什么', '怎么', '怎样', '哪些', '哪个', '请问', '一下', '帮我',
      '还记得', '我说过', '说过', '关于', '那个', '这个',
    };
    final cleaned = q
        .replaceAll(RegExp(r'[，。？！,.?!、；;：:\s]+'), ' ')
        .trim();
    final parts = cleaned
        .split(' ')
        .where((s) => s.isNotEmpty && !stop.contains(s))
        .toList();
    return parts.isEmpty ? [q] : parts.take(6).toList();
  }

  // ───────────────────────── 第二步：基于原文作答 ─────────────────────────

  static const answerSystemPrompt = '''
你是一个私人笔记问答助手。用户会给你：
- 一个原始问题
- 若干条从用户自己笔记里检索出来的原文片段，每条带编号、日期、标题

严格要求：
1. **能直接用原文回答时，以原文为准**；引用原文时用中文引号原样引用，方便用户核对。
2. **允许推理**：片段不能直接回答时，可以归纳、比较、推算，但必须把"原文说了什么"和"我的推断"分开写清楚
   （例如先说原文事实，再写明「由此推断……」）。
3. **每一条结论都必须交代出处和依据**：
   - 来自原文的，用方括号标编号，例如 [1]、[2][3]，并说明是该段的哪句话支撑；
   - 属于推断的，除标出所依据的编号外，还要写清推理依据（为什么这些原文能推出这个结论）；
   - 依据了哪几段就标哪几段，不要标没有用到的。
4. 没有任何原文支撑的猜测一律不许写；材料确实不够时，直接说明资料不足，并说清缺什么。
5. 绝对不要编造编号，只能用我给出现过的编号。
6. 用中文回答，简洁直接，不要写"根据您提供的资料"这类套话。
''';

  /// 基于本地检索结果作答。
  ///
  /// [snippets] 必须是 [LocalSearch.search] 的结果（最多 5 条）。
  /// 构造第二步发给模型的用户消息（问题 + 若干原文片段）。
  ///
  /// 正常问答与调试页共用这一份，保证两边发出去的内容完全一致。
  static String buildAnswerUserMessage(
    String question,
    List<Snippet> snippets,
  ) {
    final buf = StringBuffer();
    buf.writeln('问题：$question');
    buf.writeln();
    buf.writeln('我笔记里的原文片段：');
    for (var i = 0; i < snippets.length; i++) {
      final s = snippets[i];
      final text = s.text.length > AiConfig.maxSnippetChars
          ? s.text.substring(0, AiConfig.maxSnippetChars)
          : s.text;
      buf.writeln();
      buf.writeln('[${i + 1}] 日期：${s.dateLabel}　标题：${s.title}');
      buf.writeln(text);
      buf.writeln();
    }
    return buf.toString();
  }

  Future<AskResult> answerWithSnippets(
    String question,
    List<Snippet> snippets,
  ) async {
    if (snippets.isEmpty) {
      // 本地一条都没搜到，模型根本没被调用，这里没有"原文"可展示。
      return const AskResult(
        answer: 'No matching notes found',
        sources: [],
        notFound: true,
      );
    }

    final raw = await _client.chat([
      {'role': 'system', 'content': answerSystemPrompt},
      {'role': 'user', 'content': buildAnswerUserMessage(question, snippets)},
    ], tag: 'ask.answer');

    return parseAnswer(raw, snippets);
  }

  /// 把大模型返回的原文解析成「答案 + 出处」。
  AskResult parseAnswer(String raw, List<Snippet> snippets) {
    final answer = raw.trim();

    // 用户要求：AI 返回的内容原样展示，不许擅自替换成"没找到"。
    // 所以这里只做两件事：
    //   ① 原文照原样显示（一个字都不改）
    //   ② 只有当答案里**真的带了 [n] 角标**时才配上出处；
    //      没带角标就只是不给出处，答案内容照常显示。
    if (answer.isEmpty) {
      return const AskResult(
        answer: '模型返回了空内容',
        sources: [],
        notFound: true,
      );
    }

    // 把答案里引用到的编号映射成出处（第 13 条：最多 3 条）
    final referred = _extractRefIndexes(answer, snippets.length);
    final indexes = referred.take(maxSources).toList();

    final sources = indexes.map((i) {
      final s = snippets[i];
      return AnswerSource(
        recordingId: s.recordingId,
        title: s.title,
        dateLabel: s.dateLabel,
        // 第 13 条：原句要能定位，所以取真正命中关键词的那一句，
        // 并且带上它在全文中的位置，供详情页滚动定位
        quote: _bestQuote(s),
        quoteOffset: _quoteOffset(s),
      );
    }).toList();

    return AskResult(answer: answer, sources: sources, notFound: false);
  }

  /// 出处最多列几条（第 13 条要求：最多 3 条）
  static const maxSources = 3;

  /// 从答案文本里找 [1] [2] 这类引用编号，返回 0-based 下标。
  static List<int> _extractRefIndexes(String answer, int available) {
    final found = <int>{};
    for (final m in RegExp(r'\[(\d+)\]').allMatches(answer)) {
      final n = int.tryParse(m.group(1)!);
      if (n != null && n >= 1 && n <= available) {
        found.add(n - 1);
      }
    }
    final list = found.toList()..sort();
    return list;
  }

  /// 取片段里**真正命中关键词**的那一句作为原句。
  ///
  /// 优先找包含命中关键词的句子；找不到就退回片段里的第一句话。
  static String _bestQuote(Snippet s) {
    final flat = s.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.isEmpty) return '';

    final kw = (s.matchedKeyword ?? '').trim();
    if (kw.isNotEmpty) {
      // 按句子切开，找含关键词的那句
      final parts = flat.split(RegExp(r'(?<=[。！？.!?])\s*'));
      for (final part in parts) {
        final p = part.trim();
        if (p.isNotEmpty && p.toLowerCase().contains(kw.toLowerCase())) {
          return p.length > 80 ? '${p.substring(0, 80)}…' : p;
        }
      }
    }

    if (flat.length <= 60) return flat;
    final m = RegExp(r'[^。！？.!?]{6,60}[。！？.!?]').firstMatch(flat);
    if (m != null) return m.group(0)!;
    return '${flat.substring(0, 60)}…';
  }

  /// 原句在录音全文中的字符位置（供详情页滚动定位）。
  ///
  /// 找不到返回 null，此时详情页只打开全文、不滚动。
  static int? _quoteOffset(Snippet s) {
    final kw = (s.matchedKeyword ?? '').trim();
    if (kw.isEmpty) return null;
    final idx = s.fullText.toLowerCase().indexOf(kw.toLowerCase());
    return idx >= 0 ? idx : null;
  }

  // ───────────────────────── 要点归纳 ─────────────────────────

  /// 缺陷表要求：不要再复述原文、不要带注释，要简单明了；
  /// 并且必须给出标题和原文时间；标题还要能回填成笔记主标题。
  static const _summarySystemPrompt = '''
You turn a recording transcript into short key points.

Rules:
- Output key points only. Do NOT repeat or quote the original transcript.
- No notes, no commentary, no explanation, no "as an AI" wording, no markdown fences.
- Be short and clear: at most 6 bullets, each under 25 words.
- Use the same language as the transcript.
- Format exactly like this:
TITLE: <one short title, under 12 words, summarising what this recording is about>
- <key point>
- <key point>
''';

  /// 归纳要点。返回标题 + 要点正文（正文不含标题行）。
  Future<SummaryDraft> summarize(String transcript) async {
    final text = transcript.trim();
    // 只有真的一点内容都没有才拦；不再自己判断"够不够长"，
    // 那是模型的活，不该由代码替它拒绝用户。
    if (text.isEmpty) {
      throw const AiException(
          AiErrorKind.badResponse, '这条录音还没有转写内容');
    }
    final clipped = text.length > 20000 ? text.substring(0, 20000) : text;

    final raw = await _client.chat([
      {'role': 'system', 'content': _summarySystemPrompt},
      {'role': 'user', 'content': clipped},
    ], tag: 'summary');
    return SummaryDraft.parse(raw);
  }

  // ───────────────────────── 自动打标签 ─────────────────────────

  /// 概括完要点后，让模型在本机已有标签里挑一个，返回可用的标签名。
  ///
  /// - 只允许从 [tags] 里原样挑一个，不许自己造新标签
  /// - 都不合适时回答 NONE，这时返回 null（这条笔记就不打标签）
  /// - 返回前再和 [tags] 精确比对一次，模型多写了引号/空格也不会错配
  Future<String?> pickTag({
    required String summary,
    required String transcript,
    required List<String> tags,
  }) async {
    final pool = tags
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    if (pool.isEmpty) return null;

    // 用要点优先、转录稿兜底，控制输入长度
    final material = summary.trim().isNotEmpty ? summary.trim() : transcript;
    final clipped = material.length > 4000
        ? material.substring(0, 4000)
        : material;
    if (clipped.trim().isEmpty) return null;

    final system = '''
You assign exactly one tag to a note, from a fixed list.

Rules:
- Choose the ONE best tag from the list below. Copy it exactly, character for character.
- Never invent a new tag, never merge two tags, never translate them.
- If none of the tags fits, answer NONE.
- Answer with the tag alone: no quotes, no punctuation, no explanation.

TAGS: ${pool.join(' | ')}
''';

    try {
      final raw = await _client.chat([
        {'role': 'system', 'content': system},
        {'role': 'user', 'content': clipped},
      ], tag: 'tag.pick');
      return matchTag(raw, pool);
    } catch (_) {
      // 打标签失败不影响要点归纳已经落库
      return null;
    }
  }

  /// 把模型的回答对齐到 [pool] 里的真实标签；对不上返回 null。
  static String? matchTag(String raw, List<String> pool) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    // 去掉常见包裹
    text = text
        .split('\n')
        .first
        .replaceAll(RegExp('["“”\\\'`]'), '')
        .replaceAll(RegExp(r'^[-*•\s]+'), '')
        .replaceAll(RegExp(r'[。．.,；;：:]$'), '')
        .trim();
    if (text.isEmpty || text.toUpperCase() == 'NONE') return null;

    for (final t in pool) {
      if (t == text) return t;
    }
    final lower = text.toLowerCase();
    for (final t in pool) {
      if (t.toLowerCase() == lower) return t;
    }
    for (final t in pool) {
      if (lower.contains(t.toLowerCase())) return t;
    }
    return null;
  }

  // ───────────────────────── 待办甄别 ─────────────────────────

  /// 从这条笔记里甄别待办事项。
  ///
  /// 只返回真正要"去做"的事情，摘要/陈述/感受都不算。
  /// 有明确时间就带上 [TodoDraft.dueAt]，没说时间返回 null。
  Future<List<TodoDraft>> extractTodos({
    required String summary,
    required String transcript,
    required DateTime now,
    required DateTime recordedAt,
  }) async {
    final material = summary.trim().isNotEmpty ? summary.trim() : transcript.trim();
    if (material.isEmpty) return const [];

    final clipped = material.length > 4000 ? material.substring(0, 4000) : material;
    String stamp(DateTime d) {
      final mm = d.month.toString().padLeft(2, '0');
      final dd = d.day.toString().padLeft(2, '0');
      final hh = d.hour.toString().padLeft(2, '0');
      final mi = d.minute.toString().padLeft(2, '0');
      return '${d.year}-$mm-$dd $hh:$mi';
    }

    final system = '''
You extract action items (to-dos) from a note.

Rules:
- Only output things the user still has to DO. Never output ideas, facts, opinions or summaries.
- If the note has no action item, output {"todos":[]}.
- Each item: "title" (short, imperative, same language as the note; no quotes inside), "due_at" and "place".
- "due_at" is local time "YYYY-MM-DD HH:MM" when the note mentions a date/time. Resolve relative words ("明天", "next Friday", "明天下午三点") against RECORDED_AT as the reference moment. If no time is mentioned, use "" (empty string).
- "place" is the venue/location the note mentions for that item (e.g. "钢琴教室", "Tianjin office, Room 3"), in English. If the note mentions no place, use "" (empty string). Never invent one.
- Never invent a time that is not in the note. Never output past dates.
- Answer with JSON only: {"todos":[{"title":"...","due_at":"...","place":"..."}]}
''';

    final user = 'RECORDED_AT: ${stamp(recordedAt)}\n'
        'NOW: ${stamp(now)}\n\n'
        'NOTE:\n$clipped';

    try {
      final raw = await _client.chat(
        [
          {'role': 'system', 'content': system},
          {'role': 'user', 'content': user},
        ],
        jsonMode: true,
        temperature: 0.2,
        tag: 'todo.extract',
      );
      return parseTodos(raw);
    } catch (_) {
      // 甄别失败不影响要点归纳已经落库
      return const [];
    }
  }

  /// 解析待办 JSON；格式不对时宽松兜底，返回空列表。
  static List<TodoDraft> parseTodos(String raw) {
    var text = raw.trim();
    // 模型偶尔会包一层 ```json
    if (text.startsWith('```')) {
      text = text.replaceAll('```', '').trim();
      if (text.toLowerCase().startsWith('json')) {
        text = text.substring(4).trim();
      }
    }
    try {
      final decoded = jsonDecode(text);
      final list = decoded is Map ? decoded['todos'] : decoded;
      if (list is! List) return const [];
      final out = <TodoDraft>[];
      for (final e in list) {
        if (e is! Map) continue;
        final title = (e['title']?.toString() ?? '').trim();
        if (title.isEmpty) continue;
        final dueRaw = (e['due_at']?.toString() ?? '').trim();
        final due = dueRaw.isEmpty ? null : DateTime.tryParse(dueRaw);
        final place = (e['place']?.toString() ?? '').trim();
        // 重复条目去掉
        if (out.any((t) => t.title == title)) continue;
        out.add(TodoDraft(title: title, dueAt: due, place: place));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  // ───────────────────────── 日记 ─────────────────────────

  /// 把同一天的若干条笔记合成一篇日记。
  ///
  /// 返回 {title, content}；素材为空时返回 null。
  Future<DiaryDraft?> writeDiary({
    required String dayLabel,
    required List<DiarySource> notes,
  }) async {
    if (notes.isEmpty) return null;

    final buf = StringBuffer();
    for (var i = 0; i < notes.length; i++) {
      final n = notes[i];
      final text = n.text.length > 2000 ? n.text.substring(0, 2000) : n.text;
      buf.writeln('[${i + 1}] ${n.timeLabel}　${n.title}');
      buf.writeln(text.trim());
      buf.writeln();
    }
    final material = buf.toString().trim();
    if (material.isEmpty) return null;

    final system = '''
You write a daily journal entry from the user's own voice notes of that day.

Rules:
- Use only what the notes say. Never invent events, people, numbers or feelings that are not there.
- Write in the same language as the notes (Chinese notes → Chinese entry).
- First person, past tense, natural and plain — like the user writing their own diary, not a report.
- Merge repeated topics; keep the day's order when it matters.
- Length: 3–6 short paragraphs. No bullet lists, no headings inside "content".
- "title" is one short line (≤ 16 Chinese characters or ≤ 8 English words), no quotes inside.
- Answer with JSON only: {"title":"...","content":"..."}
''';

    final user = 'DATE: $dayLabel\n\nNOTES:\n$material';

    try {
      final raw = await _client.chat(
        [
          {'role': 'system', 'content': system},
          {'role': 'user', 'content': user},
        ],
        jsonMode: true,
        temperature: 0.4,
        tag: 'diary',
      );
      return DiaryDraft.parse(raw);
    } catch (_) {
      return null;
    }
  }

  void dispose() => _client.dispose();
}

/// 生成日记时的一条素材。
class DiarySource {
  const DiarySource({
    required this.title,
    required this.timeLabel,
    required this.text,
  });

  final String title;
  final String timeLabel;
  final String text;
}

/// 模型写出来的日记。
class DiaryDraft {
  const DiaryDraft({required this.title, required this.content});

  final String title;
  final String content;

  static DiaryDraft? parse(String raw) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      text = text.replaceAll('```', '').trim();
      if (text.toLowerCase().startsWith('json')) {
        text = text.substring(4).trim();
      }
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      final title = (decoded['title']?.toString() ?? '').trim();
      final content = (decoded['content']?.toString() ?? '').trim();
      if (content.isEmpty) return null;
      return DiaryDraft(title: title, content: content);
    } catch (_) {
      return null;
    }
  }
}

/// AI 甄别出来的一条待办（还没落库）。
class TodoDraft {
  const TodoDraft({required this.title, this.dueAt, this.place = ''});

  final String title;
  final DateTime? dueAt;

  /// 地点（纪要里提到的会场/场地），没有就是空串
  final String place;

  String get dueLabel {
    final d = dueAt;
    if (d == null) return '';
    final mm = d.month.toString().padLeft(2, '0');
    final dd = d.day.toString().padLeft(2, '0');
    final hh = d.hour.toString().padLeft(2, '0');
    final mi = d.minute.toString().padLeft(2, '0');
    return '${d.year}-$mm-$dd $hh:$mi';
  }
}

/// 要点归纳的解析结果。
///
/// 模型按要求第一行给 `TITLE: xxx`，后面是若干条要点。
/// 模型没给标题时退化为「把第一行当标题」。
class SummaryDraft {
  const SummaryDraft({required this.title, required this.points});

  final String title;
  final String points;

  factory SummaryDraft.parse(String raw) {
    final lines = raw
        .trim()
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    String title = '';
    final body = <String>[];
    final headerOnly = RegExp(r'^[-*#>\s]*(key\s*points|要点)\s*[:：]?\s*$',
        caseSensitive: false);

    for (final line in lines) {
      final lower = line.toLowerCase();
      final isTitle = lower.startsWith('title:') || line.startsWith('标题：') || line.startsWith('标题:');
      if (isTitle && title.isEmpty) {
        final i = line.indexOf(RegExp(r'[:：]'));
        title = i >= 0 ? line.substring(i + 1).trim() : '';
        continue;
      }
      if (headerOnly.hasMatch(line)) continue;
      // 去掉 --- 这类分隔线
      if (RegExp(r'^[-—=]{3,}$').hasMatch(line)) continue;
      body.add(line);
    }

    if (title.isEmpty && body.isNotEmpty) {
      title = body.removeAt(0)
          .replaceFirst(RegExp(r'^[-*]\s*'), '')
          .replaceAll(RegExp(r'\*\*'), '')
          .trim();
    }

    final points = body
        .map((l) => l.replaceAll(RegExp(r'\*\*'), '').trim())
        .where((l) => l.isNotEmpty)
        .join('\n');

    return SummaryDraft(title: title, points: points);
  }
}
