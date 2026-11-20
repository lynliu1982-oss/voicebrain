/// 录音仓库：把录音控制器、数据库、音频文件三样串起来。
///
/// 核心职责之一是 **孤儿音频找回**：
/// 用户录音中强杀 App 时，音频文件已经写在磁盘上，但数据库可能没来得及写。
/// App 下次启动时调用 [recoverOrphanAudio]，扫描文件夹，
/// 把「文件在、数据库没有」的音频补成一条记录（状态=待转写），音频不丢。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'app_database.dart';
import 'audio_store.dart';
import 'recording.dart';

class RecordingRepository {
  RecordingRepository({AppDatabase? db}) : _db = db ?? AppDatabase.instance;

  final AppDatabase _db;

  /// 列表（按时间倒序）
  Future<List<Recording>> listAll() => _db.allDescending();

  Future<Recording?> byId(int id) => _db.byId(id);

  Future<List<Recording>> allTranscribed() => _db.allTranscribed();

  /// 保存一条新录音。返回写入后的 id。
  Future<int> saveNew({
    required String fileName,
    required DateTime startedAt,
    required Duration duration,
    String text = '',
    required TranscribeStatus status,
  }) async {
    final r = Recording(
      audioFileName: fileName,
      text: text,
      recordedAt: startedAt,
      durationMs: duration.inMilliseconds,
      title: defaultTitle(startedAt),
      status: status,
    );
    return _db.insert(r);
  }

  Future<void> updateTitle(int id, String title) =>
      _db.updateTitle(id, title.trim().isEmpty ? '' : title.trim());

  /// 更新标签（第 23 条）
  Future<void> updateTags(int id, List<String> tags) =>
      _db.updateTags(id, tags);

  /// 收集库里出现过的所有标签，供标签面板复用
  Future<List<String>> allTags() async {
    final all = await _db.allDescending();
    final set = <String>{};
    for (final r in all) {
      set.addAll(r.tags);
    }
    final list = set.toList()..sort();
    return list;
  }

  /// 第 26 条：全量标签（默认自带「工作」「生活」+ 用户自己加的）
  Future<List<String>> tagDefs() => _db.tagDefs();

  /// 第 26 条：新增标签
  Future<void> addTag(String name) => _db.addTagDef(name);

  /// 第 26 条：删除标签（同时从所有录音上摘掉，录音本身不动）
  Future<void> removeTag(String name) => _db.removeTagDef(name);

  Future<void> updateTranscription(
    int id,
    String text,
    TranscribeStatus status,
  ) =>
      _db.updateTranscription(id, text, status);

  Future<void> updateSummary(int id, String? summary) =>
      _db.updateSummary(id, summary);

  /// 改录制时间。
  ///
  /// 标题如果还是系统自动生成的「2026-11-15 15:30」那种，
  /// 就跟着新时间一起改，免得标题和时间对不上。用户自己改过的标题不动。
  Future<void> updateRecordedAt(int id, DateTime t) async {
    await _db.updateRecordedAt(id, t);

    final r = await _db.byId(id);
    if (r == null) return;
    final oldAuto = defaultTitle(r.recordedAt);
    if (r.title.trim() == oldAuto) {
      await _db.updateTitle(id, defaultTitle(t));
    }
  }

  /// 删除记录，同时把音频文件也删掉。
  Future<void> delete(Recording r) async {
    final id = r.id;
    await AudioStore.instance.delete(r.audioFileName);
    if (id != null) {
      await _db.deleteById(id);
    }
  }

  /// 默认标题：用录制时间，如「2026-11-15 15:30」
  static String defaultTitle(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}';
  }

  /// 找回孤儿音频：文件存在但数据库没有记录 → 补一条记录。
  ///
  /// 返回补回的条数（用于日志/提示）。
  Future<int> recoverOrphanAudio() async {
    try {
      final files = await AudioStore.instance.listAllFileNames();
      if (files.isEmpty) return 0;

      final existing = await _db.allDescending();
      final known = existing.map((r) => r.audioFileName).toSet();

      var recovered = 0;
      for (final name in files) {
        if (known.contains(name)) continue;

        final size = await AudioStore.instance.sizeOf(name);
        // 空文件没意义，跳过（可能是刚创建还没写）
        if (size <= 0) continue;

        final startedAt =
            AudioStore.startedAtFromFileName(name) ?? DateTime.now();

        await _db.insert(Recording(
          audioFileName: name,
          text: '',
          recordedAt: startedAt,
          // 时长拿不准就先记 0，详情页播放时按实际文件为准
          durationMs: 0,
          title: defaultTitle(startedAt),
          status: TranscribeStatus.pending,
        ));
        recovered++;
      }

      if (recovered > 0) {
        debugPrint('Recovered $recovered interrupted recordings');
      }
      return recovered;
    } catch (e) {
      debugPrint('找回孤儿音频失败: $e');
      return 0;
    }
  }
}
