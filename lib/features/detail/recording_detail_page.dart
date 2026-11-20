/// 详情页 —— 看转录稿、改标题、导出、重试转写。
///
/// 按审批表：
/// - 标题可改（点一下变输入框），改完即时存
/// - 转录稿全文可看可滚动
/// - 导出这条的音频 + 文字（免费，不锁）
/// - AI 纪要区：免费用户看得到入口但进不去（第 2 天接）
library;

import 'package:flutter/material.dart';

import '../../ai/ai_jobs.dart';
import '../../ai/ai_qa_service.dart';
import '../../data/recording.dart';
import '../../data/recording_repository.dart';
import '../../data/subscription_service.dart';
import '../../data/todo_repository.dart';
import '../export/export_service.dart';
import '../export/export_sheet.dart';
import '../paywall/paywall_sheet.dart';
import '../todo/todo_page.dart';
import 'audio_player_bar.dart';
import 'tag_sheet.dart';
import 'transcript_editor_page.dart';

/// 次要文字色（编辑/转发这类轻量操作）
const _mutedGray = Color(0xFF8A8A85);

class RecordingDetailPage extends StatefulWidget {
  const RecordingDetailPage({
    super.key,
    required this.recordingId,
    this.highlightQuote,
    this.highlightOffset,
  });

  final int recordingId;

  /// 第 13 条：从 AI 答案点出处进来时，要定位的原句
  final String? highlightQuote;

  /// 原句在全文中的字符位置（为空时按 [highlightQuote] 自行查找）
  final int? highlightOffset;

  @override
  State<RecordingDetailPage> createState() => _RecordingDetailPageState();
}

class _RecordingDetailPageState extends State<RecordingDetailPage> {
  final _repo = RecordingRepository();

  Recording? _recording;
  bool _loading = true;
  bool _editingTitle = false;
  late final TextEditingController _titleCtrl;

  /// 转录稿区域的滚动控制器（用于定位到原句）
  final _transcriptScroll = ScrollController();

