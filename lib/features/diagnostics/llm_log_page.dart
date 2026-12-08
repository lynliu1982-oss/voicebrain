/// LLM 调用历史。
///
/// 用户要求：测试页要记录每一次用户调取 LLM 的行为，并保存历史记录，
/// 可以随时查看。记录在 AiClient 里自动写入 llm_calls 表（打开 App 也在），
/// 这一页只负责读出来展示。
library;

import 'package:flutter/material.dart' hide Text;
import '../../../i18n/ttext.dart';
import 'package:flutter/services.dart';

import '../../data/app_database.dart';

class LlmLogPage extends StatefulWidget {
  const LlmLogPage({super.key});

  @override
  State<LlmLogPage> createState() => _LlmLogPageState();
}

class _LlmLogPageState extends State<LlmLogPage> {
  List<Map<String, Object?>> _rows = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await AppDatabase.instance.llmCalls();
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _loading = false;
      });
    } catch (e) {
      debugPrint('Failed to read LLM call history: $e');
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _clear() async {
    await AppDatabase.instance.clearLlmCalls();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('模型调用记录'),
        actions: [
          if (_rows.isNotEmpty)
            IconButton(
              tooltip: 'Clear',
              icon: const Icon(Icons.delete_outline, size: 20),
              onPressed: _clear,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _rows.isEmpty
              ? Center(
                  child: Text(
                    'No model calls yet',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    itemCount: _rows.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) => _LlmCallCard(
                      row: _rows[i],
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _LlmCallDetailPage(row: _rows[i]),
                        ),
                      ),
                    ),
                  ),
                ),
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

String _formatTime(Object? v) {
  final ms = v is int ? v : int.tryParse('${v ?? ''}') ?? 0;
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.year}-${_two(d.month)}-${_two(d.day)} '
      '${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}';
}

bool _ok(Map<String, Object?> r) => (r['ok'] as int? ?? 0) == 1;

String _tag(Map<String, Object?> r) => (r['tag'] as String? ?? '').isEmpty
    ? 'llm'
    : r['tag'] as String;

String _oneLine(String s, {int max = 140}) {
  final flat = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length > max ? '${flat.substring(0, max)}…' : flat;
}

class _LlmCallCard extends StatelessWidget {
  const _LlmCallCard({required this.row, required this.onTap});

  final Map<String, Object?> row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ok = _ok(row);
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: ok ? scheme.primary : scheme.error,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _tag(row),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    '${row['elapsed_ms'] ?? 0} ms',
                    style: TextStyle(fontSize: 11, color: scheme.outline),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                _formatTime(row['created_at']),
                style: TextStyle(fontSize: 11, color: scheme.outline),
              ),
              const SizedBox(height: 6),
              Text(
                ok
                    ? _oneLine('${row['response'] ?? ''}')
                    : 'FAILED · ${_oneLine('${row['error'] ?? ''}')}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: ok ? scheme.onSurfaceVariant : scheme.error,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LlmCallDetailPage extends StatelessWidget {
  const _LlmCallDetailPage({required this.row});

  final Map<String, Object?> row;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ok = _ok(row);
    final reasoning = '${row['reasoning'] ?? ''}';

    Widget block(String label, String body, {bool mono = true}) {
      if (body.trim().isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Copy',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy_all_outlined, size: 16),
                onPressed: () => Clipboard.setData(ClipboardData(text: body)),
              ),
            ],
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(
              body,
              style: TextStyle(
                fontSize: mono ? 12 : 13,
                height: 1.5,
                fontFamily: mono ? 'Menlo' : null,
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(_tag(row))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Row(
            children: [
              Text(
                ok ? 'SUCCESS' : 'FAILED',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: ok ? scheme.primary : scheme.error,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${row['elapsed_ms'] ?? 0} ms · HTTP ${row['status'] ?? 0}',
                style: TextStyle(fontSize: 11, color: scheme.outline),
              ),
              const Spacer(),
              Text(
                _formatTime(row['created_at']),
                style: TextStyle(fontSize: 11, color: scheme.outline),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (!ok) block('ERROR', '${row['error'] ?? ''}'),
          if (reasoning.trim().isNotEmpty)
            block('REASONING (reasoning_content)', reasoning),
          block('PROMPT (what was sent)', '${row['prompt'] ?? ''}'),
          block('RESPONSE', '${row['response'] ?? ''}'),
        ],
      ),
    );
  }
}
