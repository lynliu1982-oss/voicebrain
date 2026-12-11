/// 所有 AI 入口的统一闸门（按逻辑图 v1）。
///
/// 规则：
/// - 未登记设备：AI 直接不给，提示「设备未登记，请重启 App 重试」
/// - 试用中 / 会员：AI 可用，额度由服务器判
/// - 试用结束且未订阅：点任何 AI 功能直接弹付费页
/// - 会员本周用完：只提示本周用完 + 恢复日期，永不弹付费页
///
/// 录音、转写、看全文、改标题、导出、手动待办、手动改日记：不经过这里，永远免费。
library;

import '../../i18n/strings.dart';
import 'package:flutter/material.dart' hide Text;
import '../../../i18n/ttext.dart';

import '../../data/subscription_service.dart';
import '../legal/ai_consent.dart';
import '../onboarding/paywall_page.dart';

/// 打开付费页（全 App 唯一的整页付费墙）。
Future<void> showPaywall(
  BuildContext context, {
  String? headline,
  String? subline,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (ctx) => PaywallPage(
        headline: headline,
        subline: subline,
        onDone: () => Navigator.of(ctx).pop(),
      ),
    ),
  );
}

/// 判定能不能用 AI；不能时当场给提示（或弹付费页）并返回 false。
Future<bool> ensureAiAccess(BuildContext context) async {
  if (!await AiConsent.ensure(context)) return false;

  final svc = SubscriptionService.instance;
  final check = await svc.checkAi();
  if (check.ok) return true;
  if (!context.mounted) return false;

  if (check.deny == QuotaDeny.unregistered) {
    // 设备证明拿不到：不是没付钱，别弹付费页误导人
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Device not registered')),
        content: Text(check.message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr('OK')),
          ),
        ],
      ),
    );
    return false;
  }

  final s = await svc.status();
  if (!context.mounted) return false;

  if (s == PlanStatus.pro) {
    // 已经付过钱的人：任何情况下都不再弹付费页
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Weekly limit reached')),
        content: Text(check.message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr('OK')),
          ),
        ],
      ),
    );
  } else {
    // 试用结束、未订阅
    showPaywall(
      context,
      headline: tr('Trial ended'),
      subline: tr('Recording, transcription and reading your notes stay '
          'free. AI answers, key points and diary need a plan.'),
    );
  }
  return false;
}