  /// 已定位过，避免重复跳动
  bool _didLocate = false;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController();
    _load();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _transcriptScroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await _repo.byId(widget.recordingId);
    if (!mounted) return;
    setState(() {
      _recording = r;
      _titleCtrl.text = r?.title ?? '';
      _loading = false;
    });
    // 第 13 条：从 AI 出处跳进来时，滚动定位到原句
    if (r != null && widget.highlightQuote != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToQuote(r.text);
      });
    }
  }

  /// 把转录稿滚到原句位置。
  ///
  /// 做法：在转录稿内部按「字符位置 / 总字符数」估算滚动比例。
  /// 字体大小固定时这个估算够用；找不到就停在顶部，不报错
  /// （定位是增强，不是必须）。
  void _scrollToQuote(String fullText) {
    if (_didLocate || !_transcriptScroll.hasClients) return;

    var offsetChar = widget.highlightOffset;
    if (offsetChar == null) {
      final q = widget.highlightQuote;
      if (q != null && q.trim().isNotEmpty) {
        final idx = fullText.indexOf(q.trim());
        if (idx >= 0) offsetChar = idx;
      }
    }
    if (offsetChar == null) return;

    _didLocate = true;

    final total = fullText.length;
    if (total <= 0) return;
    final ratio = (offsetChar / total).clamp(0.0, 1.0);

    final max = _transcriptScroll.position.maxScrollExtent;
    // 让原句落在可视区偏上的位置，而不是贴底
    final target = (max * ratio).clamp(0.0, max);

    _transcriptScroll.animateTo(
      target,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
    );
  }

  Future<void> _saveTitle() async {
    final r = _recording;
    final id = r?.id;
    if (r == null || id == null) return;
    final t = _titleCtrl.text.trim();
    final finalTitle =
        t.isEmpty ? RecordingRepository.defaultTitle(r.recordedAt) : t;
    await _repo.updateTitle(id, finalTitle);
    if (!mounted) return;
    setState(() {
      _editingTitle = false;
      _recording = r.copyWith(title: finalTitle);
    });
  }

  /// 标签（第 23 条）。
  Future<void> _editTags() async {
    final r = _recording;
    final id = r?.id;
    if (r == null || id == null) return;

    // 标签面板要列全：标签管理里定义的全部标签（即使还没用在任何录音上）
    // + 录音上用过的标签 + 这条自己带的
    final defs = await _repo.tagDefs();
    final used = await _repo.allTags();
    final all = <String>[
      ...defs,
      ...used.where((t) => !defs.contains(t)),
      ...r.tags.where((t) => !defs.contains(t) && !used.contains(t)),
    ];
    if (!mounted) return;

    final picked = await showTagSheet(
      context,
      current: r.tags,
      allTags: all,
    );
    if (picked == null || !mounted) return;

    // 面板里临时新建的标签也登记成正式标签，下次才会自动列出来
    for (final t in picked) {
      if (!defs.contains(t)) await _repo.addTag(t);
    }

    await _repo.updateTags(id, picked);
    if (!mounted) return;
    setState(() => _recording = r.copyWith(tags: picked));
  }

  /// 导出（第 21 条）：弹面板让用户选 txt / word / pdf / png，
  /// 生成后交给系统分享面板，不申请额外权限。
  ///
  /// 第 32 条：转录稿和会议纪要各自导出自己那块内容。
  Future<void> _export(ExportSection section) async {
    final r = _recording;
    if (r == null) return;
    await showExportSheet(context, r, section: section);
  }

  /// 编辑 AI 要点归纳
  Future<void> _editSummary() async {
    final r = _recording;
    final id = r?.id;
    if (r == null || id == null) return;

    final ctrl = TextEditingController(text: r.summary ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit key points'),
        content: SizedBox(
          width: double.maxFinite,
          height: 320,
          child: TextField(
            controller: ctrl,
            maxLines: null,
            expands: true,
            textAlignVertical: TextAlignVertical.top,
            decoration: const InputDecoration(
              hintText: 'Edit directly, then tap Save',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (result == null || !mounted) return;
    final text = result.trim();
    await _repo.updateSummary(id, text.isEmpty ? null : text);
    if (!mounted) return;
    setState(() => _recording = r.copyWith(summary: text.isEmpty ? null : text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Key points saved')),
    );
  }

  Future<void> _delete() async {
    final r = _recording;
    if (r == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this note?'),
        content: const Text('The audio file and text will both be deleted. This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _repo.delete(r);
      if (mounted) Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Details'),
        actions: [
          // 第 23 条：给这条录音打标签
          IconButton(
            icon: const Icon(Icons.sell_outlined),
            tooltip: 'Tags',
            onPressed: _recording == null ? null : _editTags,
          ),
          // 第 32 条：顶部的转发、导出都去掉，导出挪进各自模块里
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Delete',
            onPressed: _recording == null ? null : _delete,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _recording == null
              ? const Center(child: Text('Note not found'))
              : _buildBody(_recording!),
    );
  }

  Widget _buildBody(Recording r) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
      children: [
        // 标题（可编辑）
        if (_editingTitle)
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _titleCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'Title',
                    border: UnderlineInputBorder(),
                  ),
                  onSubmitted: (_) => _saveTitle(),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.check),
                onPressed: _saveTitle,
              ),
            ],
          )
        else
          InkWell(
            onTap: () {
              // 点大标题就地变成输入框。
              // 标题是日期（没起过名）时，先清空，避免用户要手动删掉一整串日期。
              final isDateTitle = r.title ==
                  RecordingRepository.defaultTitle(r.recordedAt);
              _titleCtrl.text = isDateTitle ? '' : r.title;
              _titleCtrl.selection = TextSelection.collapsed(
                offset: _titleCtrl.text.length,
              );
              setState(() => _editingTitle = true);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      r.title,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(Icons.edit_outlined,
                      size: 18, color: scheme.outline),
                ],
              ),
            ),
          ),

        const SizedBox(height: 4),
        Row(
          children: [
            Icon(Icons.schedule, size: 14, color: scheme.outline),
            const SizedBox(width: 4),
            Text(
              '${RecordingRepository.defaultTitle(r.recordedAt)} · '
              '${r.durationLabel}',
              style: TextStyle(fontSize: 12, color: scheme.outline),
            ),
            const SizedBox(width: 10),
            _StatusPill(status: r.status),
          ],
        ),

        const SizedBox(height: 20),
        // 播放条：录音 App 必须能重听
        AudioPlayerBar(fileName: r.audioFileName),

        Row(
          children: [
            const _SectionLabel('Transcript'),
            const Spacer(),
            // 第 26 条：导出放在「转录稿」右边、「编辑」左边
            // （用户在缺陷表里要求：转发模块删掉，只留导出和编辑）
            _HeaderAction(
              icon: Icons.ios_share,
              label: 'Export',
              onTap: () => _export(ExportSection.transcript),
            ),
            _HeaderAction(
              icon: Icons.edit_outlined,
              label: 'Edit',
              onTap: () => _editTranscript(r),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          constraints: const BoxConstraints(
            // 转录稿给一个高度上限，内部可滚动。
            // 这样从 AI 出处跳进来时才能精确滚到原句位置。
            minHeight: 80,
            maxHeight: 420,
          ),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(14),
          ),
          child: r.text.trim().isEmpty
              ? _EmptyTranscription(
                  r: r,
                  onRetry: _retryHint,
                  onManualEdit: () => _editTranscript(r),
                )
              : Scrollbar(
                  controller: _transcriptScroll,
                  thumbVisibility: false,
                  child: SingleChildScrollView(
                    controller: _transcriptScroll,
                    child: _HighlightedTranscript(
                      text: r.text,
                      highlight: widget.highlightQuote,
                    ),
                  ),
                ),
        ),

        const SizedBox(height: 24),
        Row(
          children: [
            const Expanded(child: _SectionLabel('AI Key Points')),
            // 纪要能导出（只导纪要这块）、能编辑
            if ((r.summary ?? '').trim().isNotEmpty)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _HeaderAction(
                    icon: Icons.ios_share,
                    label: 'Export',
                    onTap: () => _export(ExportSection.summary),
                  ),
                  _HeaderAction(
                    icon: Icons.edit_outlined,
                    label: 'Edit',
                    onTap: _editSummary,
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 8),
        _SummarySection(
          recording: r,
          onUpdated: (updated) {
            if (!mounted) return;
            setState(() => _recording = updated);
            // 要点归纳回填标题后，标题输入框同步成新标题
            if (updated.title.isNotEmpty && updated.title != _titleCtrl.text) {
              _titleCtrl.text = updated.title;
            }
          },
        ),
      ],
    );
  }

  /// 手动编辑转录稿。
  ///
  /// 转写失败、识别有错、或者用户只是想补充内容时，都必须能改。
  Future<void> _editTranscript(Recording r) async {
    final id = r.id;
    if (id == null) return;

    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => TranscriptEditorPage(
          initialText: r.text,
          title: r.title,
        ),
      ),
    );

    if (result == null) return; // 用户取消

    // 保存回数据库。手动编辑过就视为"已转写"，否则列表一直显示失败。
    final newStatus = result.trim().isEmpty
        ? TranscribeStatus.failed
        : TranscribeStatus.done;
    await _repo.updateTranscription(id, result, newStatus);

    final updated = r.copyWith(text: result, status: newStatus);
    if (!mounted) return;
    setState(() => _recording = updated);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Saved')),
    );
  }

  void _retryHint() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Retry transcription is coming in the next version; the audio is saved safely.'),
      ),
    );
  }
}

