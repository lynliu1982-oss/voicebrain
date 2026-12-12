/// App 启动流程控制。
///
/// 动线（第二次审批 H3/H4 定稿）：
///   先出界面，不等网络：首屏只读上次存下的结论
///   引导页只走一次；之后一律先进主页
///   非会员（含试用中）在主页上弹一层可关闭的付费墙，关掉照常用
///   会员永不弹
///   订阅查询放后台，最多等 10 秒，超时按上次结论
library;

import 'dart:async';

import 'i18n/strings.dart';

import 'package:flutter/material.dart' hide Text;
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

/// 首屏只有两个阶段：引导页（只一次）、主页
enum _Stage { onboarding, home }

class _AppRootState extends State<AppRoot> with WidgetsBindingObserver {
  static const _kDone = 'onboarding_done';

  _Stage _stage = _Stage.onboarding;
  bool _loading = true;

  /// 付费墙是否已经盖在最上层，避免反复叠加
  bool _paywallOpen = false;
  // 用户这次运行里主动关过付费墙，后续自动弹（后台核对完、回前台）就不再补弹
  bool _paywallDismissedThisRun = false;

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

  /// 首屏判定：只用上次的结论，不问网络
  Future<void> _decide() async {
    final prefs = await SharedPreferences.getInstance();
    final done = prefs.getBool(_kDone) ?? false;
    final pro = await _isPro();
    if (!mounted) return;
    setState(() {
      _stage = done ? _Stage.home : _Stage.onboarding;
      _loading = false;
    });
    // 首帧可见就按上次结论弹（不等苹果答复），后台查完是会员再自动关掉
    if (!pro && _stage == _Stage.home) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _pushPaywall());
    }
    unawaited(_refreshInBackground(pro: pro));
  }

  /// 后台核实订阅（限 3 秒，超时沿用上次），再决定要不要弹付费墙
  Future<void> _refreshInBackground({bool? pro}) async {
    bool isPro = pro ?? await _isPro();
    try {
      final answer = await IapService.instance
          .refreshEntitlement()
          .timeout(const Duration(seconds: 10));
      if (answer != null) isPro = answer;
    } catch (_) {
      // 超时：沿用上次结论，但记下来，开发者工具里能看到卡在这一步
      IapService.noteQueryFailure('timeout 10s');
    }
    unawaited(RelayService.instance.fetchQuota());
    if (!mounted) return;
    if (isPro) {
      if (_paywallOpen) {
        _paywallOpen = false;
        Navigator.of(context).maybePop();
      }
      return;
    }
    if (_stage != _Stage.home) return;
    if (_paywallDismissedThisRun) return;
    await _pushPaywall();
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
    await IapService.instance
        .refreshEntitlement()
        .timeout(const Duration(seconds: 10))
        .catchError((Object _) {
      IapService.noteQueryFailure('timeout 10s');
      return null;
    });
    await RelayService.instance.fetchQuota();
    if (!mounted) return;
    if (_paywallOpen) return;
    if (_paywallDismissedThisRun) return;
    if (await _isPro()) return;
    if (_stage == _Stage.home) await _pushPaywall();
  }

  /// 整页盖住付费墙（试用期内也弹，关掉继续用）
  Future<void> _pushPaywall() async {
    if (_paywallOpen || _paywallDismissedThisRun) return;
    _paywallOpen = true;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (ctx) => PaywallPage(
          headline: tr('Trial ended'),
          subline: tr('Recording, transcription and reading your notes stay '
              'free. AI answers, key points and diary need a plan.'),
          onDone: () => Navigator.of(ctx).pop(),
        ),
      ),
    );
    _paywallOpen = false;
    // 走到这里说明用户把付费墙关了（没关的话不会返回），本次运行不再自动补弹
    _paywallDismissedThisRun = true;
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

    if (_stage == _Stage.onboarding) {
      return OnboardingPage(
        onFinished: () async {
          await _markDone();
          if (!mounted) return;
          setState(() => _stage = _Stage.home);
          WidgetsBinding.instance.addPostFrameCallback((_) => _pushPaywall());
          unawaited(_refreshInBackground());
        },
      );
    }

    return const HomePage();
  }
}
