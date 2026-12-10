import 'dart:async';

import 'package:flutter/material.dart';

import 'app_root.dart';
import 'app_theme.dart';
import 'data/iap_service.dart';
import 'data/device_key_service.dart';
import 'data/relay_service.dart';
import 'data/subscription_service.dart';
import 'i18n/app_localizations.dart';
import 'i18n/lang.dart';
import 'i18n/lang_scope.dart';
import 'i18n/strings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 界面语言：跟随系统或用户自选（同时决定识别语言）
  await AppLangStore.load();
  refreshActiveLanguage();
  // 初始化试用起点与月度额度（本地）
  await SubscriptionService.instance.init();
  // 设备登记：第一次开机做一次，失败本次不重试，下次开机再来
  unawaited(DeviceKeyService.instance.ensureRegistered());
  // 启动时跟服务器对一次本周已用次数
  unawaited(RelayService.instance.fetchQuota());
  // 内购：订阅购买结果流 + 拉商品（失败不影响启动，页面会显示原因）
  unawaited(IapService.instance.init());
  runApp(const MemoryVoiceApp());
}

class MemoryVoiceApp extends StatelessWidget {
  const MemoryVoiceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppLang>(
      valueListenable: AppLangStore.current,
      builder: (context, lang, _) {
        refreshActiveLanguage();
        return AppLangScope(
          lang: lang,
          child: MaterialApp(
          title: 'Second Brain',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          // 系统语言 / 用户自选：界面文字与系统控件都跟着走
          locale: appLocale(),
          supportedLocales: supportedAppLocales,
          // 系统控件文案（复制/粘贴/确定/取消等）走自建译文表，不依赖官方语言包
          localizationsDelegates: const [
            AppMaterialLocalizations.delegate,
            AppCupertinoLocalizations.delegate,
          ],
          // 启动流程：引导页 → 付费墙 → 主页（见 app_root.dart）
          home: const AppRoot(),
          ),
        );
      },
    );
  }
}
