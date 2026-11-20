import 'package:flutter_test/flutter_test.dart';
import 'package:memory_voice/data/recording.dart';
import 'package:memory_voice/data/audio_store.dart';

void main() {
  group('TranscribeStatus', () {
    test('数据库值可往返', () {
      for (final s in TranscribeStatus.values) {
        expect(TranscribeStatus.fromDb(s.dbValue), s);
      }
    });

    test('未知值回落到 pending，不抛异常', () {
      expect(TranscribeStatus.fromDb('garbage'), TranscribeStatus.pending);
      expect(TranscribeStatus.fromDb(null), TranscribeStatus.pending);
    });
  });

  group('Recording', () {
    test('时长格式化：小于一分钟', () {
      final r = Recording(
        audioFileName: 'a.m4a',
        recordedAt: DateTime(2026, 11, 15),
        durationMs: 5000,
        title: 't',
      );
      expect(r.durationLabel, '0:05');
    });

    test('时长格式化 0 秒', () {
      final r = Recording(
        audioFileName: 'a.m4a',
        recordedAt: DateTime(2026, 11, 15),
        durationMs: 0,
        title: 't',
      );
      expect(r.durationLabel, '0:00');
    });

    test('时长格式化 65 秒 -> 1:05', () {
      final r = Recording(
        audioFileName: 'a.m4a',
        recordedAt: DateTime(2026, 11, 15),
        durationMs: 65000,
        title: 't',
      );
      expect(r.durationLabel, '1:05');
    });

    test('时长格式化整分钟进位', () {
      final r = Recording(
        audioFileName: 'a.m4a',
        recordedAt: DateTime(2026, 11, 15),
        durationMs: 600000,
        title: 't',
      );
      expect(r.durationLabel, '10:00');
    });

    test('copyWith 能改标题且保留其他字段', () {
      final r = Recording(
        id: 7,
        audioFileName: 'a.m4a',
        recordedAt: DateTime(2026, 11, 15),
        durationMs: 1000,
        title: '旧标题',
        text: '内容',
      );
      final n = r.copyWith(title: '新标题');
      expect(n.title, '新标题');
      expect(n.id, 7);
      expect(n.text, '内容');
      expect(n.durationMs, 1000);
    });

    test('copyWith 能设置纪要', () {
      final r = Recording(
        audioFileName: 'a.m4a',
        recordedAt: DateTime(2026, 11, 15),
        durationMs: 1000,
        title: 't',
      );
      expect(r.copyWith(summary: '纪要').summary, '纪要');
    });

    test('copyWith clearSummary 能清空纪要', () {
      final r = Recording(
        audioFileName: 'a.m4a',
        recordedAt: DateTime(2026, 11, 15),
        durationMs: 1000,
        title: 't',
        summary: '旧纪要',
      );
      expect(r.copyWith(clearSummary: true).summary, isNull);
    });
  });

  group('AudioStore.startedAtFromFileName', () {
    test('能从合法文件名解析出时间', () {
      final t = DateTime.fromMillisecondsSinceEpoch(1763200000000);
      final name = AudioStore.newFileName(t);
      final back = AudioStore.startedAtFromFileName(name);
      expect(back, isNotNull);
      expect(back!.millisecondsSinceEpoch, 1763200000000);
    });

    test('非法文件名返回 null，不崩溃', () {
      expect(AudioStore.startedAtFromFileName('funny.m4a'), isNull);
      expect(AudioStore.startedAtFromFileName('rec_abc.m4a'), isNull);
      expect(AudioStore.startedAtFromFileName(''), isNull);
    });

    test('文件名唯一：不同时刻产生不同名字', () {
      final a = AudioStore.newFileName(DateTime(2026, 11, 15, 10, 0, 0));
      final b = AudioStore.newFileName(DateTime(2026, 11, 15, 10, 0, 1));
      expect(a, isNot(b));
    });
  });
}
