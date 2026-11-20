/// 识别结果显示模式（三档）。
///
/// ⚠️ 这里的 `stableWindow` 是**界面显示层的确认窗口**，
/// 跟苹果语音识别的真实延迟**没有任何关系**：
/// 它只决定「一段 partial 文字在屏幕上保持多久不变，才被当作已确认」。
/// 无论哪一档，引擎吐字的速度和录音链路的时序都不会被改变。
library;

import 'package:shared_preferences/shared_preferences.dart';

enum TranscriptMode {
  /// 即时：收到 partial 立刻确认，屏幕上永远是最新的一版。
  immediate,

  /// 平衡：partial 立刻显示，保持 500ms 不变才确认；
  /// 期间文字继续变化就重新计时；收到 final 立刻确认。
  ///
  /// 默认档位已改成 [immediate]：三档的最终文字与准确率完全相同，
  /// 只是上屏早晚不同，所以默认用最快的。
  balanced,

  /// 稳定：优先展示较稳的结果，未确认的文字先不显示。
  stable,
}

extension TranscriptModeX on TranscriptMode {
  String get label => switch (this) {
        TranscriptMode.immediate => 'Instant',
        TranscriptMode.balanced => 'Balanced',
        TranscriptMode.stable => 'Steady',
      };

  String get description => switch (this) {
        TranscriptMode.immediate =>
          'Every partial update appears on screen right away.',
        TranscriptMode.balanced =>
          'Text appears right away and is confirmed after 500 ms without '
              'changes. Corrections still come through.',
        TranscriptMode.stable =>
          'Only text that has held steady for a while is shown. '
              'Fewer jumps, slightly later text.',
      };

  /// 显示确认窗口。**不是识别延迟参数**。
  Duration get stableWindow => switch (this) {
        TranscriptMode.immediate => Duration.zero,
        TranscriptMode.balanced => const Duration(milliseconds: 500),
        TranscriptMode.stable => const Duration(milliseconds: 1200),
      };

  /// 未确认的文字是否显示（平衡/即时显示，稳定档先藏着）
  bool get showsPending => this != TranscriptMode.stable;

  static TranscriptMode fromStorage(String? raw) {
    for (final m in TranscriptMode.values) {
      if (m.name == raw) return m;
    }
    return TranscriptMode.immediate;
  }
}

/// 模式的内存缓存 + 本地持久化。
class TranscriptModeStore {
  TranscriptModeStore._();

  static const _key = 'transcript_mode';

  /// 最近一次读到的值。录音开始时直接用，避免每次录音都读一次磁盘。
  static TranscriptMode current = TranscriptMode.immediate;

  static Future<TranscriptMode> load() async {
    final p = await SharedPreferences.getInstance();
    current = TranscriptModeX.fromStorage(p.getString(_key));
    return current;
  }

  static Future<void> save(TranscriptMode mode) async {
    current = mode;
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, mode.name);
  }
}
