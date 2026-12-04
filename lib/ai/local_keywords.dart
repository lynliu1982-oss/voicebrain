/// 本地提检索条件：不调用大模型，直接把问题拆成关键词。
///
/// 为什么搬回本地：
/// Ask AI 以前要先用一次模型请求换关键词、再用一次请求作答，服务器按请求计次，
/// 用户一次提问会被扣两次额度。拆词本身不需要理解语义——本地检索是字面子串匹配，
/// 关键词只要在原文里真实出现过就能命中——所以这一步没必要花一次 AI 调用。
///
/// 判定实词的规则只有两条：
/// ① 固定停用词表：长词整段剔除，单字只从段落首尾剥离（避免「上海」被拆成「海」）。
/// ② 拿用户自己的笔记当词典：切出来的候选片段去全部转录稿里数出现次数，
///    出现 0 次直接丢——「算多」这类切出来的废片段自然活不下来。
///
/// 关键词**不设个数上限**，长问题里的每个实词都参与检索；控制噪音靠权重：
/// 词越长权重越高（区分度大），在笔记里出现得越普遍权重越低。
library;

import '../data/recording.dart';
import 'local_search.dart';

class LocalKeywords {
  LocalKeywords._();

  /// 多字停用词：整段替换成空格。
  ///
  /// 只放口语里的填充词、疑问词、指代词。真正有内容的词（价格、交货、预算…）
  /// 一个都不能进这张表，否则问题里的关键信息会被自己吃掉。
  static const _stopPhrases = <String>[
    '还记得', '还记不记得', '记得', '上次', '上回', '之前', '以前', '那次',
    '说过', '提到过', '提到', '讲过', '聊过', '聊的', '说的',
    '那个', '这个', '那些', '这些', '那件事', '这件事',
    '怎么样', '怎么', '怎样', '如何', '什么', '为什么', '为啥', '多少',
    '哪些', '哪个', '哪儿', '哪里', '什么时候',
    '是不是', '有没有', '能不能', '可不可以', '要不要', '会不会', '是否',
    '请问', '帮我', '麻烦', '告诉', '一下', '关于', '还有', '然后',
    '现在', '目前', '大概', '可能', '应该', '需要', '我们', '你们',
    '他们', '她们', '我的', '你的', '他的', '她的', '自己',
    '东西', '事情', '事儿', '以及', '或者', '还是', '但是', '而且',
    '因为', '所以', '如果', '就是', '只是', '已经', '一直', '比较',
    '特别', '非常', '有点', '一下下', '的话',
  ];

  /// 单字停用词：只从段落首尾剥离，不做内部替换。
  static const _stopChars = <String>{
    '我', '你', '他', '她', '它', '的', '了', '吗', '呢', '吧', '啊',
    '呀', '哦', '嗯', '和', '与', '跟', '在', '是', '都', '也', '就',
    '还', '又', '把', '被', '给', '让', '对', '从', '到', '这', '那',
    '哪', '谁', '个', '些', '要', '会', '能', '想', '过', '着', '得',
    '再', '才', '只', '很', '太', '更', '最', '不', '没', '无', '有',
  };

  /// 时间说法：原样交给 [SearchQuery.timeHint]，由检索环节做模糊匹配。
  static final _timeHint = RegExp(
    r'(今天|昨天|前天|大前天|本周|这周|上周|上上周|本月|这个月|上个月|上月|'
    r'今年|去年|前年|\d{1,2}\s*月(\s*\d{1,2}\s*[日号])?|20\d{2}\s*年?|'
    r'周[一二三四五六日天]|星期[一二三四五六日天])',
  );

  /// 从问题和全部转录稿推出检索条件。
  ///
  /// [corpus] 只用来统计词频（判断这个词在你的笔记里到底存不存在、有多常见），
  /// 不会上传、不会改写。
  static SearchQuery build(String question, List<Recording> corpus) {
    final hint = _timeHint.firstMatch(question)?.group(0)?.trim();
    final body = _stripStopPhrases(question);

    final segments = _segments(body);
    final candidates = _candidates(segments);
    if (candidates.isEmpty) {
      return SearchQuery(timeHint: (hint ?? '').isEmpty ? null : hint);
    }

    // 把全部转录稿压平后拼成一个大串统计词频。
    // 压平 = 去掉空格和标点，这样笔记里写「预算，多少」也能对上「预算」。
    // 几百条录音、几 MB 文本，本地 indexOf 足够快，不需要建倒排。
    final haystack = corpus
        .map((r) => LocalSearch.normalizeText(r.text))
        .where((t) => t.isNotEmpty)
        .join('\n');
    if (haystack.isEmpty) {
      return SearchQuery(timeHint: (hint ?? '').isEmpty ? null : hint);
    }

    // 只在笔记里真实出现过的候选才算实词。
    // 先按词频筛，再在「活下来的词」里做子串去重——顺序不能反：
    // 「报价压」这种带残留虚词的长串在笔记里根本不存在，先做去重会把它
    // 当成更长的词，把真正存在的「报价」挤掉。
    final counts = <String, int>{};
    final isSynonym = <String>{};
    for (final c in candidates) {
      final hit = _count(haystack, LocalSearch.normalizeText(c));
      if (hit > 0) counts[c] = hit;
      // 近义词：问题说「预算」、笔记里写「费用」，也要能对上。
      // 只认手工定的同义组，不让模型自由联想（否则「预算」会被扯到「价格」这种宽泛词）。
      for (final s in _synonymsOf(c)) {
        if (s == c) continue;
        final sc = _count(haystack, LocalSearch.normalizeText(s));
        if (sc > 0 && !counts.containsKey(s)) {
          counts[s] = sc;
          isSynonym.add(s);
        }
      }
    }

    final kept = <String>[];
    final weights = <String, double>{};
    // 长的在前，长词能包含短词时短词不再计分
    final alive = counts.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final c in alive) {
      if (kept.any((k) => k.contains(c))) continue;
      kept.add(c);
      final base = _weight(c.length, counts[c]!);
      // 同义词只是「换个说法」，比问题原词低一档
      weights[c] = isSynonym.contains(c) ? base * 0.8 : base;
    }

