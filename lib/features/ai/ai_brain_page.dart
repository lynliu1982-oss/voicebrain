/// AI 大脑 —— 提问与回答。
///
/// 按审批表第 10 项：
/// ① 提问 → ② 只发问题拿关键词 → ③ 本地搜 → ④ 只发问题+几段 → ⑤ 出答案 → ⑥ 带出处可跳转
library;

import 'package:flutter/material.dart' hide Text;
import '../../i18n/strings.dart';
import '../../i18n/ttext.dart';

import '../../ai/ai_jobs.dart';
import '../../ai/ai_qa_service.dart';
import '../../data/app_database.dart';
import '../../data/relay_service.dart';
import '../../data/subscription_service.dart';
import '../detail/recording_detail_page.dart';
import '../paywall/ai_gate.dart';
import 'qa_history_page.dart';

/// Ask AI 的金色（和 App 图标上的双星同一个黄）
const _gold = Color(0xFFE8B53C);

class AiBrainPage extends StatefulWidget {
  const AiBrainPage({super.key, this.initialQuestion});

  /// 从首页搜索框按回车带进来的问题；为空则等用户在页内输入。
  final String? initialQuestion;

  @override
  State<AiBrainPage> createState() => _AiBrainPageState();
}

class _AiBrainPageState extends State<AiBrainPage> {
  final _inputCtrl = TextEditingController();

  /// 任务挂在单例上，页面退出不会中断（见 ai_jobs.dart）
  final _jobs = AskJobCenter.instance;

  int? _askRemaining;
  bool _canUse = false;

  /// 第 22 条：问过的历史，由新到旧，卡片罗列在页内
  List<QaHistoryItem> _history = const [];

  @override
  void initState() {
    super.initState();
    _fetchQuota();
    _loadHistory();
    _jobs.addListener(_onJobChanged);
    // 从首页搜索框按回车进来：自动把这句问出去
    final q = widget.initialQuestion?.trim();
    if (q != null && q.isNotEmpty) {
      _inputCtrl.text = q;
      WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
    }
  }

  void _onJobChanged() {
    if (!mounted) return;
    setState(() {});
    if (!_jobs.busy) {
      _fetchQuota();
      _loadHistory();
    }
  }

  /// 问句清洗：去掉输入法/听写塞在开头的孤立问号
  String _cleanQuestion(String raw) {
    var q = raw.trim();
    while (q.isNotEmpty && (q.startsWith('?') || q.startsWith('？'))) {
      q = q.substring(1).trimLeft();
    }
    return q;
  }

  /// 读历史（第 22 条）
  Future<void> _loadHistory() async {
    try {
      final rows = await AppDatabase.instance.qaHistory();
      if (!mounted) return;
      setState(() {
        _history = rows.map(qaItemFromRow).toList();
      });
    } catch (e) {
      debugPrint('Failed to read Q&A history: $e');
    }
  }

  /// 删一条历史（第 22 条）
  Future<void> _deleteHistory(QaHistoryItem item) async {
    try {
      await AppDatabase.instance.deleteQaHistory(item.id);
    } catch (e) {
      debugPrint('Failed to delete Q&A history: $e');
    }
    await _loadHistory();
  }