/// 转录稿正文，可选高亮原句（第 13 条：从 AI 出处跳回来时标出那一句）。
class _HighlightedTranscript extends StatelessWidget {
  const _HighlightedTranscript({required this.text, this.highlight});

  final String text;

  /// 要高亮的原句；为空则整段普通显示
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const base = TextStyle(fontSize: 15, height: 1.7);

    final q = highlight?.trim() ?? '';
    if (q.isEmpty) {
      return SelectableText(text, style: base);
    }

    final idx = text.indexOf(q);
    if (idx < 0) {
      // 原句在当前正文里找不到（可能用户改过），就普通显示
      return SelectableText(text, style: base);
    }

    return SelectableText.rich(
      TextSpan(
        style: base,
        children: [
          TextSpan(text: text.substring(0, idx)),
          TextSpan(
            text: text.substring(idx, idx + q.length),
            style: TextStyle(
              backgroundColor: scheme.primary.withValues(alpha: 0.18),
              fontWeight: FontWeight.w600,
            ),
          ),
          TextSpan(text: text.substring(idx + q.length)),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// 模块标题右侧的轻量操作（转发 / 导出 / 编辑）。
class _HeaderAction extends StatelessWidget {
  const _HeaderAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: _mutedGray),
            const SizedBox(width: 3),
            Text(
              label,
              style: const TextStyle(fontSize: 12, color: _mutedGray),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});
  final TranscribeStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = status == TranscribeStatus.failed
        ? scheme.error
        : status == TranscribeStatus.done
            ? scheme.primary
            : scheme.outline;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(status.label,
          style: TextStyle(fontSize: 11, color: color)),
    );
  }
}

class _EmptyTranscription extends StatelessWidget {
  const _EmptyTranscription({
    required this.r,
    required this.onRetry,
    required this.onManualEdit,
  });

