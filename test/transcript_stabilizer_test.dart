/// 显示稳定器的单元测试。
///
/// 重点验证三件事：
/// 1. partial 整段被改写时**不能**往后追加（会出现重复字）；
/// 2. final 立即生效，且旧的（更短的）final 不能把新的覆盖掉；
/// 3. 稳定窗口只是"显示确认"，到点才把待确认的部分转成已确认。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:memory_voice/features/recorder/transcript_mode.dart';
import 'package:memory_voice/features/recorder/transcript_stabilizer.dart';

TranscriptStabilizer _make(TranscriptMode mode) =>
    TranscriptStabilizer(mode: mode, onChange: (_) {});

void main() {
  group('即时模式', () {
    test('收到 partial 立刻确认，界面上没有待确认部分', () {
      final s = _make(TranscriptMode.immediate);
      s.ingest(finalized: '', volatile: '北京有大');
      expect(s.view.confirmed, '北京有大');
      expect(s.view.pending, '');
    });
  });

  group('平衡模式（500ms）', () {
    test('窗口内不确认，到点才确认', () async {
      final s = _make(TranscriptMode.balanced);
      s.ingest(finalized: '', volatile: 'hello');
      expect(s.view.confirmed, '');
      expect(s.view.pending, 'hello');
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(s.view.confirmed, 'hello');
      expect(s.view.pending, '');
    });

    test('文字继续变化就重新计时', () async {
      final s = _make(TranscriptMode.balanced);
      s.ingest(finalized: '', volatile: 'he');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      s.ingest(finalized: '', volatile: 'hello');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // 距第二条才 300ms，不该确认
      expect(s.view.confirmed, '');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(s.view.confirmed, 'hello');
    });

    test('整段被改写时回退重算，不追加、不重复', () async {
      final s = _make(TranscriptMode.balanced);
      s.ingest(finalized: '', volatile: '我想去背景');
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(s.view.confirmed, '我想去背景');

      s.ingest(finalized: '', volatile: '我想去北京玩');
      // 改写：整段回退成"待确认"，不能变成「我想去背景我想去北京玩」
      expect(s.view.confirmed, '');
      expect(s.view.pending, '我想去北京玩');
      expect(s.view.display, '我想去北京玩');

      // 新的写法稳住 500ms 后重新确认
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(s.view.confirmed, '我想去北京玩');
      expect(s.view.pending, '');
    });

    test('final 立刻生效，且待确认的尾巴被清掉（避免同一句两遍）', () async {
      final s = _make(TranscriptMode.balanced);
      s.ingest(finalized: '', volatile: '北京有大象');
      expect(s.view.pending, '北京有大象');
      s.ingest(finalized: '北京有大象吗？', volatile: '');
      expect(s.view.confirmed, '北京有大象吗？');
      expect(s.view.pending, '');
    });

    test('旧的、更短的 final 不能覆盖更长的新结果', () {
      final s = _make(TranscriptMode.balanced);
      s.ingest(finalized: '你好世界', volatile: '');
      expect(s.view.confirmed, '你好世界');
      s.ingest(finalized: '你好', volatile: '');
      expect(s.view.confirmed, '你好世界');
    });
  });

  group('稳定模式（1.2s）', () {
    test('未确认的文字不显示，确认后才出现', () async {
      final s = _make(TranscriptMode.stable);
      s.ingest(finalized: '', volatile: '一句话');
      expect(s.view.display, '');
      await Future<void>.delayed(const Duration(milliseconds: 1400));
      expect(s.view.confirmed, '一句话');
    });
  });

  group('切换模式', () {
    test('从平衡切到即时会把未确认的立刻确认', () {
      final s = _make(TranscriptMode.balanced);
      s.ingest(finalized: '', volatile: 'abc');
      expect(s.view.pending, 'abc');
      s.setMode(TranscriptMode.immediate);
      expect(s.view.confirmed, 'abc');
      expect(s.view.pending, '');
    });
  });
}
