/// AI 问答链路调试页（临时，上架前隐藏）。
///
/// 用途：在手机上实测 AI 问答时，逐步看到每一步的真实返回值。
/// 风格参考同目录的 `speech_diagnostics_page.dart`：以看清内容为主，
/// 所有文本都可选中复制。
library;

import 'package:flutter/material.dart' hide Text;
import '../../../i18n/ttext.dart';
import 'package:flutter/services.dart';

import 'ai_debug_service.dart';

class AiDebugPage extends StatefulWidget {
  const AiDebugPage({super.key});

  @override
  State<AiDebugPage> createState() => _AiDebugPageState();
}

class _AiDebugPageState extends State<AiDebugPage> {
  final _questionCtrl = TextEditingController(
    text: '客户说的预算是多少',
  );
  final _report = <DebugStepResult>[];

  AiDebugService? _service;
  AiDebugReport? _lastReport;
  bool _running = false;
  String? _fatal;

  @override
  void initState() {
    super.initState();
    _service = AiDebugService();
  }

  @override
  void dispose() {
    _service?.dispose();
    _questionCtrl.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final q = _questionCtrl.text.trim();
    if (q.isEmpty) return;

    setState(() {
      _running = true;
      _fatal = null;
      _report.clear();
      _lastReport = null;
    });

    try {
      final report = await _service!.run(
        q,
        onStep: (r) {
          if (!mounted) return;
          setState(() {
            _report
              ..clear()
              ..addAll(r.steps);
            _lastReport = r;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _report
          ..clear()
          ..addAll(report.steps);
        _lastReport = report;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _fatal = '调试过程中出现未预期错误：\n$e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _copyAll() async {
    final r = _lastReport;
    if (r == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('还没有结果可复制')),
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: r.toPlainText()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制全部内容，可直接粘贴')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 问答调试'),
        actions: [
          IconButton(
            tooltip: '复制全部',
            icon: const Icon(Icons.copy_all),
            onPressed: _copyAll,
          ),
        ],
      ),
      body: Column(
        children: [
          // 输入区
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _questionCtrl,
                  enabled: !_running,
                  maxLines: 2,
                  minLines: 1,
                  decoration: const InputDecoration(
                    labelText: '测试问题',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _running ? null : _run,
                        icon: _running
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.play_arrow),
                        label: Text(_running ? '执行中…' : '开始调试'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      onPressed: _lastReport == null ? null : _copyAll,
                      icon: const Icon(Icons.copy_all, size: 18),
                      label: const Text('复制全部'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // 结果区
          Expanded(
            child: _report.isEmpty && _fatal == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        '输入一个问题，点「开始调试」\n会把四步的真实返回值都列出来',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.6,
                          color: scheme.outline,
                        ),
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 40),
                    children: [
                      if (_fatal != null)
                        _ErrorCard(title: '未预期错误', message: _fatal!),
                      ..._report.map((s) => _StepCard(step: s)),
                      if (_lastReport != null && !_running) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _copyAll,
                            icon: const Icon(Icons.copy_all, size: 18),
                            label: const Text('复制全部（含耗时）'),
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// 单个步骤卡片，可折叠。
class _StepCard extends StatefulWidget {
  const _StepCard({required this.step});

  final DebugStepResult step;

  @override
  State<_StepCard> createState() => _StepCardState();
}

class _StepCardState extends State<_StepCard> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final failed = widget.step.failed;
    final accent = failed ? scheme.error : scheme.primary;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: failed ? scheme.error : scheme.outlineVariant,
          width: failed ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 标题栏
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(
                children: [
                  Icon(
                    failed ? Icons.error_outline : Icons.check_circle_outline,
                    size: 18,
                    color: accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.step.title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                  ),
                  if (failed)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: scheme.error.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        '失败',
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: scheme.error),
                      ),
                    ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: scheme.outline,
                  ),
                ],
              ),
            ),
          ),

          if (_expanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (failed && widget.step.error != null)
                    _ErrorCard(
                      title: '错误详情',
                      message: widget.step.error!,
                      embedded: true,
                    ),
                  ...widget.step.fields.map((f) => _FieldBlock(field: f)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 一个字段块：标签 + 可选中复制的值。
class _FieldBlock extends StatelessWidget {
  const _FieldBlock({required this.field});

  final DebugField field;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  field.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.primary,
                  ),
                ),
              ),
              // 单字段也能单独复制
              InkWell(
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: field.value));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('已复制「${field.label}」'),
                      duration: const Duration(seconds: 1),
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.copy, size: 14, color: scheme.outline),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(
              field.value,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                fontFamily: field.monospace ? 'monospace' : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({
    required this.title,
    required this.message,
    this.embedded = false,
  });

  final String title;
  final String message;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: embedded ? const EdgeInsets.only(bottom: 12) : null,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: scheme.error,
            ),
          ),
          const SizedBox(height: 6),
          SelectableText(
            message,
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              fontFamily: 'monospace',
              color: scheme.onErrorContainer,
            ),
          ),
        ],
      ),
    );
  }
}
