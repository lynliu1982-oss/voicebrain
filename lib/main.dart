import 'dart:async';

import 'package:flutter/material.dart';

import 'app_root.dart';
import 'app_theme.dart';
import 'data/iap_service.dart';
import 'data/subscription_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 初始化试用起点与月度额度（本地）
  await SubscriptionService.instance.init();
  // 内购：订阅购买结果流 + 拉商品（失败不影响启动，页面会显示原因）
  unawaited(IapService.instance.init());
  runApp(const MemoryVoiceApp());
}

class MemoryVoiceApp extends StatelessWidget {
  const MemoryVoiceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Second Brain',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      // 启动流程：引导页 → 付费墙 → 主页（见 app_root.dart）
      home: const AppRoot(),
    );
  }
}
