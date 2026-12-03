import 'dart:async';

import 'package:flutter/material.dart';

import 'app_root.dart';
import 'app_theme.dart';
import 'data/iap_service.dart';
import 'data/device_key_service.dart';
import 'data/relay_service.dart';
import 'data/subscription_service.dart';
import 'features/recorder/speech_locale.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 初始化试用起点与月度额度（本地）
  await SubscriptionService.instance.init();
  // 设备登记：第一次开机做一次，失败本次不重试，下次开机再来
  unawaited(DeviceKeyService.instance.ensureRegistered());
  // 启动时跟服务器对一次本周已用次数
  unawaited(RelayService.instance.fetchQuota());
  // 识别语言偏好（跟系统 / 中文 / English）
  await SpeechLocaleStore.load();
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
