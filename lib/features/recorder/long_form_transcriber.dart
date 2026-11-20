/// 长录音转写：自动切片 + 按顺序合并成一篇完整文稿。
///
/// ## 要解决的问题
///
/// 1. **一小时录音**：苹果/任何引擎单次都吃不下，必须切片。
/// 2. **只留最后一句**：识别引擎每次返回的是"到目前为止的完整假设"，
///    如果按段独立识别又不合并，就会变成"只说最后一段"。
/// 3. **两个人说话丢前一个**：识别引擎默认按"单人连续说话"建模，
///    换人时会把前一个人的话覆盖掉。解法是切片足够短、段内不换人，
///    并且每段都独立完整保留，最后按时间顺序拼接。
/// 4. **切缝丢字**：切在半个词中间会两头都不完整，
///    所以相邻两段之间留 [overlapSeconds] 秒重叠，
///    合并时把重叠部分的重复文字裁掉。
///
/// ## 合并策略（关键）
///
/// 每段识别出的文字是**该段自己的完整内容**（不是累加）。
/// 按顺序追加；相邻两段有重叠时间，用"最长公共后缀/前缀"去重。
library;

import 'package:flutter/foundation.dart';

import 'transcriber_engine.dart';

/// 切片参数。
class SlicePlan {
  const SlicePlan({
    required this.index,
    required this.startSeconds,
    required this.endSeconds,
  });

  final int index;

  /// 起始秒（含）
  final int startSeconds;

  /// 结束秒（不含）
  final int endSeconds;

  int get seconds => endSeconds - startSeconds;
}

/// 把总时长切成若干段。
///
/// - 每段最长 [maxSeconds]，默认 45 秒（苹果安全上限 55 秒以内）
/// - 相邻段重叠 [overlapSeconds]，默认 3 秒
/// - 最后一段长度不足 [minSeconds] 时并入前一段，避免出现几秒的碎片
List<SlicePlan> planSlices(
  int totalSeconds, {
  int maxSeconds = 45,
  int overlapSeconds = 3,
  int minSeconds = 5,
}) {
  if (totalSeconds <= 0) return const [];
  if (totalSeconds <= maxSeconds) {
    return [SlicePlan(index: 0, startSeconds: 0, endSeconds: totalSeconds)];
  }

  final step = (maxSeconds - overlapSeconds).clamp(1, maxSeconds);
  final plans = <SlicePlan>[];
  var start = 0;
  var index = 0;

  while (start < totalSeconds) {
    var end = (start + maxSeconds).clamp(0, totalSeconds);
    // 尾段太短就并进当前段
    if (totalSeconds - end > 0 && totalSeconds - end < minSeconds) {
      end = totalSeconds;
    }
    plans.add(
      SlicePlan(index: index++, startSeconds: start, endSeconds: end),
    );
    if (end >= totalSeconds) break;
    start += step;
  }

  return plans;
}

/// 一段的识别结果。
class SliceResult {
  const SliceResult({
    required this.plan,
    required this.text,
    this.failed = false,
    this.failure,
  });

  final SlicePlan plan;
  final String text;
  final bool failed;
  final TranscribeFailure? failure;
}

/// 长录音转写结果。
class LongFormResult {
  const LongFormResult({
    required this.text,
    required this.slices,
    required this.failedSlices,
  });

  /// 合并后的完整文稿
  final String text;

  final int slices;

  /// 失败的段数（失败段留占位标记，不中断整体）
  final int failedSlices;

  bool get isEmpty => text.trim().isEmpty;
}

/// 长录音转写器。
class LongFormTranscriber {
  LongFormTranscriber({
    required this.engine,
    this.maxSliceSeconds = 45,
    this.overlapSeconds = 3,
    this.onProgress,
    this.onPartialText,
  });

  final TranscriberEngine engine;
  final int maxSliceSeconds;
  final int overlapSeconds;

  /// 进度回调：已完成段 / 总段数
  final void Function(int done, int total)? onProgress;

  /// 每段完成后回调"到目前为止合并好的全文"，
  /// 用于**实时写入数据库**——中途杀掉 App 也不丢已识别部分。
  final Future<void> Function(String partialText)? onPartialText;

