/// 极简翻译表：以英文原文为 key，查当前语言的译文。
///
/// 为什么用英文原文当 key：整个 App 原本就是英文写死的，
/// 用原文当 key 不用给几百条文案另起名字，也不会出现 key 拼错。
/// 查不到就原样显示英文，不会崩、不会空白。
library;

import 'lang.dart';
import 'l10n_de.dart';
import 'l10n_es.dart';
import 'l10n_fr.dart';
import 'l10n_ja.dart';
import 'l10n_ko.dart';
import 'l10n_ru.dart';
import 'l10n_zh.dart';

AppLang _active = resolveEffectiveLang();

/// 语言变化时由 AppLangStore 调用，刷新缓存。
void refreshActiveLanguage() {
  _active = resolveEffectiveLang();
}

Map<String, String> _table(AppLang lang) {
  switch (lang) {
    case AppLang.zh:
      return zhStrings;
    case AppLang.ja:
      return jaStrings;
    case AppLang.ko:
      return koStrings;
    case AppLang.es:
      return esStrings;
    case AppLang.fr:
      return frStrings;
    case AppLang.de:
      return deStrings;
    case AppLang.ru:
      return ruStrings;
    case AppLang.en:
    case AppLang.system:
      return const {};
  }
}

/// 当前生效的语言（system 已经解析成具体语言）。
AppLang get activeLang => _active;

/// 按指定语言翻译一条文案；查不到返回英文原文。
String trIn(AppLang lang, String en) {
  if (lang == AppLang.en || lang == AppLang.system) return en;
  return _table(lang)[en] ?? en;
}

/// 翻译一条文案；查不到返回英文原文。
String tr(String en) {
  if (_active == AppLang.en) return en;
  return _table(_active)[en] ?? en;
}

/// 带占位符的翻译：模板里用 {0} {1} 占位。
String trArgs(String en, List<Object?> args) {
  var s = tr(en);
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', '${args[i]}');
  }
  return s;
}
