/// 日记生成：某一个自然日的全部笔记 → 一篇日记。
///
/// 纯手动：只有在日记页点那一行右侧的小铅笔才会生成；
/// 每天最多写 3 次，后写的覆盖前写的。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../ai/ai_qa_service.dart';
import '../../data/diary_repository.dart';
import '../../data/recording_repository.dart';
import '../../data/relay_service.dart';

/// 每天允许写几次
const kDiaryWritesPerDay = 3;

/// 一次写作的结果
enum DiaryWriteResult {
  /// 写成功（或覆盖成功）
  written,

  /// 当天已经写满 3 次
  limitReached,

  /// 当天没有可用的笔记
  noNotes,

  /// 模型返回失败
  failed,
}

class DiaryService {
  /// 'YYYY-MM-DD'
  static String key(DateTime d) {
    final mm = d.month.toString().padLeft(2, '0');
    final dd = d.day.toString().padLeft(2, '0');
    return '${d.year}-$mm-$dd';
  }

  /// 某一天还能写几次（0 = 已写满）
  static Future<int> remaining(DateTime day) async {
    final entry = await DiaryRepository().forDay(key(day));
    final used = entry?.writes ?? 0;
    final left = kDiaryWritesPerDay - used;
    return left < 0 ? 0 : left;
  }

  /// 写某一天的日记（会覆盖这一天的旧内容）
  static Future<DiaryWriteResult> write(DateTime day) async {
    final dayKey = key(day);
    final diaryRepo = DiaryRepository();

    final existing = await diaryRepo.forDay(dayKey);
    final used = existing?.writes ?? 0;
    if (used >= kDiaryWritesPerDay) return DiaryWriteResult.limitReached;

    final recs = await RecordingRepository().listAll();
    final sameDay = recs.where((r) {
      final d = r.recordedAt;
      return d.year == day.year &&
          d.month == day.month &&
          d.day == day.day &&
          r.text.trim().isNotEmpty;
    }).toList();

    if (sameDay.isEmpty) return DiaryWriteResult.noNotes;

    // 按录音发生顺序叙述
    sameDay.sort((a, b) => a.recordedAt.compareTo(b.recordedAt));

    final sources = sameDay.map((r) {
      final hh = r.recordedAt.hour.toString().padLeft(2, '0');
      final mi = r.recordedAt.minute.toString().padLeft(2, '0');
      return DiarySource(
        title: r.title.trim().isEmpty
            ? RecordingRepository.defaultTitle(r.recordedAt)
            : r.title.trim(),
        timeLabel: '$hh:$mi',
        text: r.text,
      );
    }).toList();

    final qa = AiQaService();
    try {
      final draft = await qa.writeDiary(dayLabel: dayKey, notes: sources);
      // 服务器已计一次用量，立刻重拉额度
      unawaited(RelayService.instance.fetchQuota());
      if (draft == null) return DiaryWriteResult.failed;
      await diaryRepo.save(
        day: dayKey,
        title: draft.title,
        content: draft.content,
        sourceCount: sources.length,
        writes: used + 1,
      );
      return DiaryWriteResult.written;
    } catch (e) {
      debugPrint('Diary write failed for $dayKey: $e');
      return DiaryWriteResult.failed;
    } finally {
      qa.dispose();
    }
  }
}
