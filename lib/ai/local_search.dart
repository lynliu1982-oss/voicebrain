/// 本地检索：用大模型给出的关键词，在手机本地转录稿里找相关片段。
///
/// **这一步完全在手机上做，不上传任何东西。**
/// 只有检索出来的那几段，才会在下一步发给大模型。
library;

import '../data/recording.dart';

/// 从模型拿到的检索条件。
class SearchQuery {
  const SearchQuery({
    this.keywords = const [],
    this.timeHint,
    this.people = const [],
    this.weights = const {},
  });

  /// 关键词（最重要的检索依据）
  final List<String> keywords;

  /// 关键词权重：词越长、在笔记里越罕见，权重越高。
  ///
  /// 词典里没有的（比如模型给的关键词）按 1.0 算，行为与以前一致。
  final Map<String, double> weights;

  /// 取某个关键词的权重，没登记就按 1.0。
  double weightOf(String keyword) => weights[keyword] ?? 1.0;

  /// 时间提示，例如「上个月」「上周五」「10月」
  final String? timeHint;

  /// 人名/对象名
  final List<String> people;

  bool get isEmpty =>
      keywords.isEmpty && people.isEmpty && (timeHint ?? '').isEmpty;

  @override
  String toString() =>
      'SearchQuery(keywords=$keywords, time=$timeHint, people=$people)';
}

/// 一条命中的原文片段。
class Snippet {
  const Snippet({
    required this.recordingId,
    required this.title,
    required this.recordedAt,
    required this.text,
    required this.score,
    this.matchedKeyword,
    this.fullText = '',
  });

  final int recordingId;
  final String title;
  final DateTime recordedAt;

  /// 命中的原文（可能是整篇，也可能是原文里截取的一段）
  final String text;

  /// 这条录音的**完整**转录稿。
  ///
  /// 用途：第 13 条要求出处能定位到原句，需要在全文里找位置。
  /// 注意不要把这个字段发给模型（只发 [text] 片段）。
  final String fullText;

  /// 相关度分数，越大越相关
  final double score;

  /// 命中的关键词（用于界面展示与调试）
  final String? matchedKeyword;

  /// 日期显示
  String get dateLabel {
    final t = recordedAt;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)}';
  }

  @override
  String toString() => 'Snippet(#$recordingId, score=$score, $dateLabel)';
}

/// 本地检索引擎。
class LocalSearch {
  /// 清洗检索词：去掉首尾的引号、书名号、括号、逗号句号、空白。
  ///
  /// 模型经常返回 "大象" / 「大象」 / 大象。 这类带装饰的词，
  /// 直接和原文比对会永远匹配不上，所以两边都先剃干净再比。
  static String normalizeTerm(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    for (var i = 0; i < 3; i++) {
      final next = s.replaceAll(_junkEdge, '');
      if (next == s) break;
      s = next;
    }
    return s;
  }

  static final _junkEdge = RegExp('^$_junkChars+|$_junkChars+\$');

  static const _junkChars =
      '"\'\u201C\u201D\u2018\u2019\u300C\u300D\u300E\u300F'
      '\u3010\u3011\uFF08\uFF09()\\[\\]<>《》〈〉,.\u3002\\s';

  /// 在 [recordings] 里按 [query] 找相关片段，返回最相关的前 [limit] 条。
  ///
  /// 打分规则（简单但够用）：
  /// - 命中关键词：每个 +10
  /// - 命中人物：每个 +8
  /// - 命中时间提示：+5（时间匹配按年月日的模糊匹配）
  /// - 关键词命中越靠前、出现次数越多，分数越高
  static List<Snippet> search(
    List<Recording> recordings,
    SearchQuery query, {
    int limit = 5,
  }) {
    if (recordings.isEmpty || query.isEmpty) return const [];

    // 双保险：先把自己手里的关键词也剃一遍。
    // 上游（模型返回、调试页手填）可能给 "大象"、「大象」、大象。 这类带装饰的词，
    // 直接拿去和原文比对会永远匹配不上。
    final keywords = query.keywords
        .map(normalizeTerm)
        .where((s) => s.isNotEmpty)
        .toList();
    final people = query.people
        .map(normalizeTerm)
        .where((s) => s.isNotEmpty)
        .toList();

    final results = <Snippet>[];

    for (final r in recordings) {
      final text = r.text.trim();
      if (text.isEmpty) continue;

      final lower = text.toLowerCase();
      double score = 0;
      String? bestKeyword;

      // 关键词
      for (final kw in keywords) {
        final k = kw.toLowerCase();
        final hits = _countOccurrences(lower, k);
        if (hits > 0) {
          final w = query.weightOf(kw);
          score += (10 + (hits - 1) * 3) * w; // 多次出现加分，权重放大
          bestKeyword ??= kw;
        }
      }

      // 人物
      for (final p in people) {
        final k = p.toLowerCase();
        if (lower.contains(k)) {
          score += 8;
          bestKeyword ??= p;
        }
      }

      // 时间提示
      if (_matchesTimeHint(r.recordedAt, query.timeHint)) {
        score += 5;
      }

      if (score > 0) {
        results.add(Snippet(
          recordingId: r.id ?? 0,
          title: r.title,
          recordedAt: r.recordedAt,
          text: _extractWindow(text, keywords),
          fullText: text,
          score: score,
          matchedKeyword: bestKeyword,
        ));
      }
    }

    results.sort((a, b) {
      final c = b.score.compareTo(a.score);
      if (c != 0) return c;
      // 同分时，新的在前
      return b.recordedAt.compareTo(a.recordedAt);
    });

    return results.take(limit).toList();
  }

