/// 所有 AI 入口的统一闸门。
///
/// 规则（用户定稿）：
/// - 7 天试用期内：AI 可用，与付费同额度（每周 100 次，问答 / 要点 / 日记共用一个池）
/// - 试用结束且未订阅 → 点任何 AI 功能，**直接弹付费页**，不再用 SnackBar 提醒
/// - 已订阅但本周额度用完 → 同样弹付费页，但标题写明「本周额度用尽 + 重置日期」
///
/// 录音、转写、看全文、改标题、导出、手动待办、手动改日记：不经过这里，永远免费。
library;

import 'package:flutter/material.dart';

import '../../data/subscription_service.dart';
import 'paywall_sheet.dart';

/// 打开付费页（底部弹层）。
void showPaywallSheet(BuildContext context, {String? title, String? subtitle}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => PaywallSheet(title: title, subtitle: subtitle),
  );
}

/// 判定能不能用 AI；不能时**当场弹付费页**并返回 false。
Future<bool> ensureAiAccess(BuildContext context) async {
  final svc = SubscriptionService.instance;
  final check = await svc.checkAi();
  if (check.ok) return true;

  final s = await svc.status();
  if (!context.mounted) return false;

  if (s == PlanStatus.pro) {
    // 已经付过钱的人：任何情况下都不再弹付费页，只告诉他这周用完了、什么时候恢复
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Weekly limit reached'),
        content: Text(check.message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  } else {
    // 试用结束、未订阅
    showPaywallSheet(
      context,
      title: 'Your free trial has ended',
      subtitle: 'Recording, transcription and reading your notes stay free. '
          'AI answers, key points and diary need a plan.',
    );
  }
  return false;
}
