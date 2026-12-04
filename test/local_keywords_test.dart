import 'package:flutter_test/flutter_test.dart';
import 'package:memory_voice/ai/local_keywords.dart';
import 'package:memory_voice/ai/local_search.dart';
import 'package:memory_voice/data/recording.dart';

Recording rec(int id, String text, {DateTime? at, String title = ''}) =>
    Recording(
      id: id,
      audioFileName: 'a$id.m4a',
      text: text,
      recordedAt: at ?? DateTime(2026, 11, 20),
      durationMs: 1000,
      title: title,
      status: TranscribeStatus.done,
    );

void main() {
  test('长问题里的实词不会被截断', () {
    final corpus = [
      rec(1, '张总说这批货报价压到十二块，交货期定在下个月初，先走一批试单。'),
      rec(2, '今天买菜花了三十，然后去接孩子。'),
      rec(3, '会议记录：预算超了，采购要重新审批。'),
    ];
    final q = LocalKeywords.build('上个月跟张总聊的那批货，报价压了多少，交货期怎么说的', corpus);

    expect(q.timeHint, '上个月');
    expect(q.keywords.any((k) => k.contains('报价')), isTrue);
    expect(q.keywords.any((k) => k.contains('交货')), isTrue);
    expect(q.keywords.contains('今天'), isFalse);
    // 短词不应该被不存在的长串挤掉
    expect(q.keywords.length, greaterThan(3));

    final hits = LocalSearch.search(corpus, q);
    expect(hits.first.recordingId, 1);
  });

  test('没有任何实词的问题，关键词为空，走最近几条兜底', () {
    final corpus = [rec(1, '随便聊了两句。')];
    final q = LocalKeywords.build('上次聊的那个事', corpus);
    expect(q.keywords, isEmpty);
    expect(q.timeHint, isNull);
    expect(LocalSearch.recent(corpus).length, 1);
  });

  test('笔记里根本不存在的词会被丢掉', () {
    final corpus = [rec(1, '预算和采购的事。')];
    final q = LocalKeywords.build('大象有多大', corpus);
    expect(q.keywords, isEmpty);
  });

  test('权重：长词高于短词，常见词权重被压低', () {
    final corpus = [
      rec(1, '今天今天今天 交货期 交货期 交货期 报价'),
      rec(2, '今天 交货期'),
    ];
    final q = LocalKeywords.build('交货期和报价怎么样', corpus);
    expect(q.weightOf('交货期'), greaterThan(0.3));
    if (q.keywords.contains('今天')) {
      expect(q.weightOf('今天'), lessThan(q.weightOf('交货期')));
    }
  });
}
