/// 脱离页面的 AI 任务。
///
/// 用户要求：Ask AI 和「总结要点」提交后，即使用户退出页面或返回上一页，
/// 任务也必须继续跑完。所以流水线不能挂在 State 上（State 一 dispose 就没了），
/// 统一搬到这里：单例 + ChangeNotifier，页面只是「订阅者」，
/// 页面没了任务照跑，页面回来了再接着显示结果。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/app_database.dart';
import '../data/recording.dart';
import '../data/recording_repository.dart';
import 'ai_client.dart';
import 'ai_qa_service.dart';
import 'local_keywords.dart';
import 'local_search.dart';
import '../data/relay_service.dart';

// ───────────────────────── Ask AI ─────────────────────────

/// Ask AI 的一次提问任务（同一时间只跑一个）。
class AskJobCenter extends ChangeNotifier {
  AskJobCenter._();

  static final AskJobCenter instance = AskJobCenter._();

  final _qa = AiQaService();
  final _repo = RecordingRepository();

  bool busy = false;
  String? question;
  AskResult? result;
  String? error;

  /// 每次任务开始时的时间戳，页面用它判断结果是不是新的
  DateTime? startedAt;

  /// 开始一次提问。页面可以在提交后立刻离开，流水线照常跑完并落库。
  Future<void> run(String q) async {
    if (busy) return;
    busy = true;
    question = q;
    result = null;
    error = null;
    startedAt = DateTime.now();
    notifyListeners();

    try {
      // ② 本地拆检索条件（不花额度），再本地检索。
      //    以前这一步要发一次模型请求，服务器按请求计次，一次提问扣两次；
      //    拆词不需要理解语义，搬到手机上以后一次提问只发一次请求、只扣一次。
      final all = await _repo.allTranscribed();
      final query = LocalKeywords.build(q, all);
      var snippets = LocalSearch.search(all, query);

      // 问题里一个实词都提不出来（「上次聊的那个事」这种）：
      // 退化为最近几条，让模型自己挑，仍然只发一次请求。
      if (snippets.isEmpty && query.keywords.isEmpty) {
        snippets = LocalSearch.recent(all);
      }

      if (snippets.isEmpty) {
        // 本地确实没有可用的原文 → 不再提交模型，不扣次数
        await _saveHistory(q, 'No matching notes found', notFound: true);
        result = const AskResult(
          answer: 'No matching notes found',
          sources: [],
          notFound: true,
        );
        busy = false;
        notifyListeners();
        return;
      }

      // ③ 只把问题 + 这几段发给模型
      final answer = await _qa.answerWithSnippets(q, snippets);
      await _saveHistory(q, answer.answer, notFound: answer.notFound);
      // 服务器已计一次用量，立刻重拉额度
      unawaited(RelayService.instance.fetchQuota());

      result = answer;
      busy = false;
      notifyListeners();
    } on AiException catch (e) {
      busy = false;
      error = e.message;
      notifyListeners();
    } catch (e) {
      debugPrint('Ask AI job failed: $e');
      busy = false;
      error = 'Something went wrong. Try again later.';
      notifyListeners();
    }
  }

  Future<void> _saveHistory(
    String q,
    String answer, {
    bool notFound = false,
  }) async {
    try {
      await AppDatabase.instance.insertQaHistory(
        question: q,
        answer: answer,
        notFound: notFound,
      );
    } catch (e) {
      debugPrint('Failed to save Q&A history (answer unaffected): $e');
    }
  }
}

// ─────────────────────── 总结要点 ───────────────────────

/// 一条录音的「总结要点」任务状态。
class SummaryJob {
  SummaryJob(this.recordingId);

  final int recordingId;
  bool busy = false;
  bool done = false;

  /// 失败提示；成功时为 null
  String? error;

  /// 更新后的录音（标题 / 纪要 / 标签已落库）
  Recording? updated;

  /// 模型甄别出的待办（还未落库），页面回来时继续显示
  List<TodoDraft> todos = const [];
}

/// 按录音 id 管理总结任务，页面退出不影响。
class SummaryJobCenter extends ChangeNotifier {
  SummaryJobCenter._();

  static final SummaryJobCenter instance = SummaryJobCenter._();

  final _qa = AiQaService();
  final _repo = RecordingRepository();
  final Map<int, SummaryJob> _jobs = {};

  SummaryJob? job(int recordingId) => _jobs[recordingId];

  /// 已生成过的任务里有没有这条录音的结果（页面重新打开时用）
  SummaryJob ensure(int recordingId) =>
      _jobs.putIfAbsent(recordingId, () => SummaryJob(recordingId));

  /// 跑一次完整流程：要点 → 落库（纪要/标题/标签）→ 甄别待办。
  /// 已经跑成功过就不再重复扣次数。
  Future<void> start(Recording recording) async {
    final id = recording.id;
    if (id == null) return;
    final j = ensure(id);
    if (j.busy || j.done) return;

    j
      ..busy = true
      ..error = null;
    notifyListeners();

    try {
      final draft = await _qa.summarize(recording.text);
      // 服务器已计一次用量，立刻重拉额度
      unawaited(RelayService.instance.fetchQuota());

      // 缺陷表要求：要点归纳里要有标题和原文时间，不复述原文
      final stamp = RecordingRepository.defaultTitle(recording.recordedAt);
      final body = StringBuffer();
      if (draft.title.trim().isNotEmpty) {
        body.writeln(draft.title.trim());
      }
      body.writeln(stamp);
      if (draft.points.trim().isNotEmpty) {
        body
          ..writeln()
          ..writeln(draft.points.trim());
      }
      final summaryText = body.toString().trim();

      var updated = recording.copyWith(summary: summaryText);
      await _repo.updateSummary(id, summaryText);

      final newTitle = draft.title.trim();
      if (newTitle.isNotEmpty) {
        await _repo.updateTitle(id, newTitle);
        updated = updated.copyWith(title: newTitle);
      }

      // 只从本机已有标签里挑一个
      final defs = await _repo.tagDefs();
      final picked = await _qa.pickTag(
        summary: summaryText,
        transcript: recording.text,
        tags: defs,
      );
      if (picked != null) {
        final merged = <String>{...updated.tags, picked}.toList();
        await _repo.updateTags(id, merged);
        updated = updated.copyWith(tags: merged);
      }

      j.updated = updated;

      // 纪要落库后，再让模型甄别有没有待办
      final todos = await _qa.extractTodos(
        summary: summaryText,
        transcript: recording.text,
        now: DateTime.now(),
        recordedAt: recording.recordedAt,
      );

      j
        ..todos = todos
        ..busy = false
        ..done = true;
      notifyListeners();
    } on AiException catch (e) {
      j
        ..busy = false
        ..error = e.message;
      notifyListeners();
    } catch (e) {
      debugPrint('Summary job failed: $e');
      j
        ..busy = false
        ..error = 'Failed to generate. Try again later.';
      notifyListeners();
    }
  }
}