  /// 兜底：问题里一个实词都提不出来时（比如「上次聊的那个事」），
  /// 直接把最近的几条转录稿交给模型，由它自己挑有没有相关的。
  ///
  /// 只在关键词为空时用，关键词提出来了但一条都没命中，仍然按「没找到」处理。
  static List<Snippet> recent(
    List<Recording> recordings, {
    int limit = 5,
  }) {
    final usable = recordings.where((r) => r.text.trim().isNotEmpty).toList()
      ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    return usable.take(limit).map((r) {
      final text = r.text.trim();
      return Snippet(
        recordingId: r.id ?? 0,
        title: r.title,
        recordedAt: r.recordedAt,
        text: text.length <= 800 ? text : '${text.substring(0, 800)}…',
        fullText: text,
        score: 0,
      );
    }).toList();
  }

  /// 找关键词在原文中的位置，截取关键词周围的一段（让发给模型的片段更聚焦）
  static String _extractWindow(String text, List<String> keywords) {
    if (text.length <= 400) return text;

    final lower = text.toLowerCase();
    var firstHit = -1;
    for (final kw in keywords) {
      final k = kw.trim().toLowerCase();
      if (k.isEmpty) continue;
      final idx = lower.indexOf(k);
      if (idx >= 0 && (firstHit < 0 || idx < firstHit)) {
        firstHit = idx;
      }
    }

    if (firstHit < 0) {
      // 没命中关键词（可能是靠时间匹配进来的），取开头一段
      return text.length <= 800 ? text : '${text.substring(0, 800)}…';
    }

    const window = 400;
    var start = firstHit - window ~/ 2;
    if (start < 0) start = 0;
    var end = start + window * 2;
    if (end > text.length) end = text.length;
    if (end - start > 900) end = start + 900;

    final head = start > 0 ? '…' : '';
    final tail = end < text.length ? '…' : '';
    return '$head${text.substring(start, end)}$tail';
  }

  static int _countOccurrences(String haystack, String needle) {
    if (needle.isEmpty) return 0;
    var count = 0;
    var idx = 0;
    while (true) {
      final found = haystack.indexOf(needle, idx);
      if (found < 0) break;
      count++;
      idx = found + needle.length;
      if (count > 20) break; // 防止极端文本拖慢
    }
    return count;
  }

  /// 时间提示的模糊匹配。
  ///
  /// 只处理常见中文说法，匹配不到就返回 false（不加分，不影响主流程）。
  static bool _matchesTimeHint(DateTime t, String? hint) {
    final h = (hint ?? '').trim();
    if (h.isEmpty) return false;

    final now = DateTime.now();

    if (h.contains('今天')) {
      return t.year == now.year && t.month == now.month && t.day == now.day;
    }
    if (h.contains('昨天')) {
      final y = now.subtract(const Duration(days: 1));
      return t.year == y.year && t.month == y.month && t.day == y.day;
    }
    if (h.contains('本周') || h.contains('这周')) {
      final monday = now.subtract(Duration(days: now.weekday - 1));
      final start = DateTime(monday.year, monday.month, monday.day);
      return t.isAfter(start.subtract(const Duration(seconds: 1)));
    }
    if (h.contains('上周')) {
      final monday = now.subtract(Duration(days: now.weekday - 1));
      final thisMonday = DateTime(monday.year, monday.month, monday.day);
      final lastMonday = thisMonday.subtract(const Duration(days: 7));
      return t.isAfter(lastMonday.subtract(const Duration(seconds: 1))) &&
          t.isBefore(thisMonday);
    }
    if (h.contains('本月') || h.contains('这个月')) {
      return t.year == now.year && t.month == now.month;
    }
    if (h.contains('上月') || h.contains('上个月')) {
      final last = DateTime(now.year, now.month - 1);
      return t.year == last.year && t.month == last.month;
    }
    if (h.contains('今年')) {
      return t.year == now.year;
    }

    // 「10月」这种
    final monthMatch = RegExp(r'(\d{1,2})\s*月').firstMatch(h);
    if (monthMatch != null) {
      final m = int.tryParse(monthMatch.group(1)!);
      if (m != null && m >= 1 && m <= 12) {
        return t.month == m;
      }
    }

    // 「2026」这种年份
    final yearMatch = RegExp(r'(20\d{2})').firstMatch(h);
    if (yearMatch != null) {
      return t.year == int.parse(yearMatch.group(1)!);
    }

    return false;
  }
}
