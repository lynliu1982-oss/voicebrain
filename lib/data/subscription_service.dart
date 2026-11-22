/// 订阅状态与额度管理。
///
/// 现行规则：
/// - 7 天免费试用，试用期内 **AI 可用**（额度和付费一样）
/// - 录音、转写、看全文、改标题、导出：**不限次数、不占额度**
/// - AI Key Points 与 AI 大脑（问答）：共用一个 **每周 100 次** 额度
/// - 试用结束 / 未订阅：AI 完全不能用；额度用完告诉下次重置日期
///
/// ⚠️ 重要：这是**纯客户端**的限制，改 App 就能绕过。
/// 审批表第 29 项已明确：上架前必须挪到服务器。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/ai_config.dart';

/// 用户的订阅状态
enum PlanStatus {
  /// 试用中
  trial,

  /// 已订阅
  pro,

  /// 试用结束且未订阅
  free,
}

/// 额度检查结果
class QuotaCheck {
  const QuotaCheck.allowed() : ok = true, message = '';
  const QuotaCheck.denied(this.message) : ok = false;

  final bool ok;
  final String message;
}

class SubscriptionService {
  SubscriptionService._();

  static final SubscriptionService instance = SubscriptionService._();

  static const _kFirstLaunch = 'first_launch_at';
  static const _kPro = 'is_pro';
  static const _kAiUsed = 'ai_used';
  static const _kQuotaWeek = 'quota_week';

  /// 服务器下发的口径（优先于本地）
  static const _kServerTrialStart = 'server_trial_start';
  static const _kServerTrialDays = 'server_trial_days';
  static const _kServerLimit = 'server_weekly_limit';

  /// 服务器报的本周已用次数，以及这组数字属于哪一周。
  /// 本地不再自己数次数，这里是唯一来源；没有数字就显示"同步中"。
  static const _kServerUsed = 'server_used';
  static const _kServerUsedWeek = 'server_used_week';

  /// 测试用：把每周上限从 100 改成任意数字（只在开发者工具里挂入口）
  static const _kAiLimit = 'ai_limit_override';

  SharedPreferences? _prefs;

  Future<SharedPreferences> get _p async =>
      _prefs ??= await SharedPreferences.getInstance();

  /// 试用起点存 iOS Keychain（见 AppDelegate.swift 的 trialStart/setTrialStart）。
  /// Keychain 在卸载重装后还在，所以只有第一次装的人能拿到 7 天；
  /// 非 iOS 或通道异常时回落到本地记录。
  static const MethodChannel _trialChannel =
      MethodChannel('voicebrain/storekit');

  Future<int> _ensureTrialStart() async {
    final p = await _p;
    final local = p.getInt(_kFirstLaunch);

    if (!kIsWeb && Platform.isIOS) {
      try {
        final fromKeychain =
            await _trialChannel.invokeMethod<int>('trialStart');
        if (fromKeychain != null) {
          // 以 Keychain 为准，同时回写本地，界面读本地即可
          await p.setInt(_kFirstLaunch, fromKeychain);
          return fromKeychain;
        }
        // 老用户升级上来：把本地已有的起点搬进 Keychain，不能重置成今天
        final seed = local ?? DateTime.now().millisecondsSinceEpoch;
        await _trialChannel.invokeMethod('setTrialStart', seed);
        await p.setInt(_kFirstLaunch, seed);
        return seed;
      } catch (_) {
        // 通道不可用（比如在别的平台跑）就按本地走
      }
    }

    if (local != null) return local;
    final now = DateTime.now().millisecondsSinceEpoch;
    await p.setInt(_kFirstLaunch, now);
    return now;
  }

  /// 服务器下发的口径覆盖本地：试用起点、试用天数、每周额度。
  /// 服务器是唯一账本，本地只用这些数字来显示。
  Future<void> applyServerPolicy({
    int? trialStartMs,
    int? trialDays,
    int? weeklyQuota,
  }) async {
    final p = await _p;
    if (trialStartMs != null) await p.setInt(_kServerTrialStart, trialStartMs);
    if (trialDays != null) await p.setInt(_kServerTrialDays, trialDays);
    if (weeklyQuota != null) await p.setInt(_kServerLimit, weeklyQuota);
  }

