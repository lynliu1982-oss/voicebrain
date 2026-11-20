/// 数据模型：一条录音记录。
///
/// 严格按审批表定的 8 个字段：
/// 编号 / 音频文件名 / 文字内容 / 录制时间 / 时长 / 标题 / 转写状态 / 纪要内容
///
/// 注意：**音频本身不进数据库**，只存文件名。
/// 音频文件放在 App 私有文件夹里，避免数据库被大文件撑坏。
library;

/// 转写状态。
enum TranscribeStatus {
  /// 录音已保存，但还没开始转写（比如转写被打断、App 被杀）
  pending('pending', 'Pending'),

  /// 正在转写
  running('running', 'Transcribing'),

  /// 转写成功
  done('done', 'Done'),

  /// 转写失败（音频仍在，可重试）
  failed('failed', 'Failed');

  const TranscribeStatus(this.dbValue, this.label);

  /// 存进数据库的值。
  final String dbValue;

  /// 界面上显示的中文。
  final String label;

  static TranscribeStatus fromDb(String? v) {
    for (final s in TranscribeStatus.values) {
      if (s.dbValue == v) return s;
    }
    return TranscribeStatus.pending;
  }
}

/// 一条录音。
class Recording {
  const Recording({
    this.id,
    required this.audioFileName,
    this.text = '',
    required this.recordedAt,
    required this.durationMs,
    required this.title,
    this.status = TranscribeStatus.pending,
    this.summary,
    this.tags = const [],
  });

  /// 编号（数据库自增主键，新建时为 null）
  final int? id;

  /// 音频文件名（不是完整路径，完整路径由 AudioStore 拼）
  final String audioFileName;

  /// 转写出来的全文
  final String text;

  /// 录制时间
  final DateTime recordedAt;

  /// 时长（毫秒）
  final int durationMs;

  /// 标题，默认是日期时间，用户可改
  final String title;

  /// 转写状态
  final TranscribeStatus status;

  /// AI 纪要内容（付费功能生成后存这里）
  final String? summary;

  /// 标签（第 23 条：分类管理）。存在一行里，用逗号分隔，不用额外表。
  final List<String> tags;

  /// 时长显示成 0:00 形式
  String get durationLabel {
    final total = durationMs ~/ 1000;
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  Recording copyWith({
    int? id,
    String? audioFileName,
    String? text,
    DateTime? recordedAt,
    int? durationMs,
    String? title,
    TranscribeStatus? status,
    String? summary,
    List<String>? tags,
    bool clearSummary = false,
  }) {
    return Recording(
      id: id ?? this.id,
      audioFileName: audioFileName ?? this.audioFileName,
      text: text ?? this.text,
      recordedAt: recordedAt ?? this.recordedAt,
      durationMs: durationMs ?? this.durationMs,
      title: title ?? this.title,
      status: status ?? this.status,
      summary: clearSummary ? null : (summary ?? this.summary),
      tags: tags ?? this.tags,
    );
  }

  @override
  String toString() =>
      'Recording(id=$id, title=$title, status=${status.dbValue}, '
      'duration=$durationLabel, textLen=${text.length}, tags=$tags)';
}
