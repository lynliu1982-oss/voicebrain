/// App 启动流程控制。
///
/// 用户定的动线（v73 起）：
///   首次启动  → 引导页 → 付费墙 → 主页
///   之后每次启动（冷启动）→ 未付费先过付费墙；已付费直接进主页
///   热启动（从后台切回来）→ 未付费也再弹一次付费墙；已付费不弹
///
/// 判断依据只有一条：`is_pro` 为真 = 已付费，永久跳过付费墙。
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/iap_service.dart';
import 'data/relay_service.dart';
import 'data/subscription_service.dart';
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

class _AppRootState extends State<AppRoot> with WidgetsBindingObserver {
  static const _kDone = 'onboarding_done';

  _Stage _stage = _Stage.onboarding;
  bool _loading = true;

  /// 热启动付费墙是否已经盖在最上层，避免反复叠加
  bool _paywallOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _decide();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<bool> _isPro() async {
    final s = await SubscriptionService.instance.status();
    return s == PlanStatus.pro;
  }

  Future<void> _decide() async {
    final prefs = await SharedPreferences.getInstance();
    final done = prefs.getBool(_kDone) ?? false;
    // 冷启动先问苹果：他到底还有没有有效订阅（问不到就沿用本地记录）
    await IapService.instance.refreshEntitlement();
    final pro = await _isPro();
    if (!mounted) return;
    setState(() {
      // 引导页只走一次；付费墙：已付费跳过，未付费每次都过
      if (!done) {
        _stage = _Stage.onboarding;
      } else {
        _stage = pro ? _Stage.home : _Stage.paywall;
      }
      _loading = false;
    });
  }

  /// 热启动：从后台切回前台也算“打开软件”
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _onResume();
  }

  Future<void> _onResume() async {
    if (_loading) return;
    // 回到前台：向苹果补查一次订阅（防中途到期），再跟服务器对一次次数
    await IapService.instance.refreshEntitlement();
    await RelayService.instance.fetchQuota();
    if (!mounted) return;
    if (_paywallOpen) return;
    final pro = await _isPro();
    if (!mounted) return;
    // 已付费：什么都不做，永远不再弹
    if (pro) return;
    // 未付费：已经进到主页才重新弹；还停在引导页/付费墙就不重复弹
    if (_stage == _Stage.home) await _pushPaywall();
  }

  /// 热启动时把付费墙盖在最上层（哪怕用户当时停在录音页/详情页）
  Future<void> _pushPaywall() async {
    if (_paywallOpen) return;
    _paywallOpen = true;
    final nav = Navigator.of(context, rootNavigator: true);
    await nav.push<void>(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, __, ___) => PaywallPage(
          onDone: () {
            _paywallOpen = false;
            if (nav.canPop()) nav.pop();
          },
        ),
      ),
    );
    _paywallOpen = false;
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
