/// 用户判定：身份在本地（只认苹果答复），次数在服务器（只认服务器数字）。
///
/// 规则（用户定稿，逻辑图为准）：
/// - 会员：只看苹果的当前有效订阅；查不到就沿用上次结论，不许降级
/// - 试用：没订阅时，从本机钥匙串里的首次安装时间算 7 天（重装不重置）
/// - 未登记：本机没有苹果盖章的设备证明 → AI 入口拦住，其他功能照常
/// - 额度：只显示服务器返回的剩余次数，本地不数、不存、不拦人
///
/// 录音、转写、看全文、改标题、导出、手动待办、编辑已生成日记：永远免费。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/ai_config.dart';
import '../dev_flags.dart';
import 'device_key_service.dart';
import 'relay_service.dart';

/// 用户的会员状态（只由苹果答复决定）
enum PlanStatus {
  /// 试用中
  trial,

  /// 已订阅
  pro,

  /// 试用结束且未订阅
  free,
}

/// 为什么不能用 AI
enum QuotaDeny { none, unregistered, trialEnded, quotaExceeded }

/// 判定结果
class QuotaCheck {
  const QuotaCheck.allowed() : ok = true, deny = QuotaDeny.none, message = '';
  const QuotaCheck.denied(this.deny, this.message) : ok = false;

  final bool ok;
  final QuotaDeny deny;
  final String message;
}

class SubscriptionService {
  SubscriptionService._();

  static final SubscriptionService instance = SubscriptionService._();

  static const _kFirstLaunch = 'first_launch_at';
  static const _kPro = 'is_pro';
  static const _kQuotaWeek = 'quota_week';
  /// 上次从苹果拿到的到期时间（显示用，不参与判定）
  static const _kProExpiry = 'pro_expires_at';

  /// 测试用：把每周上限改掉（只在开发者工具里挂入口，仅显示用）
  static const _kAiLimit = 'ai_limit_override';

  /// 测试用：强制试用起点（只由设置页测试卡写入，正式包永不读）
  static const _kTrialOverride = 'trial_override_at';

  /// 与苹果 StoreKit 2 通话的通道（见 AppDelegate.swift）
  static const MethodChannel _storeChannel =
      MethodChannel('voicebrain/storekit');

  SharedPreferences? _prefs;

  Future<SharedPreferences> get _p async =>
      _prefs ??= await SharedPreferences.getInstance();

  bool get _isIos => !kIsWeb && Platform.isIOS;

  // ───────────────────── 试用（只认本机钥匙串） ─────────────────────

  /// 试用起点存 iOS Keychain（见 AppDelegate.swift 的 trialStart/setTrialStart）。
  /// 卸载重装后还在，所以只有第一次装的人能拿到 7 天。
  Future<int> _ensureTrialStart() async {
    final p = await _p;
    // 测试包：设置页压的「强制起点」优先，保证归零/到期/过期一定按下去生效；
    // 正式包 kDevTools 为 false，这段永远不会走，真实判定仍只看钥匙串。
    if (kDevTools) {
      final forced = p.getInt(_kTrialOverride);
      if (forced != null) {
        await p.setInt(_kFirstLaunch, forced);
        return forced;
      }
    }
    final local = p.getInt(_kFirstLaunch);

    if (_isIos) {
      try {
        final fromKeychain =
            await _storeChannel.invokeMethod<int>('trialStart');
        if (fromKeychain != null) {
          // 以钥匙串为准，同时回写本地，界面读本地即可
          await p.setInt(_kFirstLaunch, fromKeychain);
          return fromKeychain;
        }
        // 老用户升级上来：把本地已有的起点搬进钥匙串，不能重置成今天
        final seed = local ?? DateTime.now().millisecondsSinceEpoch;
        await _storeChannel.invokeMethod('setTrialStart', seed);
        await p.setInt(_kFirstLaunch, seed);
        return seed;
      } catch (_) {
        // 通道异常就按本地走
      }
    }

    if (local != null) return local;
    final now = DateTime.now().millisecondsSinceEpoch;
    await p.setInt(_kFirstLaunch, now);
    return now;
  }

  /// App 启动时调用一次：记录首次启动时间（试用的起点）
  Future<void> init() async {
    await _ensureTrialStart();
    await _clearLegacyQuota();
    await _resetIfNewWeek();
  }

