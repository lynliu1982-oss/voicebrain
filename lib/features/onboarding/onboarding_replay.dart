/// 重看引导页（设置页入口）。
///
/// 引导页本身只走一次（`onboarding_done` 存在 SharedPreferences 里），
/// 想再看一遍时从这里重新走一遍「三页引导 + 付费墙」，结束时直接回到设置页。
/// 不会重置订阅、试用、录音任何数据。
library;

import 'package:flutter/material.dart' hide Text;
import '../../i18n/strings.dart';

import 'onboarding_page.dart';
import 'paywall_page.dart';

class OnboardingReplayPage extends StatefulWidget {
  const OnboardingReplayPage({super.key});

  @override
  State<OnboardingReplayPage> createState() => _OnboardingReplayPageState();
}

class _OnboardingReplayPageState extends State<OnboardingReplayPage> {
  bool _paywall = false;

  @override
  Widget build(BuildContext context) {
    if (!_paywall) {
      return OnboardingPage(
        onFinished: () => setState(() => _paywall = true),
      );
    }
    return PaywallPage(
      onDone: () => Navigator.of(context).pop(),
    );
  }
}