  final Recording r;
  final VoidCallback onRetry;
  final VoidCallback onManualEdit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final failed = r.status == TranscribeStatus.failed;
    return Column(
      children: [
        Icon(
          failed ? Icons.error_outline : Icons.hourglass_empty,
          size: 32,
          color: scheme.outline,
        ),
        const SizedBox(height: 10),
        Text(
          failed ? 'No text recognized' : 'Not transcribed yet',
          style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 4),
        Text(
          'Audio is saved safely and will not be lost.',
          style: TextStyle(fontSize: 12, color: scheme.outline),
        ),
        const SizedBox(height: 14),
        // 手动填写：录音 App 必须允许用户自己补内容
        FilledButton.tonalIcon(
          onPressed: onManualEdit,
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Type manually'),
        ),
        if (failed) ...[
          const SizedBox(height: 6),
          TextButton(
            onPressed: onRetry,
            child: const Text('Retry transcription', style: TextStyle(fontSize: 13)),
          ),
        ],
      ],
    );
  }
}


/// AI 会议纪要区。
///
/// 行为（审批表）：
/// - 免费用户：看得到入口，点进去是付费墙
/// - 付费/试用：点「生成纪要」→ 转圈 → 出纪要 → 落库，下次进来直接看
/// - 已经生成过：直接展示，不重复生成
class _SummarySection extends StatefulWidget {
  const _SummarySection({required this.recording, required this.onUpdated});

  final Recording recording;
  final ValueChanged<Recording> onUpdated;

  @override
  State<_SummarySection> createState() => _SummarySectionState();
}

class _SummarySectionState extends State<_SummarySection> {
  final _jobs = SummaryJobCenter.instance;
  bool _busy = false;
  bool _canUse = false;
  bool _statusLoaded = false;

  /// AI 从纪要里甄别出的待办（还没落库）；勾选后加进待办页
  List<TodoDraft> _todoDrafts = const [];
  final Set<int> _todoSelected = {};
  bool _addingTodos = false;
  /// 上次一键加入了几条，用于卡片收起后的提示
  int _todoAddedCount = 0;

  /// 已经往详情页回推过的任务结果，避免重复 onUpdated
  DateTime? _appliedAt;
  String? _lastError;