  /// 试用结束时间（本机钥匙串起点 + 7 天）
  Future<DateTime> trialEndsAt() async {
    final start = await _ensureTrialStart();
    return DateTime.fromMillisecondsSinceEpoch(start)
        .add(Duration(days: AiConfig.trialDays));
  }

  // ───────────────────── 会员（只认苹果） ─────────────────────

  /// 当前状态。会员与否只看 [_kPro]，它只由 IapService.refreshEntitlement
  /// 在苹果给出明确答复时写入；查不到就沿用上次结论，绝不降级。
  Future<PlanStatus> status() async {
    final p = await _p;
    if (p.getBool(_kPro) == true) return PlanStatus.pro;
    final end = await trialEndsAt();
    return DateTime.now().isBefore(end) ? PlanStatus.trial : PlanStatus.free;
  }

  /// 是否能使用 AI（先看登记，再看会员/试用）
  Future<bool> canUseAi() async => (await checkAi()).ok;

  /// 试用还剩几天（本机算，0 = 已过）
  Future<int> trialDaysLeft() async {
    final end = await trialEndsAt();
    final left = end.difference(DateTime.now());
    if (left.isNegative) return 0;
    final days = (left.inMinutes / (24 * 60)).ceil();
    if (days < 0) return 0;
    return days > AiConfig.trialDays ? AiConfig.trialDays : days;
  }

  // ───────────────────── 额度（只读服务器） ─────────────────────

  static String _two(int v) => v.toString().padLeft(2, '0');

  /// 本周的起点：固定按北京时间（UTC+8）周一 00:00 算，跟服务器口径一致。
  static const Duration _beijing = Duration(hours: 8);

  static DateTime _weekStart(DateTime t) {
    final bj = t.toUtc().add(_beijing);
    final d = DateTime.utc(bj.year, bj.month, bj.day);
    return d.subtract(Duration(days: d.weekday - DateTime.monday));
  }

  static String _weekKey(DateTime t) {
    final s = _weekStart(t);
    return '${s.year}-${_two(s.month)}-${_two(s.day)}';
  }

  Future<void> _resetIfNewWeek() async {
    final p = await _p;
    final nowKey = _weekKey(DateTime.now());
    final saved = p.getString(_kQuotaWeek);
    if (saved != nowKey) {
      await p.setString(_kQuotaWeek, nowKey);
    }
  }

  /// 下次重置日（显示用，格式 M/D）
  Future<String> resetDateLabel() async {
    final next = _weekStart(DateTime.now()).add(const Duration(days: 7));
    return '${next.month}/${next.day}';
  }

  /// 本周上限。默认 [AiConfig.aiWeeklyLimit]；开发者工具可临时覆盖（只影响显示）
  Future<int> weeklyLimit() async {
    final p = await _p;
    final v = p.getInt(_kAiLimit);
    if (v != null && v > 0) return v;
    return AiConfig.aiWeeklyLimit;
  }

  Future<void> setWeeklyLimit(int? v) async {
    final p = await _p;
    if (v == null || v <= 0) {
      await p.remove(_kAiLimit);
    } else {
      await p.setInt(_kAiLimit, v);
    }
  }

  /// AI 每周还剩多少次。每次调用都回服务器拉，只认 remaining。
  /// 拉不到返回 null，界面显示「同步中」，本地不存也不算。
  Future<int?> aiRemaining() async =>
      (await RelayService.instance.fetchQuota())?.remaining;

  /// 首页那行字：拿到数字就是数字，拿不到要说清卡在哪一步，不许一直「同步中」
  Future<String> quotaLine() async {
    if (_isIos && await DeviceKeyService.instance.deviceKey() == null) {
      return 'not synced: device not registered';
    }
    final snap = await RelayService.instance.fetchQuota();
    final left = snap?.remaining;
    if (left != null) return '$left left this week';
    return 'not synced: ${RelayService.lastError ?? 'no response'}';
  }

  Future<int?> askRemaining() => aiRemaining();

  Future<int?> summaryRemaining() => aiRemaining();

  // ───────────────────── 判定 ─────────────────────

  Future<QuotaCheck> checkAsk() => checkAi();

  Future<QuotaCheck> checkSummary() => checkAi();

