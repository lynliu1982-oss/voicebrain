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

  test('没有任何实词的问题，关键词为空，直接判没找到', () {
    final corpus = [rec(1, '随便聊了两句。')];
    final q = LocalKeywords.build('上次聊的那个事', corpus);
    expect(q.keywords, isEmpty);
    expect(q.timeHint, isNull);
    // 没有关键词就没有命中，Ask AI 会直接告诉用户没找到，不发模型请求
    expect(LocalSearch.search(corpus, q), isEmpty);
  });

  test('问题里的词笔记里没有，直接判没找到，不做兜底', () {
    final corpus = [rec(1, '随便聊了两句。')];
    final q = LocalKeywords.build('客户说的预算是多少', corpus);
    expect(q.keywords, isEmpty);
    expect(LocalSearch.search(corpus, q), isEmpty);
  });

  test('笔记里根本不存在的词会被丢掉', () {
    final corpus = [rec(1, '预算和采购的事。')];
    final q = LocalKeywords.build('大象有多大', corpus);
    expect(q.keywords, isEmpty);
  });

  test('原文里有标点、空格，也能命中', () {
    final corpus = [rec(1, '预算 ， 先按三十万走 。')];
    final q = LocalKeywords.build('预算多少', corpus);
    expect(LocalSearch.search(corpus, q), isNotEmpty);
  });

  test('近义词能对上：问预算，笔记里写费用', () {
    final corpus = [rec(1, '这批货费用压到十二块。')];
    final q = LocalKeywords.build('预算压到多少', corpus);
    expect(q.keywords.any((k) => k == '费用'), isTrue);
    expect(LocalSearch.search(corpus, q), isNotEmpty);
  });

  test('三字词错一个字也算命中', () {
    final corpus = [rec(1, '交货期定在下个月初。')];
    final q = LocalKeywords.build('交货其怎么说的', corpus);
    final hits = LocalSearch.search(corpus, q);
    expect(hits, isNotEmpty);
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
