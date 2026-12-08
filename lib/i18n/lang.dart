/// 界面语言：默认跟随系统，也可以由用户在首页右上角自选 8 种主流语言。
///
/// 这个设置同时管两件事：
///   1. App 里所有系统文字用哪种语言显示；
///   2. 语音识别用哪种语言（选了「跟随系统」就用系统语言）。
library;

import 'dart:io' show Platform;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 可选语言。system 表示跟随系统。
enum AppLang {
  system('system', '', ''),
  en('en', 'English', 'English'),
  zh('zh', '中文', '中文'),
  ja('ja', '日本語', '日本語'),
  ko('ko', '한국어', '한국어'),
  es('es', 'Español', 'Español'),
  fr('fr', 'Français', 'Français'),
  de('de', 'Deutsch', 'Deutsch'),
  ru('ru', 'Русский', 'Русский');

  const AppLang(this.code, this.nativeName, this.displayName);

  /// 存盘用的代号；'system' 表示跟随系统。
  final String code;

  /// 语言自己的写法（语言列表里显示）。
  final String nativeName;

  /// 列表里显示的名字。
  final String displayName;

  static AppLang fromCode(String? code) {
    for (final l in AppLang.values) {
      if (l.code == code) return l;
    }
    return AppLang.system;
  }

  /// 识别语言的 BCP-47 代号。跟随系统时给 null（交给系统自己定）。
  String? get speechLocaleId {
    switch (this) {
      case AppLang.system:
        return null;
      case AppLang.en:
        return 'en-US';
      case AppLang.zh:
        return 'zh-CN';
      case AppLang.ja:
        return 'ja-JP';
      case AppLang.ko:
        return 'ko-KR';
      case AppLang.es:
        return 'es-ES';
      case AppLang.fr:
        return 'fr-FR';
      case AppLang.de:
        return 'de-DE';
      case AppLang.ru:
        return 'ru-RU';
    }
  }
}

/// 当前语言状态：启动时读盘，改的时候立刻通知界面重建。
class AppLangStore {
  AppLangStore._();

  static final ValueNotifier<AppLang> current =
      ValueNotifier<AppLang>(AppLang.system);

  static const _key = 'app_language_v1';

  static Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      current.value = AppLang.fromCode(sp.getString(_key));
    } catch (_) {
      current.value = AppLang.system;
    }
  }

  static Future<void> set(AppLang lang) async {
    current.value = lang;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, lang.code);
    } catch (_) {}
  }
}

/// 把「跟随系统」落到一个具体语言上，供文字翻译用。
///
/// 系统语言不在我们支持的 8 种里时退回英文。
AppLang resolveEffectiveLang() {
  final chosen = AppLangStore.current.value;
  if (chosen != AppLang.system) return chosen;
  final systemCode = _systemLanguageCode();
  final base = systemCode.split(RegExp('[-_]')).first.toLowerCase();
  for (final l in AppLang.values) {
    if (l != AppLang.system && l.code == base) return l;
  }
  return AppLang.en;
}

String _systemLanguageCode() {
  try {
    final locales = PlatformDispatcher.instance.locales;
    if (locales.isNotEmpty) return locales.first.languageCode;
  } catch (_) {}
  try {
    return Platform.localeName;
  } catch (_) {
    return 'en';
  }
}

/// MaterialApp 用的 Locale；跟随系统时返回 null（由系统决定）。
Locale? appLocale() {
  final chosen = AppLangStore.current.value;
  if (chosen == AppLang.system) return null;
  return Locale(chosen.code);
}

/// 支持的语言（"跟随系统" 之外）。
const supportedAppLocales = <Locale>[
  Locale('en'),
  Locale('zh'),
  Locale('ja'),
  Locale('ko'),
  Locale('es'),
  Locale('fr'),
  Locale('de'),
  Locale('ru'),
];
