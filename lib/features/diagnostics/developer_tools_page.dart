/// 隐藏的开发者工具入口。
///
/// 普通用户看不到：只有带 DEV_TOOLS 编译开关的测试包，设置页才有入口；
/// 连续点「App version」7 下也能打开。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import '../../../i18n/ttext.dart';

import '../../data/device_key_service.dart';
import '../../data/iap_service.dart';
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
      appBar: AppBar(title: const Text('开发者工具')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          const _StatusTester(),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(Icons.science_outlined, color: scheme.primary),
              title: const Text('AI 问答调试'),
              subtitle: const Text('问题 → 关键词 → 命中笔记 → 提示词 → 回答'),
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
              title: const Text('模型调用记录'),
              subtitle: const Text('每次调模型：提示词、回复、耗时、结果'),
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
              title: const Text('本周 AI 用量归零'),
              subtitle: const Text('把本周已用次数清零（恢复 100 次）。不动录音和订阅状态。'),
              trailing: const Icon(Icons.refresh),
              onTap: () async {
                await SubscriptionService.instance.resetWeeklyQuota();
                final left =
                    await SubscriptionService.instance.aiRemaining();
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(left == null
                        ? '已归零，剩余次数同步中'
                        : '已归零，本周剩余 $left 次'),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          const _QuotaTester(),
          const SizedBox(height: 12),
          const TrialTesterCard(),
          const SizedBox(height: 12),
          const _EntitlementCard(),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(Icons.mic_none_outlined, color: scheme.primary),
              title: const Text('语音识别自检'),
              subtitle: const Text('列出可识别的语言，并只跑一次识别（不录音），看能不能出文字'),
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
                title: const Text('安卓语音识别诊断'),
                subtitle: const Text('原生检查 A–H：识别服务、权限、语言、真实识别错误码'),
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
      PlanStatus.pro => '会员',
      PlanStatus.trial => '试用中，剩 $days 天',
      PlanStatus.free => '试用已结束，未订阅',
    };
    if (!mounted) return;
    setState(() => _msg = '$prefix，现在：$label');
  }

  Future<void> _set(Duration ago, String prefix) async {
    await SubscriptionService.instance.debugSetTrialAgo(ago);
    await _refresh(prefix);
  }

  Future<void> _setPro() async {
    await SubscriptionService.instance.debugSetPro(true);
    await _refresh('已标为会员');
  }

  Future<void> _clearPro() async {
    await SubscriptionService.instance.debugSetPro(false);
    await SubscriptionService.instance.debugClearTrialOverride();
    await _refresh('已清除会员标记和强制的试用起点');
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
                  '试用状态（仅测试）',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              '仅测试包可用。改完要重启 App 才生效。',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 4,
              children: [
                TextButton(
                  onPressed: () => _set(
                    Duration.zero,
                    '试用起点改为今天',
                  ),
                  child: const Text('归零'),
                ),
                TextButton(
                  onPressed: () => _set(
                    const Duration(days: 7),
                    '试用起点改为 7 天前（刚好到期）',
                  ),
                  child: const Text('到期'),
                ),
                TextButton(
                  onPressed: () => _set(
                    const Duration(days: 8),
                    '试用起点改为 8 天前（已过期）',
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
                  child: const Text('标为会员'),
                ),
                TextButton(
                  onPressed: _clearPro,
                  child: const Text('清除'),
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
/// 改的是本地覆盖值，默认仍是 100；「恢复 100」清掉覆盖。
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
      _msg = '$prefix，每周上限 $limit，'
          '${left == null ? "用量同步中" : "剩余 $left 次"}';
    });
  }

  Future<void> _apply() async {
    final v = int.tryParse(_ctrl.text.trim());
    if (v == null || v <= 0) {
      setState(() => _msg = '请先填一个正整数');
      return;
    }
    await SubscriptionService.instance.setWeeklyLimit(v);
    await _refresh('上限已改为 $v');
  }

  Future<void> _resetUsed() async {
    await SubscriptionService.instance.resetWeeklyQuota();
    await _refresh('已用次数已清零');
  }

  Future<void> _clearOverride() async {
    await SubscriptionService.instance.setWeeklyLimit(null);
    _ctrl.clear();
    await _refresh('已恢复默认 100');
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
                  '每周 AI 次数上限（测试）',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              '把默认的每周 100 次改成别的数字，用来测额度和付费墙。',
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
                      hintText: '例如 3',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(onPressed: _apply, child: const Text('设置')),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                TextButton(onPressed: _resetUsed, child: const Text('已用归零')),
                TextButton(
                  onPressed: _clearOverride,
                  child: const Text('恢复 100'),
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
  String _key = '检查中…';
  String _quota = '检查中…';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _key = '检查中…';
      _quota = '检查中…';
    });
    final key = await DeviceKeyService.instance.deviceKey();
    final line = await SubscriptionService.instance.quotaLine();
    if (!mounted) return;
    setState(() {
      _key = key == null
          ? '没有（AI 会被拦）'
          : (key.length <= 16 ? key : '${key.substring(0, 16)}…');
      _quota = line;
    });
  }

  Future<void> _registerNow() async {
    setState(() => _key = '登记中…');
    final ok = await DeviceKeyService.instance.ensureRegistered();
    if (!mounted) return;
    final err = DeviceKeyService.lastError;
    setState(() => _key = ok ? '已登记' : '失败：${err ?? '未知原因'}');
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
                    '设备与额度状态',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh, size: 20),
                ),
              ],
            ),
            Text('钥匙号：$_key', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 2),
            Text('额度：$_quota', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _registerNow,
                child: const Text('立即登记'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 订阅判定诊断：把苹果这次怎么答的、环境、到期时间、卡在哪一步都摊开看。
/// 只在带 DEV_TOOLS 的测试包里出现。
class _EntitlementCard extends StatefulWidget {
  const _EntitlementCard();

  @override
  State<_EntitlementCard> createState() => _EntitlementCardState();
}

class _EntitlementCardState extends State<_EntitlementCard> {
  bool _checking = false;
  String _verdict = '';
  PlanStatus? _status;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    final status = await SubscriptionService.instance.status();
    if (!mounted) return;
    setState(() => _status = status);
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  String _fmtMs(int ms) {
    if (ms <= 0) return '—';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.year}-${_two(d.month)}-${_two(d.day)} '
        '${_two(d.hour)}:${_two(d.minute)}';
  }

  String _fmtAt(DateTime? t) {
    if (t == null) return '—';
    return '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';
  }

  String get _statusLabel => switch (_status) {
        PlanStatus.pro => '会员',
        PlanStatus.trial => '试用中',
        PlanStatus.free => '未订阅',
        null => '—',
      };

  String get _envLabel {
    final env = IapService.lastEnvironment;
    if (env == 'sandbox') return '沙盒 sandbox';
    if (env == 'production') return '正式 production';
    return '—';
  }

  Future<void> _run() async {
    setState(() => _checking = true);
    final answer = await IapService.instance.refreshEntitlement().timeout(
          const Duration(seconds: 12),
          onTimeout: () {
            IapService.noteQueryFailure('timeout 12s');
            return null;
          },
        );
    final status = await SubscriptionService.instance.status();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _status = status;
      _verdict = switch (answer) {
        true => '苹果：有有效订阅',
        false => '苹果：没有有效订阅',
        null => '苹果：这次没答上来',
      };
    });
  }

  Widget _row(BuildContext context, String label, String value) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: SelectableText(value, style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.verified_outlined, size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                const Text(
                  '订阅判定（仅测试）',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            _row(context, '本机判定', _statusLabel),
            _row(
              context,
              '苹果答复',
              IapService.lastAnswer.isEmpty ? '还没查过' : IapService.lastAnswer,
            ),
            _row(context, '环境', _envLabel),
            _row(context, '到期时间', _fmtMs(IapService.lastExpiresAt)),
            _row(context, '最近查询', _fmtAt(IapService.lastCheckAt)),
            _row(context, '失败原因', IapService.lastError ?? '无'),
            if (_verdict.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  _verdict,
                  style: TextStyle(fontSize: 12, color: scheme.primary),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _checking ? null : _run,
                child: Text(_checking ? '查询中…' : '立即向苹果查一次'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
