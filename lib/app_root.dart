/// App 启动流程控制。
///
/// 用户定的动线：
///   首次启动 → 引导页(3 页) → 付费墙 → 主页
///   之后每次启动 → 付费墙 → 主页（用户要求：付费墙每次打开 App 都要出现）
///
/// 引导页只走一次（`onboarding_done`），付费墙每次冷启动都弹。
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'features/home/home_page.dart';
import 'features/onboarding/onboarding_page.dart';
import 'features/onboarding/paywall_page.dart';

class AppRoot extends StatefulWidget {
  const AppRoot({super.key});

  @override
  State<AppRoot> createState() => _AppRootState();
}

/// 引导流程的三个阶段
enum _Stage { onboarding, paywall, home }

class _AppRootState extends State<AppRoot> {
  static const _kDone = 'onboarding_done';

  _Stage _stage = _Stage.onboarding;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _decide();
  }

  Future<void> _decide() async {
    final prefs = await SharedPreferences.getInstance();
    final done = prefs.getBool(_kDone) ?? false;
    if (!mounted) return;
    setState(() {
      // 引导页只走一次；付费墙每次启动都先过一遍
      _stage = done ? _Stage.paywall : _Stage.onboarding;
      _loading = false;
    });
  }

  Future<void> _markDone() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDone, true);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: Color(0xFFF6F4EF),
        body: Center(child: CircularProgressIndicator()),
      );
    }

    switch (_stage) {
      case _Stage.onboarding:
        return OnboardingPage(
          onFinished: () => setState(() => _stage = _Stage.paywall),
        );

      case _Stage.paywall:
        return PaywallPage(
          onDone: () async {
            await _markDone();
            if (!mounted) return;
            setState(() => _stage = _Stage.home);
          },
        );

      case _Stage.home:
        return const HomePage();
    }
  }
}