  /// 主流程。
  ///
  /// [totalSeconds] 由调用方用播放器读出（本模块不碰平台音频 API）。
  /// [extractSlice] 由调用方提供"从原文件截出 [start,end) 秒生成临时文件"的能力，
  /// 因为截音频要用平台相关库（ffmpeg / just_audio 等）。
  Future<LongFormResult> transcribe({
    required int totalSeconds,
    required Future<String> Function(SlicePlan plan) extractSlice,
  }) async {
    final plans = planSlices(
      totalSeconds,
      maxSeconds: maxSliceSeconds,
      overlapSeconds: overlapSeconds,
    );

    if (plans.isEmpty) {
      return const LongFormResult(text: '', slices: 0, failedSlices: 0);
    }

    // 短视频一次搞定，不需要切片与合并
    if (plans.length == 1) {
      final r = await engine.transcribe(await extractSlice(plans.first));
      return LongFormResult(
        text: r.text.trim(),
        slices: 1,
        failedSlices: 0,
      );
    }

    final merged = <String>[];
    var failed = 0;

    for (var i = 0; i < plans.length; i++) {
      final plan = plans[i];
      String sliceText = '';
      try {
        final path = await extractSlice(plan);
        final r = await engine.transcribe(path);
        sliceText = r.text.trim();
        if (sliceText.isEmpty) {
          failed++;
        }
      } on TranscriberException catch (e) {
        failed++;
        debugPrint('第 ${plan.index + 1} 段识别失败: ${e.message}');
      } catch (e) {
        failed++;
        debugPrint('第 ${plan.index + 1} 段识别异常: $e');
      }

      if (sliceText.isNotEmpty) {
        merged.add(sliceText);
      }

      // 每段结束就把"到目前为止的全文"交给上层落库
      final soFar = _joinParts(merged);
      await onPartialText?.call(soFar);

      onProgress?.call(i + 1, plans.length);
    }

    return LongFormResult(
      text: _joinParts(merged),
      slices: plans.length,
      failedSlices: failed,
    );
  }

  /// 把各段文字按顺序拼成一篇。
  ///
  /// 相邻段有重叠时间，会重复同一句话；
  /// 这里去掉后一段开头与已合并内容尾部重复的部分。
  static String _joinParts(List<String> parts) {
    final buffer = StringBuffer();
    for (final raw in parts) {
      final part = raw.trim();
      if (part.isEmpty) continue;

      if (buffer.isEmpty) {
        buffer.write(part);
        continue;
      }

      final existing = buffer.toString();
      final overlap = _longestOverlapSuffixPrefix(existing, part);
      final tail = overlap > 0 ? part.substring(overlap) : part;

      if (tail.isEmpty) continue;
      if (_needsSeparator(existing, tail)) buffer.write(' ');
      buffer.write(tail);
    }
    return buffer.toString();
  }

  /// 已合并文本的**后缀**与下一段文本的**前缀**的最长重合长度。
  ///
  /// 最多比对 120 字，避免长文本 O(n²)。
  static int _longestOverlapSuffixPrefix(String a, String b) {
    final maxCheck = a.length < 120 ? a.length : 120;
    final maxB = b.length < maxCheck ? b.length : maxCheck;
    for (var len = maxB; len >= 4; len--) {
      if (a.substring(a.length - len) == b.substring(0, len)) return len;
    }
    return 0;
  }

  /// 中文直接接；英文单词之间补空格。
  static bool _needsSeparator(String existing, String next) {
    if (existing.isEmpty || next.isEmpty) return false;
    final last = existing.codeUnitAt(existing.length - 1);
    final first = next.codeUnitAt(0);
    const cjkStart = 0x4E00, cjkEnd = 0x9FFF;
    final lastCjk = last >= cjkStart && last <= cjkEnd;
    final firstCjk = first >= cjkStart && first <= cjkEnd;
    if (lastCjk || firstCjk) return false;
    return true;
  }
}

/// 判断文件是否可能是长录音（按字节数粗估）。
///
/// m4a 语音约 16KB/秒；阈值给宽一点，避免误判。
bool looksLongForm(int fileBytes, {int bytesPerSecond = 16000}) {
  if (fileBytes <= 0) return false;
  return fileBytes ~/ bytesPerSecond > 45;
}

/// 供 UI 显示的一行进度文案。
String progressLabel(int done, int total) => '转写中 $done/$total';
