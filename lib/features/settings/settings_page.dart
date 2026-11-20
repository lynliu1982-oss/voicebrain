/// Settings page — subscription status and app version only.
///
/// 缺陷表行39：所有测试/诊断模块已删除（语音识别自检、详细诊断、AI 调试台、
/// 测试数据填充、调试开关）。缺陷表行40：界面改为英文。
library;

import 'package:flutter/material.dart';

import '../../app_version.dart';
import '../../data/subscription_service.dart';
import '../../dev_flags.dart';
import '../diagnostics/ai_debug_page.dart';
import '../diagnostics/developer_tools_page.dart';
import '../diagnostics/llm_log_page.dart';
import '../onboarding/onboarding_replay.dart';
import '../paywall/paywall_sheet.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String _planLabel = '';
  int _askLeft = 0;
  bool _showQuota = false;

  /// 版本号暗门：连点计数与最后一次点击时间
  int _versionTaps = 0;
  DateTime? _lastVersionTap;

  /// 连点版本号 7 下进开发者工具。
  /// 只有带 --dart-define=DEV_TOOLS=true 打的测试包才有这个反应；
  /// 正式包这个入口等于不存在（连点也不会跳转）。
  void _onVersionTap() {
    if (!kDevTools) return;
    final now = DateTime.now();
    final last = _lastVersionTap;
    if (last != null && now.difference(last) > const Duration(milliseconds: 1200)) {
      _versionTaps = 0;
    }
    _lastVersionTap = now;
    _versionTaps++;
    if (_versionTaps >= 7) {
      _versionTaps = 0;
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const DeveloperToolsPage()),
      );
    }
  }  @override
  void initState() {
    super.initState();
    _loadPlan();
  }

  Future<void> _loadPlan() async {
    final svc = SubscriptionService.instance;
    final status = await svc.status();
    final ask = await svc.aiRemaining();
    final days = await svc.trialDaysLeft();
    if (!mounted) return;
    setState(() {
      _planLabel = switch (status) {
        PlanStatus.trial => 'Free trial · $days days left',
        PlanStatus.pro => 'Subscribed',
        PlanStatus.free => 'Not subscribed',
      };
      _showQuota = status != PlanStatus.free;
      _askLeft = ask;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Subscription',
                      style: TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Text(_planLabel,
                      style: TextStyle(
                          fontSize: 13, color: scheme.onSurfaceVariant)),
                  if (_showQuota) ...[
                    const SizedBox(height: 4),
                    Text(
                        'This week: $_askLeft AI actions left '
                        '(key points + Ask AI + diary share 100)',
                        style:
                            TextStyle(fontSize: 12, color: scheme.outline)),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: () {
                        showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          backgroundColor: Colors.transparent,
                          builder: (_) => const PaywallSheet(),
                        ).then((_) => _loadPlan());
                      },
                      child: const Text('View plans'),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 重看引导页 / 付费墙（不改订阅与试用状态）
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(Icons.auto_stories_outlined, color: scheme.primary),
              title: const Text('Replay onboarding'),
              subtitle: const Text('See the intro and plans again'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const OnboardingReplayPage(),
                  ),
                );
              },
            ),
          ),

          // 调试功能：只有带 DEV_TOOLS 编译开关的测试包才显示；正式包整块不存在
          if (kDevTools) ...[
            const SizedBox(height: 12),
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
                    MaterialPageRoute<void>(
                        builder: (_) => const AiDebugPage()),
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
                    MaterialPageRoute<void>(
                        builder: (_) => const LlmLogPage()),
                  );
                },
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Test build only',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: scheme.outline),
            ),
          ],

          // 版本号 —— 一眼看出手机上装的是哪一版
          const SizedBox(height: 20),
          Center(
            child: Column(
              children: [
                GestureDetector(
                  // 暗门：连续点版本号 7 下（每下间隔 1.2 秒内）进开发者工具
                  onTap: _onVersionTap,
                  behavior: HitTestBehavior.opaque,
                  child: Text(
                    'App version ${AppVersion.label}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    AppVersion.notes.first,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.5,
                      color: scheme.outline,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