  @override
  void dispose() {
    _jobs.removeListener(_onJobChanged);
    _inputCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchQuota() async {
    final svc = SubscriptionService.instance;
    final can = await svc.canUseAi();
    final remain = await svc.askRemaining();
    if (!mounted) return;
    setState(() {
      _canUse = can;
      _askRemaining = remain;
    });
  }

  Future<void> _ask() async {
    final q = _cleanQuestion(_inputCtrl.text);
    if (q.isEmpty || _jobs.busy) return;

    // 试用结束 / 额度用尽：直接弹付费页，不提问、不提示
    final ok = await ensureAiAccess(context);
    if (!mounted) return;
    if (!ok) return;

    // 交给单例跑：用户关页/返回都不会中断
    await _jobs.run(q);
    // 每次使用后立刻回服务器重新拉，保证显示的就是服务器当前值
    await RelayService.instance.fetchQuota();
    await _fetchQuota();
  }

  void _showPaywall() => showPaywall(context);

  /// 点出处 → 跳到那条录音，并尽量定位到原句（第 13 条）
  Future<void> _openSource(AnswerSource src) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RecordingDetailPage(
          recordingId: src.recordingId,
          highlightQuote: src.quote,
          highlightOffset: src.quoteOffset,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('AI Brain')),
        actions: [
          // 第 22 条：查看问过的历史
          IconButton(
            tooltip: tr('Q&A History'),
            icon: const Icon(Icons.history, size: 20),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const QaHistoryPage()),
              );
              if (mounted) setState(() {});
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                _canUse
                    ? (_askRemaining == null
                        ? tr('Syncing…')
                        : trArgs('{0} left this week', [_askRemaining]))
                    : tr('Not subscribed'),
                style: TextStyle(
                  fontSize: 12,
                  color: _canUse ? scheme.onSurfaceVariant : scheme.error,
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (!_canUse)
            _SubscribeBanner(onTap: _showPaywall),
          // 输入框放在最上面，下面是问答结果与历史
          _buildInputBar(),
          Expanded(
            child: (_jobs.question == null && !_jobs.busy && _jobs.error == null)
                // 第 22 条：没在问的时候，把问过的历史按卡片罗列出来
                ? _buildHistoryList()
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    children: [
                      if (_jobs.question != null)
                        _QuestionBubble(text: _jobs.question!),
                      const SizedBox(height: 12),
                      if (_jobs.busy) const _ThinkingIndicator(),
                      if (_jobs.error != null) _ErrorBox(message: _jobs.error!),
                      if (_jobs.result != null) _buildResult(_jobs.result!),
                      if (_jobs.question == null && !_jobs.busy)
                        const _EmptyHint(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  /// 历史列表（第 22 条）：卡片高度一样、由新到旧、只显示开头几个字，
  /// 点一张进子页面看全部。
  Widget _buildHistoryList() {
    if (_history.isEmpty) {
      return const SingleChildScrollView(child: _EmptyHint());
    }
    final scheme = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: _loadHistory,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        itemCount: _history.length + 1,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(
                children: [
                  Text(
                    tr('Asked'),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    trArgs('{0} items', [_history.length]),
                    style: TextStyle(fontSize: 12, color: scheme.outline),
                  ),
                ],
              ),
            );
          }
          final item = _history[i - 1];
          return QaHistoryCard(
            item: item,
            onDelete: () => _deleteHistory(item),
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => QaDetailPage(item: item)),
              );
              if (mounted) await _loadHistory();
            },
          );
        },
      ),
    );
  }

  Widget _buildResult(AskResult r) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(14),
          ),
          child: SelectableText(
            r.answer,
            style: const TextStyle(fontSize: 15, height: 1.7),
          ),
        ),
        // 第 13 条：回答下方必须有「依据」，最多 3 条，可点开看全文
        if (r.sources.isNotEmpty) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Text(
                tr('Sources'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                trArgs('{0} sources', [r.sources.length]),
                style: TextStyle(fontSize: 12, color: scheme.outline),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...r.sources.asMap().entries.map((e) => _SourceTile(
                index: e.key + 1,
                source: e.value,
                onTap: () => _openSource(e.value),
              )),
        ],
      ],
    );
  }

  Widget _buildInputBar() {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4)),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _inputCtrl,
              enabled: !_jobs.busy,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _ask(),
              decoration: InputDecoration(
                hintText: tr('Ask anything about your notes'),
                filled: true,
                fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
            ),
          ),
          const SizedBox(width: 10),
          // 黄色圆环 + 黄色双星标，不填充
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: _gold, width: 1.6),
            ),
            child: IconButton(
              tooltip: tr('Ask AI'),
              onPressed: _jobs.busy ? null : _ask,
              icon: Icon(
                Icons.auto_awesome,
                size: 22,
                color: _jobs.busy
                    ? _gold.withValues(alpha: 0.45)
                    : _gold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuestionBubble extends StatelessWidget {
  const _QuestionBubble({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(16),
            bottomRight: Radius.circular(4),
          ),
        ),
        child: Text(
          text,
          style: TextStyle(fontSize: 15, color: scheme.onPrimaryContainer),
        ),
      ),
    );
  }
}

class _ThinkingIndicator extends StatelessWidget {
  const _ThinkingIndicator();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 10),
        Text(
          tr('Searching your notes…'),
          style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 18, color: scheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 13, color: scheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.index,
    required this.source,
    required this.onTap,
  });

  /// 第几条依据（1 开始），对应答案里的 [1] [2]
  final int index;
  final AnswerSource source;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 编号徽标，和答案里的 [n] 角标对应
              Container(
                width: 22,
                height: 22,
                margin: const EdgeInsets.only(top: 1),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Center(
                  child: Text(
                    '$index',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 格式：10月12日 那条录音
                    Text(
                      source.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    // 原句
                    Text(
                      trArgs('Quote: “{0}”', [source.quote]),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('Open full text ›'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 60),
      child: Column(
        children: [
          Icon(Icons.auto_awesome_outlined,
              size: 56, color: scheme.outlineVariant),
          const SizedBox(height: 16),
          Text(
            tr('Ask anything about your notes'),
            style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          Text(
            tr('Answers cite sources you can open'),
            style: TextStyle(fontSize: 13, color: scheme.outline),
          ),
        ],
      ),
    );
  }
}

class _SubscribeBanner extends StatelessWidget {
  const _SubscribeBanner({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        color: scheme.primaryContainer.withValues(alpha: 0.6),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.lock_outline, size: 16, color: scheme.onPrimaryContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tr('AI features require a subscription'),
                style: TextStyle(
                    fontSize: 13, color: scheme.onPrimaryContainer),
              ),
            ),
            Text(
              tr('OK'),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