    return SearchQuery(
      keywords: kept,
      timeHint: (hint ?? '').isEmpty ? null : hint,
      weights: weights,
    );
  }

  /// 手工维护的同义词组：组内任意一个词命中，整组都参与检索。
  ///
  /// 只收「同一件事的不同叫法」，不收上位词（不把「价格」「多少钱」放进预算组，
  /// 否则会把一堆不相关的笔记顶上来）。要加词直接改这里，随时可审。
  static const _synonymGroups = <List<String>>[
    ['预算', '费用', '报价', '成本', '开销', '开支'],
    ['交货', '交付', '到货', '发货', '送货', '出货'],
    ['客户', '甲方', '客人', '对方'],
    ['合同', '协议', '合约'],
    ['工资', '薪水', '薪资', '薪酬'],
    ['付款', '结账', '结算', '打款', '转账'],
    ['库存', '存货', '备货'],
    ['利润', '毛利', '净利'],
    ['退货', '退单'],
    ['销量', '销售额', '营业额'],
    ['会议', '开会', '例会'],
  ];

  static List<String> _synonymsOf(String word) {
    for (final g in _synonymGroups) {
      if (g.contains(word)) return g;
    }
    return const [];
  }

  /// 权重 = 长度因子 × 稀有因子。
  ///
  /// 长度：4 字比 2 字更能指一件事，给更高分。
  /// 稀有：在笔记里出现得越普遍（「今天」「然后」这类）权重越低，
  /// 哪怕它没被停用词表挡住，也不会把不相关的录音顶上来。
  static double _weight(int length, int count) {
    final lenFactor = switch (length) {
      2 => 1.0,
      3 => 1.3,
      _ => 1.6,
    };
    final rarity = 1.0 / (1.0 + count / 20.0);
    final w = lenFactor * (0.5 + 0.5 * rarity);
    return w < 0.3 ? 0.3 : (w > 2.4 ? 2.4 : w);
  }

  /// 长停用词替换成空格，保留句子结构。
  static String _stripStopPhrases(String q) {
    var s = q;
    // 长的先换，避免「还记得」被「记得」抢先切开。
    final sorted = [..._stopPhrases]..sort((a, b) => b.length.compareTo(a.length));
    for (final p in sorted) {
      s = s.replaceAll(p, ' ');
    }
    return s;
  }

  /// 按标点和空白切段，再剥掉每段首尾的单字虚词。
  static List<String> _segments(String s) {
    final out = <String>[];
    for (final raw in s.split(RegExp(r'[^\u4e00-\u9fa5A-Za-z0-9]+'))) {
      var t = raw.trim();
      while (t.isNotEmpty && _stopChars.contains(t[0])) {
        t = t.substring(1);
      }
      while (t.isNotEmpty && _stopChars.contains(t[t.length - 1])) {
        t = t.substring(0, t.length - 1);
      }
      if (t.isNotEmpty) out.add(t);
    }
    return out;
  }

  /// 每段做 2~4 字滑窗；连续英文/数字整体当一个词。
  static List<String> _candidates(List<String> segments) {
    final all = <String>[];
    for (final seg in segments) {
      // 英文、数字串整体保留（GPT4、2026 这类）
      for (final m in RegExp(r'[A-Za-z0-9]{2,}').allMatches(seg)) {
        all.add(m.group(0)!);
      }
      final cjk = seg.replaceAll(RegExp(r'[^\u4e00-\u9fa5]'), ' ');
      for (final piece in cjk.split(RegExp(r'\s+'))) {
        if (piece.length < 2) continue; // 单字基本都是噪音，不要
        for (var len = 4; len >= 2; len--) {
          if (piece.length < len) continue;
          for (var i = 0; i + len <= piece.length; i++) {
            all.add(piece.substring(i, i + len));
          }
        }
      }
    }

    // 只去掉完全重复的候选；子串去重放在词频筛选之后做，
    // 否则笔记里根本不存在的长串会把真实存在的短词挤掉。
    return all.toSet().toList();
  }

  static int _count(String haystack, String needle) {
    if (needle.isEmpty) return 0;
    var count = 0;
    var idx = 0;
    while (true) {
      final found = haystack.indexOf(needle, idx);
      if (found < 0) break;
      count++;
      idx = found + needle.length;
      if (count > 50) break; // 常见词不需要精确到个位
    }
    return count;
  }
}
