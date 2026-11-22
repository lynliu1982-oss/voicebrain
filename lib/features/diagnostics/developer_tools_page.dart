/// 隐藏的开发者工具入口。
///
/// 普通用户看不到：设置页里没有任何入口，只有连续点「App version」7 下才会打开。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../data/subscription_service.dart';
import 'ai_debug_page.dart';
import 'android_asr_diagnostics_page.dart';
import 'llm_log_page.dart';
import 'speech_diagnostics_page.dart';

class DeveloperToolsPage extends StatelessWidget {
  const DeveloperToolsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Developer tools')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(Icons.science_outlined, color: scheme.primary),
              title: const Text('AI pipeline test'),
              subtitle: const Text(
                  'Question → keywords → matched notes → prompt → answer'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const AiDebugPage()),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading:
                  Icon(Icons.receipt_long_outlined, color: scheme.primary),
              title: const Text('LLM call history'),
              subtitle: const Text(
                  'Every model call: prompt, response, time, result'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const LlmLogPage()),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(Icons.restart_alt_outlined, color: scheme.primary),
              title: const Text('Reset weekly AI quota'),
              subtitle: const Text(
                  "Sets this week's AI usage back to 0 (100 left). "
                  'Recordings and subscription state are not touched.'),
              trailing: const Icon(Icons.refresh),
              onTap: () async {
                await SubscriptionService.instance.resetWeeklyQuota();
                final left =
                    await SubscriptionService.instance.aiRemaining();
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(left == null
                        ? 'AI quota reset — usage syncing'
                        : 'AI quota reset — $left left this week'),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          const _QuotaTester(),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(Icons.mic_none_outlined, color: scheme.primary),
              title: const Text('Speech self-check'),
              subtitle: const Text(
                  'Lists recognition locales and runs a recognition-only test '
                  '(no recording) to see if text comes out'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => const SpeechDiagnosticsPage()),
                );
              },
            ),
          ),
          // Android 原生 ASR 诊断：只读探测 system SpeechRecognizer，不改录音/转写
          if (defaultTargetPlatform == TargetPlatform.android) ...[
            const SizedBox(height: 12),
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading:
                    Icon(Icons.hearing_outlined, color: scheme.primary),
                title: const Text('Android ASR diagnostics'),
                subtitle: const Text(
                    'Native checks A–H: recognition service, permission, '
                    'languages, real recognition error codes'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AndroidAsrDiagnosticsPage(),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 测试用：把每周 AI 上限改成任意数字（只在开发者工具里出现）。
///
/// 改的是本地覆盖值，默认仍是 100；「Back to 100」清掉覆盖。
class _QuotaTester extends StatefulWidget {
  const _QuotaTester();

  @override
  State<_QuotaTester> createState() => _QuotaTesterState();
}

class _QuotaTesterState extends State<_QuotaTester> {
  final _ctrl = TextEditingController();
  String? _msg;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _refresh(String prefix) async {
    final limit = await SubscriptionService.instance.weeklyLimit();
    final left = await SubscriptionService.instance.aiRemaining();
    if (!mounted) return;
    setState(() {
      _msg = '$prefix  ·  limit $limit/week, '
          '${left == null ? "usage not synced" : "$left left"}';
    });
  }

  Future<void> _apply() async {
    final v = int.tryParse(_ctrl.text.trim());
    if (v == null || v <= 0) {
      setState(() => _msg = 'Enter a positive number first');
      return;
    }
    await SubscriptionService.instance.setWeeklyLimit(v);
    await _refresh('Limit set to $v');
  }

  Future<void> _resetUsed() async {
    await SubscriptionService.instance.resetWeeklyQuota();
    await _refresh('Usage cleared');
  }

  Future<void> _clearOverride() async {
    await SubscriptionService.instance.setWeeklyLimit(null);
    _ctrl.clear();
    await _refresh('Back to default 100');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.tune, size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                const Text(
                  'Weekly AI quota (test)',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Override the default 100/week to test quota and paywall.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ctrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(),
                      hintText: 'e.g. 3',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(onPressed: _apply, child: const Text('Set')),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                TextButton(onPressed: _resetUsed, child: const Text('Reset used')),
                TextButton(
                  onPressed: _clearOverride,
                  child: const Text('Back to 100'),
                ),
              ],
            ),
            if (_msg != null)
              Text(
                _msg!,
                style: TextStyle(fontSize: 12, color: scheme.primary),
              ),
          ],
        ),
      ),
    );
  }
}