  /// 能不能用 AI。顺序固定，跟逻辑图一致：
  /// 1) 未登记 → 先等这次登记，等不到才拦（设备证明拿不到，AI 入口不给）
  /// 2) 试用结束且未订阅 → 拦住（付费墙）
  /// 3) 其他 → 放行；额度是否超由服务器判，本地不拦
  ///
  /// 冷启动的登记是异步跑的（main 里 unawaited），界面不等它。
  /// 用户第一次点 AI 往往比登记先到，所以这里不能直接判「未登记」把人踢回去重启：
  /// 先 await 一次 ensureRegistered（内部单飞，重复调用安全），带超时，
  /// 等不到才拦。
  Future<QuotaCheck> checkAi() async {
    if (_isIos) {
      if (await DeviceKeyService.instance.deviceKey() == null) {
        try {
          await DeviceKeyService.instance
              .ensureRegistered()
              .timeout(const Duration(seconds: 8));
        } catch (_) {
          // 超时或登记报错：按未登记处理，不在这里重试，避免卡住 AI 入口
        }
        if (await DeviceKeyService.instance.deviceKey() == null) {
          return const QuotaCheck.denied(
            QuotaDeny.unregistered,
            'Device not registered. Restart the app and try again.',
          );
        }
      }
    }

    final s = await status();
    if (s == PlanStatus.free) {
      return const QuotaCheck.denied(
        QuotaDeny.trialEnded,
        'Your 7-day free trial has ended. Continue to keep AI answers, '
        'key points and diary.',
      );
    }
    return const QuotaCheck.allowed();
  }

  /// 服务器回话「本周用完了」时，按身份分开提示
  Future<QuotaCheck> quotaExceededCheck() async {
    final s = await status();
    final date = await resetDateLabel();
    if (s == PlanStatus.pro) {
      final limit = await weeklyLimit();
      return QuotaCheck.denied(
        QuotaDeny.quotaExceeded,
        'Weekly AI quota used up ($limit). Resets on $date.',
      );
    }
    return const QuotaCheck.denied(
      QuotaDeny.quotaExceeded,
      'Weekly AI quota used up.',
    );
  }

  /// 清掉历史遗留在手机上的额度缓存（老版本会把数字存下来算剩余）
  Future<void> resetWeeklyQuota() async {
    await _clearLegacyQuota();
  }

  Future<void> _clearLegacyQuota() async {
    final p = await _p;
    await p.remove('ai_used');
    await p.remove('server_used');
    await p.remove('server_used_week');
    await p.remove('server_weekly_limit');
  }

  /// 苹果答复「有 / 没有有效订阅」时写入（唯一写入点，见 IapService）
  Future<void> setPro(bool v, {int? expiresAtMs}) async {
    final p = await _p;
    await p.setBool(_kPro, v);
    // 到期时间一并存下，只在开发者工具里显示，不参与判定
    if (v && expiresAtMs != null && expiresAtMs > 0) {
      await p.setInt(_kProExpiry, expiresAtMs);
    } else if (!v) {
      await p.remove(_kProExpiry);
    }
  }

  /// 上次从苹果拿到的到期时间（毫秒）；没拿到是 null
  Future<int?> proExpiresAtMs() async => (await _p).getInt(_kProExpiry);

  /// 调试用：一键设为订阅用户
  /// 只有带 DEV_TOOLS 打的测试包才生效，上架包里这段被裁掉
  Future<void> debugSetPro(bool v) async {
    if (!kDevTools) {
      debugPrint('debugSetPro 在正式构建中被忽略');
      return;
    }
    await (await _p).setBool(_kPro, v);
  }

  /// 调试用：把试用起点改成「ago 之前」（测试包才能用）。
  /// 传 Duration.zero 就是归零（从今天重新计 7 天）；
  /// 传 7 天就是正好到期；传 8 天就是已过期。
  /// 顺带把会员标记压回 false，否则「Mark as subscriber」会一直压住试用，
  /// 让人以为开关没生效。
  Future<void> debugSetTrialAgo(Duration ago) async {
    if (!kDevTools) return;
    final p = await _p;
    final ts = DateTime.now().subtract(ago).millisecondsSinceEpoch;
    await p.setBool(_kPro, false);
    await p.setInt(_kTrialOverride, ts);
    await p.setInt(_kFirstLaunch, ts);
    if (_isIos) {
      try {
        await _storeChannel.invokeMethod('setTrialStart', ts);
      } catch (_) {}
    }
  }

  /// 调试用：清掉强制起点，回到真实钥匙串时间（测试包才能用）
  Future<void> debugClearTrialOverride() async {
    if (!kDevTools) return;
    await (await _p).remove(_kTrialOverride);
  }

  /// 调试用：重置试用起点（测试包才能用）
  Future<void> debugResetTrial() => debugSetTrialAgo(Duration.zero);
}
