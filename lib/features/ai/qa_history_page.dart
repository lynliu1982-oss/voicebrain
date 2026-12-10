/// 问 AI 的历史记录（缺陷表第 22 条）。
///
/// 用户要求（第 22 条最新版）：
/// - 历史记录放在 AI 大脑页，以卡片罗列方式显示
/// - 由新到旧
/// - 每个卡片只显示开头几个字
/// - 想看全的点进去子页面看
library;

import 'package:flutter/material.dart' hide Text;
import '../../i18n/ttext.dart';

import '../../data/app_database.dart';
import '../../i18n/strings.dart';

const _ink = Color(0xFF1D1D1B);
const _muted = Color(0xFF8A8A85);
const _cream = Color(0xFFF6F4EF);
const _card = Color(0xFFFCFBF8);
const _line = Color(0xFFEDEAE2);

/// 历史卡片统一高度（用户要求「卡片高度一样」）
const double kQaCardHeight = 116;

/// 时间格式化：2026-11-17 19:26
String formatQaTime(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}';
}

/// 从数据库行解析出一条历史记录
QaHistoryItem qaItemFromRow(Map<String, Object?> row) {
  return QaHistoryItem(
    id: (row['id'] as int?) ?? 0,
    question: ((row['question'] as String?) ?? '').trim(),
    answer: ((row['answer'] as String?) ?? '').trim(),
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (int.tryParse('${row['created_at'] ?? 0}') ?? 0),
    ),
    notFound: (int.tryParse('${row['not_found'] ?? 0}') ?? 0) == 1,
  );
}

class QaHistoryItem {
  const QaHistoryItem({
    required this.id,
    required this.question,
    required this.answer,
    required this.createdAt,
    required this.notFound,
  });

  final int id;
  final String question;
  final String answer;
  final DateTime createdAt;
  final bool notFound;

  /// 历史里一律显示模型返回的原文，不做替换
  String get displayAnswer => answer;
}

// ---------------------------------------------------------------------------
// 统一高度的历史卡片（AI 大脑页内嵌 与 独立历史页 共用）
// ---------------------------------------------------------------------------

class QaHistoryCard extends StatelessWidget {
  const QaHistoryCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onDelete,
  });

  final QaHistoryItem item;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: kQaCardHeight,
      child: Material(
        color: _card,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 第一行：时间 + 删除
                Row(
                  children: [
                    Icon(
                      item.notFound ? Icons.search_off : Icons.chat_bubble_outline,
                      size: 13,
                      color: item.notFound ? _muted : scheme.primary,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        formatQaTime(item.createdAt),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: _muted,
                        ),
                      ),
                    ),
                    if (onDelete != null)
                      SizedBox(
                        width: 28,
                        height: 28,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          iconSize: 15,
                          tooltip: tr('Delete this'),
                          icon: const Icon(Icons.close, color: _muted),
                          onPressed: onDelete,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                // 问题：只显示开头几个字
                Text(
                  item.question,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    height: 1.3,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 5),
                // 答案：只显示开头几个字
                Expanded(
                  child: Text(
                    item.displayAnswer,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: item.notFound ? _muted : const Color(0xFF44443F),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'See all ›',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: scheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 子页面：显示一条问答的全部内容
// ---------------------------------------------------------------------------

class QaDetailPage extends StatelessWidget {
  const QaDetailPage({super.key, required this.item});

  final QaHistoryItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: _cream,
      appBar: AppBar(
        backgroundColor: _cream,
        elevation: 0,
        foregroundColor: _ink,
        title: const Text('Q&A Details'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        children: [
          Text(
            formatQaTime(item.createdAt),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _muted,
            ),
          ),
          const SizedBox(height: 10),
          // 问题
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: SelectableText(
              item.question,
              style: TextStyle(
                fontSize: 16,
                height: 1.5,
                fontWeight: FontWeight.w700,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(height: 14),
          // 回答全文
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _card,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _line),
            ),
            child: SelectableText(
              item.displayAnswer,
              style: TextStyle(
                fontSize: 15,
                height: 1.75,
                color: item.notFound ? _muted : _ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 独立历史页（右上角时钟图标进来；AI 大脑页也内嵌同样的卡片）
// ---------------------------------------------------------------------------

class QaHistoryPage extends StatefulWidget {
  const QaHistoryPage({super.key});

  @override
  State<QaHistoryPage> createState() => _QaHistoryPageState();
}

class _QaHistoryPageState extends State<QaHistoryPage> {
  List<QaHistoryItem> _items = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await AppDatabase.instance.qaHistory();
    if (!mounted) return;
    setState(() {
      _items = rows.map(qaItemFromRow).toList();
      _loading = false;
    });
  }

  Future<void> _delete(QaHistoryItem item) async {
    await AppDatabase.instance.deleteQaHistory(item.id);
    await _load();
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Q&A history?'),
        content: const Text('Only the Q&A record is deleted. Your recordings are untouched.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await AppDatabase.instance.clearQaHistory();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _cream,
      appBar: AppBar(
        backgroundColor: _cream,
        elevation: 0,
        foregroundColor: _ink,
        title: const Text('Q&A History'),
        actions: [
          if (_items.isNotEmpty)
            IconButton(
              tooltip: tr('Clear'),
              icon: const Icon(Icons.delete_outline),
              onPressed: _clearAll,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const QaHistoryEmpty()
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final item = _items[i];
                    return QaHistoryCard(
                      item: item,
                      onDelete: () => _delete(item),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => QaDetailPage(item: item),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}

class QaHistoryEmpty extends StatelessWidget {
  const QaHistoryEmpty({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.history, size: 48, color: Color(0xFFD8D3C7)),
          SizedBox(height: 12),
          Text(
            'No questions yet',
            style: TextStyle(fontSize: 15, color: _muted),
          ),
        ],
      ),
    );
  }
}
