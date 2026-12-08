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
  String get label => '$dateLabel recording';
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


  // ───────────────────────── 基于原文作答 ─────────────────────────

  /// 作答提示词。提示词本身固定英文；回答的语言由模型按用户提问的语言决定，
  /// 不按系统语言切换（提示词只有一套，出问题时容易核对）。
  static const answerSystemPrompt = '''
You are a private-notes Q&A assistant. The user gives you:
- one original question
- a few verbatim snippets retrieved from the user's own notes, each with an index, a date and a title

Strict rules:
1. When the snippets can answer directly, the snippets decide; quote them verbatim in double quotes so the user can check.
2. Reasoning is allowed: if the snippets cannot answer directly you may summarise, compare or calculate, but you must keep "what the notes say" and "what I infer" visibly separate (facts first, then "Inferred: ...").
3. Every conclusion must state its source and its basis:
   - taken from the notes: cite the index in square brackets, e.g. [1], [2][3], and say which sentence supports it;
   - inferred: cite the indices it relies on and explain why they support the conclusion;
   - cite only the snippets you actually used.
4. Never write a guess without support from the notes; if the material is not enough, say so plainly and state what is missing.
5. Never invent indices; only use the indices given by me.
6. Answer in the language of the user's question, never in the language of this prompt. This prompt happens to be written in English, but do not let that decide the answer language: a Chinese question gets an answer in Chinese, a Japanese question in Japanese, an English question in English. Quote snippets exactly as they appear, never translate them inside the quotes.
7. Keep it short and direct, with no filler such as "Based on the provided material".
''';

  /// 本地检索一条都没命中时的答复。
  static const notFoundAnswer = 'No matching notes found';

  /// 模型返回空内容时的答复。
  static const emptyAnswer = 'The model returned nothing';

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
    buf.writeln('Question: $question');
    buf.writeln();
    buf.writeln('Snippets from my notes:');
    for (var i = 0; i < snippets.length; i++) {
      final s = snippets[i];
      final text = s.text.length > AiConfig.maxSnippetChars
          ? s.text.substring(0, AiConfig.maxSnippetChars)
          : s.text;
      buf.writeln();
      buf.writeln('[${i + 1}] Date: ${s.dateLabel}  Title: ${s.title}');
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
        answer: notFoundAnswer,
        sources: [],
        notFound: true,
      );
    }

    final raw = await _client.chat([
      {'role': 'system', 'content': answerSystemPrompt},
      {
        'role': 'user',
        'content': buildAnswerUserMessage(question, snippets),
      },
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
        answer: emptyAnswer,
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
          AiErrorKind.badResponse, 'This recording has no transcript yet');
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
