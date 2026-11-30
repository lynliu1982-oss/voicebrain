/// 隐藏的开发者工具入口。
///
/// 普通用户看不到：设置页里没有任何入口，只有连续点「App version」7 下才会打开。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../data/attest_service.dart';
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
          const _StatusTester(),
          const SizedBox(height: 12),
          const _QuotaTester(),
          const SizedBox(height: 12),
          const TrialTesterCard(),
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

/// 测试用：把 7 天试用的起点挪到现在，或者临时标成订阅用户。
///
/// 只解决"测试期用不了 AI"这一件事，正式包里没有这段（入口和动作都要
/// 带 DEV_TOOLS 编译才存在）。改完要重启 App 才按新结论走。
class TrialTesterCard extends StatefulWidget {
  const TrialTesterCard();

  @override
  State<TrialTesterCard> createState() => _TrialTesterCardState();
}

class _TrialTesterCardState extends State<TrialTesterCard> {
  String? _msg;

  Future<void> _refresh(String prefix) async {
    final svc = SubscriptionService.instance;
    final status = await svc.status();
    final days = await svc.trialDaysLeft();
    final label = switch (status) {
      PlanStatus.pro => 'subscriber',
      PlanStatus.trial => 'trial · $days days left',
      PlanStatus.free => 'trial ended, not subscribed',
    };
    if (!mounted) return;
    setState(() => _msg = '$prefix  ·  now: $label');
  }

  Future<void> _set(Duration ago, String prefix) async {
    await SubscriptionService.instance.debugSetTrialAgo(ago);
    await _refresh(prefix);
  }

  Future<void> _setPro() async {
    await SubscriptionService.instance.debugSetPro(true);
    await _refresh('Marked as subscriber');
  }

  Future<void> _clearPro() async {
    await SubscriptionService.instance.debugSetPro(false);
    await SubscriptionService.instance.debugClearTrialOverride();
    await _refresh('Subscriber flag + forced trial start cleared');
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
                Icon(Icons.hourglass_bottom, size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                const Text(
                  'Free trial (test only)',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Test builds only. Restart the app after changing.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 4,
              children: [
                TextButton(
                  onPressed: () => _set(
                    Duration.zero,
                    'Trial start = today',
                  ),
                  child: const Text('归零'),
                ),
                TextButton(
                  onPressed: () => _set(
                    const Duration(days: 7),
                    'Trial start = 7 days ago (ends now)',
                  ),
                  child: const Text('到期'),
                ),
                TextButton(
                  onPressed: () => _set(
                    const Duration(days: 8),
                    'Trial start = 8 days ago (expired)',
                  ),
                  child: const Text('过期'),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Wrap(
              spacing: 4,
              children: [
                TextButton(
                  onPressed: _setPro,
                  child: const Text('Mark as subscriber'),
                ),
                TextButton(
                  onPressed: _clearPro,
                  child: const Text('Clear'),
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

/// 测试用：一眼看清设备证明有没有、额度从服务器拿没拿到、卡在哪一步。
class _StatusTester extends StatefulWidget {
  const _StatusTester();

  @override
  State<_StatusTester> createState() => _StatusTesterState();
}

class _StatusTesterState extends State<_StatusTester> {
  String _key = 'checking…';
  String _quota = 'checking…';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _key = 'checking…';
      _quota = 'checking…';
    });
    final key = await DeviceAttestService.instance.registeredKeyId();
    final line = await SubscriptionService.instance.quotaLine();
    if (!mounted) return;
    setState(() {
      _key = key == null
          ? 'none (will block AI)'
          : (key.length <= 16 ? key : '${key.substring(0, 16)}…');
      _quota = line;
    });
  }

  Future<void> _registerNow() async {
    setState(() => _key = 'registering…');
    final ok = await DeviceAttestService.instance.ensureRegistered();
    if (!mounted) return;
    final err = DeviceAttestService.lastError;
    setState(() => _key = ok ? 'registered' : 'failed: ${err ?? 'unknown'}');
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.fingerprint, size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Device & quota status',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh, size: 20),
                ),
              ],
            ),
            Text('Key id: $_key', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 2),
            Text('Quota: $_quota', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _registerNow,
                child: const Text('Register now'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