  /// 服务器报的"本周已用几次"直接落盘。
  /// 每次启动、回到前台时同步一次，界面数字就跟服务器对齐。
  /// 本地不参与计数，服务器没给数字就一直显示同步中。
  Future<void> applyServerUsage({required int used, int? limit}) async {
    final p = await _p;
    await p.setInt(_kServerUsed, used < 0 ? 0 : used);
    await p.setString(_kServerUsedWeek, _weekKey(DateTime.now()));
    if (limit != null && limit > 0) await p.setInt(_kServerLimit, limit);
  }

  /// 本周服务器账上的已用次数；这周还没同步到就返回 null。
  Future<int?> serverUsedThisWeek() async {
    await _resetIfNewWeek();
    final p = await _p;
    if (p.getString(_kServerUsedWeek) != _weekKey(DateTime.now())) return null;
    return p.getInt(_kServerUsed);
  }

  /// App 启动时调用一次：记录首次启动时间（试用的起点）
  Future<void> init() async {
    await _ensureTrialStart();
    // 跨周重置 AI 额度
    await _resetIfNewWeek();
  }

  /// 试用结束时间。服务器给过起点就以服务器为准。
  Future<DateTime?> trialEndsAt() async {
    final p = await _p;
    final srvStart = p.getInt(_kServerTrialStart);
    if (srvStart != null) {
      final days = p.getInt(_kServerTrialDays) ?? AiConfig.trialDays;
      return DateTime.fromMillisecondsSinceEpoch(srvStart)
          .add(Duration(days: days));
    }
    final start = await _ensureTrialStart();
    return DateTime.fromMillisecondsSinceEpoch(start)
        .add(const Duration(days: AiConfig.trialDays));
  }

  /// 当前状态
  Future<PlanStatus> status() async {
    final p = await _p;
    if (p.getBool(_kPro) == true) return PlanStatus.pro;

    final end = await trialEndsAt();
    if (end == null) return PlanStatus.trial;
    return DateTime.now().isBefore(end) ? PlanStatus.trial : PlanStatus.free;
  }

  /// 是否能使用 AI（试用中 or 已订阅）
  Future<bool> canUseAi() async {
    final s = await status();
    return s != PlanStatus.free;
  }

  /// 试用还剩几天（向上取整，显示用）
  Future<int> trialDaysLeft() async {
    final end = await trialEndsAt();
    if (end == null) return AiConfig.trialDays;
    final diff = end.difference(DateTime.now());
    if (diff.isNegative) return 0;
    return (diff.inHours / 24).ceil();
  }

  // ───────────────────────── 额度 ─────────────────────────
  //
  // 录音、转写、看全文、改标题、导出：**不占额度，不限次数**。
  // AI Key Points 与 AI 大脑（问答）：共用一个每周 100 次的额度。
  // 周期按自然周算（周一 00:00 起），到期自动清零。

  static String _two(int v) => v.toString().padLeft(2, '0');