  @override
  void initState() {
    super.initState();
    _loadStatus();
    _jobs.addListener(_onJobChanged);
    // 页面重新打开时，任务可能已经在后台跑完 —— 直接把结果接上
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncFromJob();
    });
  }

  Future<void> _loadStatus() async {
    final can = await SubscriptionService.instance.canUseAi();
    if (!mounted) return;
    setState(() {
      _canUse = can;
      _statusLoaded = true;
    });
  }

  @override
  void dispose() {
    _jobs.removeListener(_onJobChanged);
    super.dispose();
  }

  void _onJobChanged() {
    if (!mounted) return;
    _syncFromJob();
  }

  /// 把后台任务的状态同步到页面上（任务本身不受页面存亡影响）
  void _syncFromJob() {
    final id = widget.recording.id;
    if (id == null) return;
    final j = _jobs.job(id);
    if (j == null) return;

    if (j.error != null && j.error != _lastError) {
      _lastError = j.error;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(j.error!)),
      );
    }

    setState(() {
      _busy = j.busy;
      if (j.todos.isNotEmpty) {
        _todoDrafts = j.todos;
        _todoSelected
          ..clear()
          ..addAll(List.generate(j.todos.length, (i) => i));
      }
    });

    final updated = j.updated;
    if (updated != null && !j.busy && _appliedAt == null) {
      _appliedAt = DateTime.now();
      widget.onUpdated(updated);
    }
  }

  Future<void> _generate() async {
    final svc = SubscriptionService.instance;

    final check = await svc.checkSummary();
    if (!check.ok) {
      if (!mounted) return;
      if (check.message.contains('Subscription required')) {
        _openPaywall();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(check.message)),
        );
      }
      return;
    }

    final id = widget.recording.id;
    if (id == null) return;

    // 交给单例跑：用户离开页面也会继续，跑完直接落库
    setState(() {
      _busy = true;
      _lastError = null;
    });
    await _jobs.start(widget.recording);
  }

  void _openPaywall() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const PaywallSheet(),
    );
  }

  /// 把勾选的待办写进待办页
  Future<void> _addSelectedTodos() async {
    if (_addingTodos || _todoSelected.isEmpty) return;
    final picked = _todoSelected.toList()..sort();
    setState(() => _addingTodos = true);

    final repo = TodoRepository();
    var added = 0;
    for (final i in picked) {
      if (i < 0 || i >= _todoDrafts.length) continue;
      final d = _todoDrafts[i];
      await repo.add(
        title: d.title,
        dueAt: d.dueAt,
        recordingId: widget.recording.id,
        location: d.place,
      );
      added++;
    }

    if (!mounted) return;
    setState(() {
      _addingTodos = false;
      _todoAddedCount = added;
      _todoDrafts = const [];
      _todoSelected.clear();
    });
    if (added > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$added added to To-dos')),
      );
    }
  }

  /// AI 甄别出的待办卡片：放在要点最上面，勾选后加入待办页
  Widget _buildTodoDrafts(ColorScheme scheme) {
    const green = Color(0xFF1F6F52);
    final picked = _todoSelected.length;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F6F1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFD7E5D9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.checklist_rounded, size: 17, color: green),
              const SizedBox(width: 6),
              const Text(
                'To-dos',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: green,
                ),
              ),
              const Spacer(),
              Text(
                '$picked of ${_todoDrafts.length} picked',
                style: TextStyle(fontSize: 11, color: scheme.outline),
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (var i = 0; i < _todoDrafts.length; i++)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                setState(() {
                  if (_todoSelected.contains(i)) {
                    _todoSelected.remove(i);
                  } else {
                    _todoSelected.add(i);
                  }
                });
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      _todoSelected.contains(i)
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 20,
                      color: _todoSelected.contains(i) ? green : scheme.outline,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _todoDrafts[i].title,
                            style: const TextStyle(fontSize: 14, height: 1.35),
                          ),
                          if (_todoDrafts[i].dueLabel.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                _todoDrafts[i].dueLabel,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.outline,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Row(
            children: [
              TextButton(
                onPressed: () {
                  setState(() {
                    if (_todoSelected.length == _todoDrafts.length) {
                      _todoSelected.clear();
                    } else {
                      _todoSelected
                        ..clear()
                        ..addAll(List.generate(_todoDrafts.length, (i) => i));
                    }
                  });
                },
                style: TextButton.styleFrom(
                  foregroundColor: green,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: const Size(0, 32),
                ),
                child: Text(
                  _todoSelected.length == _todoDrafts.length
                      ? 'Clear'
                      : 'Select all',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              const Spacer(),
              FilledButton(
                onPressed: (picked == 0 || _addingTodos)
                    ? null
                    : _addSelectedTodos,
                style: FilledButton.styleFrom(
                  backgroundColor: green,
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  textStyle: const TextStyle(fontSize: 12.5),
                ),
                child: Text(_addingTodos ? 'Adding…' : 'Add to To-dos'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 加完之后的轻提示，带入口去待办页
  Widget _buildTodoAddedNote(ColorScheme scheme) {
    return Row(
      children: [
        const Icon(Icons.check_circle_outline, size: 16, color: Color(0xFF1F6F52)),
        const SizedBox(width: 6),
        Text(
          '$_todoAddedCount added to To-dos',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const TodoPage()),
          ),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 30),
          ),
          child: const Text('View', style: TextStyle(fontSize: 12)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final summary = widget.recording.summary ?? '';

    // 已有纪要：直接展示（上面先放甄别出的待办卡片）
    if (summary.trim().isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_todoDrafts.isNotEmpty) ...[
            _buildTodoDrafts(scheme),
            const SizedBox(height: 12),
          ] else if (_todoAddedCount > 0) ...[
            _buildTodoAddedNote(scheme),
            const SizedBox(height: 12),
          ],
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(14),
            ),
            child: SelectableText(
              summary,
              style: const TextStyle(fontSize: 15, height: 1.75),
            ),
          ),
        ],
      );
    }

    // 生成中
    if (_busy) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 26),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Column(
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(height: 10),
            Text('Extracting key points…', style: TextStyle(fontSize: 13)),
          ],
        ),
      );
    }

    // 入口：免费用户直接显示锁 + 订阅提示，一眼看出需要付费
    final locked = _statusLoaded && !_canUse;
    return InkWell(
      onTap: locked ? _openPaywall : _generate,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              locked ? Icons.lock_outline : Icons.auto_awesome,
              size: 18,
              color: scheme.outline,
            ),
            const SizedBox(width: 8),
            Text(
              'Generate key points',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (locked) ...[
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  'Unlock with subscription',
                  style: TextStyle(fontSize: 11, color: scheme.primary),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}