  /// 本周的起点：固定按北京时间（UTC+8）周一 00:00 算。
  ///
  /// 跟服务器口径一致，不跟手机时区走——否则把手机时区改到还没到周一，
  /// 额度就能提前刷新。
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
      // 旧的本地计数只用来清掉，不再参与任何计算
      await p.setInt(_kAiUsed, 0);
      // 新的一周，服务器数字也要重新拉一次
      await p.remove(_kServerUsed);
      await p.remove(_kServerUsedWeek);
    }
  }

  /// 下次重置日（显示用，格式 M/D）
  Future<String> resetDateLabel() async {
    final next = _weekStart(DateTime.now()).add(const Duration(days: 7));
    return '${next.month}/${next.day}';
  }

  /// 本周上限。默认 [AiConfig.aiWeeklyLimit]；
  /// 开发者工具可以临时覆盖成任意数字用来测额度。
  Future<int> weeklyLimit() async {
    final p = await _p;
    final v = p.getInt(_kAiLimit);
    if (v != null && v > 0) return v;
    // 服务器下发的额度优先于代码里的常量
    final srv = p.getInt(_kServerLimit);
    if (srv != null && srv > 0) return srv;
    return AiConfig.aiWeeklyLimit;
  }

  /// 设置测试用的上限；传 null 表示恢复默认 100
  Future<void> setWeeklyLimit(int? v) async {
    final p = await _p;
    if (v == null || v <= 0) {
      await p.remove(_kAiLimit);
    } else {
      await p.setInt(_kAiLimit, v);
    }
  }

  /// AI 每周还剩多少次（问答和要点归纳共用）。
  ///
  /// 只认服务器报的数字。服务器还没给这周的数就返回 null，
  /// 界面显示"正在同步"，不自己编一个数出来。
  Future<int?> aiRemaining() async {
    final s = await status();
    if (s == PlanStatus.free) return 0;

    final used = await serverUsedThisWeek();
    if (used == null) return null;
    final limit = await weeklyLimit();
    // 试用期给和付费一样的额度
    return (limit - used).clamp(0, limit);
  }

  /// 问答剩余次数（与要点归纳共用同一个池）
  Future<int?> askRemaining() => aiRemaining();

  /// 要点归纳剩余次数（与问答共用同一个池）
  Future<int?> summaryRemaining() => aiRemaining();

  /// 问答前的额度检查
  Future<QuotaCheck> checkAsk() => checkAi();

  /// 要点归纳前的额度检查
  Future<QuotaCheck> checkSummary() => checkAi();

  /// 两个 AI 功能共用的检查。顺序固定，跟服务器口径一致：
  /// 1) 服务器已报本周次数用满 → 先报额度（付费用户也走这条，提示才对）
  /// 2) 没有有效订阅且 7 天试用已过 → 报试用过期
  /// 数字还没同步到时不再本地拦人，让请求直接打到服务器，
  /// 超额由服务器返回额度用完，客户端只负责显示提示。
  Future<QuotaCheck> checkAi() async {
    final used = await serverUsedThisWeek();
    final limit = await weeklyLimit();
    if (used != null && used >= limit) {
      final date = await resetDateLabel();
      return QuotaCheck.denied(
        'Weekly AI quota used up ($limit). Resets on $date.',
      );
    }

    final s = await status();
    if (s == PlanStatus.free) {
      return const QuotaCheck.denied(
        'Your 7-day free trial has ended. Subscribe to keep AI answers, '
        'key points and diary.',
      );
    }
    return const QuotaCheck.allowed();
  }

  /// 把本周 AI 额度清零（只在带 DEV_TOOLS 的测试包里挂入口）。
  ///
  /// 注意：这个方法本身不判断构建类型，入口在 DeveloperToolsPage，
  /// 而那个页面只有 kDevTools 的包才进得去（正式包连点版本号也没反应）。
  Future<void> resetWeeklyQuota() async {
    final p = await _p;
    await p.setInt(_kAiUsed, 0);
    await p.setString(_kQuotaWeek, _weekKey(DateTime.now()));
    await p.setInt(_kServerUsed, 0);
    await p.setString(_kServerUsedWeek, _weekKey(DateTime.now()));
  }

  /// 内购回调写入：购买 / 恢复成功时置为已订阅
  Future<void> setPro(bool v) async {
    final p = await _p;
    await p.setBool(_kPro, v);
  }

  /// 调试用：一键设为订阅用户（仅调试构建可用）
  ///
  /// ⚠️ 只在 debug 构建生效，release 构建里这个调用会被直接忽略，
  /// 防止它变成"绕过付费"的正式功能。
  Future<void> debugSetPro(bool v) async {
    if (!kDebugMode) {
      debugPrint('debugSetPro 在正式构建中被忽略');
      return;
    }
    final p = await _p;
    await p.setBool(_kPro, v);
  }

  /// 调试用：重置试用起点（把试用期改回满额），仅调试构建可用
  Future<void> debugResetTrial() async {
    if (!kDebugMode) return;
    final p = await _p;
    await p.setInt(_kFirstLaunch, DateTime.now().millisecondsSinceEpoch);
    await p.setInt(_kAiUsed, 0);
  }
}
