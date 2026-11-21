/// 识别语言偏好：默认跟系统，也可固定成苹果支持列表里的任意语言。
///
/// 为什么需要：识别语言原来直接拿 `Platform.localeName` 去匹配，
/// 系统语言改成英文后（尤其地区还在中国，读到 `en_CN`）会匹配失败，
/// 转写静默不工作。这里让用户能显式固定识别语言。
library;

import 'dart:io' show Platform;

import 'package:shared_preferences/shared_preferences.dart';

import 'speech_analyzer_transcriber.dart' show SpeechAnalyzerBridge;

class SpeechLocaleStore {
  SpeechLocaleStore._();

  static const _key = 'speech_locale_id';

  /// 最近一次读到的值：null = 跟系统；否则是固定的语言标签（如 zh_CN）。
  static String? current;

  static Future<String?> load() async {
    final p = await SharedPreferences.getInstance();
    current = p.getString(_key);
    return current;
  }

  static Future<void> save(String? localeId) async {
    current = localeId;
    final p = await SharedPreferences.getInstance();
    if (localeId == null) {
      await p.remove(_key);
    } else {
      await p.setString(_key, localeId);
    }
  }

  /// 匹配语言时该用的输入值：固定语言优先，否则交给调用方（系统语言）。
  static String? forcedLocaleId() => current;

  /// 当前选择的可读标签。
  static String label(String? localeId) =>
      localeId == null ? '跟系统 / System' : displayName(localeId, localeId);

  /// 首页角标用的短标签：跟系统显示 Auto，固定语言显示短写法。
  static String shortLabel(String? localeId) {
    if (localeId == null) return 'Auto';
    final lang = localeId.replaceAll('_', '-').split('-').first.toLowerCase();
    const short = <String, String>{
      'zh': '中文',
      'en': 'EN',
      'ja': '日本語',
      'ko': '한국어',
      'es': 'ES',
      'fr': 'FR',
      'de': 'DE',
      'pt': 'PT',
      'ru': 'RU',
      'ar': 'AR',
      'hi': 'HI',
      'it': 'IT',
      'tr': 'TR',
      'vi': 'VI',
      'th': 'TH',
      'id': 'ID',
      'yue': '粵語',
    };
    return short[lang] ?? lang.toUpperCase();
  }

  /// 语言代码的可读名称（尽量用本地写法，取不到就显示原始标签）。
  static String displayName(String localeId, String raw) {
    const known = <String, String>{
      'zh': '中文 / Chinese',
      'en': 'English',
      'ja': '日本語',
      'ko': '한국어',
      'fr': 'Français',
      'de': 'Deutsch',
      'es': 'Español',
      'pt': 'Português',
      'ru': 'Русский',
      'it': 'Italiano',
      'ar': 'العربية',
      'hi': 'हिन्दी',
      'th': 'ไทย',
      'vi': 'Tiếng Việt',
      'id': 'Bahasa Indonesia',
      'ms': 'Bahasa Melayu',
      'nl': 'Nederlands',
      'tr': 'Türkçe',
      'pl': 'Polski',
      'sv': 'Svenska',
      'da': 'Dansk',
      'fi': 'Suomi',
      'nb': 'Norsk bokmål',
      'cs': 'Čeština',
      'sk': 'Slovenčina',
      'el': 'Ελληνικά',
      'he': 'עברית',
      'uk': 'Українська',
      'ro': 'Română',
      'hu': 'Magyar',
      'ca': 'Català',
      'hr': 'Hrvatski',
      'sr': 'Српски',
      'bg': 'Български',
      'yue': '粵語',
      'wuu': '上海话',
    };
    final lang = localeId.replaceAll('_', '-').split('-').first.toLowerCase();
    final name = known[lang];
    return name == null ? raw : '$name  ($raw)';
  }

  /// 设备上苹果支持的识别语言，按「使用人口」排序；英文固定排在第二位
  /// （第一位是页面上的「跟系统」，不在这个列表里）。
  static Future<List<String>> supported() async {
    try {
      if (Platform.isIOS) {
        final list = await SpeechAnalyzerBridge().locales();
        if (list.isNotEmpty) return orderBySpeakers(list);
      }
    } catch (_) {
      // 落到兜底列表
    }
    return orderBySpeakers(const [
      'zh_CN',
      'en_US',
      'ja_JP',
      'ko_KR',
      'fr_FR',
      'de_DE',
      'es_ES',
      'pt_BR',
      'ru_RU',
      'it_IT',
      'ar_SA',
      'hi_IN',
    ]);
  }

  /// 语言按使用人口从多到少排序；英文固定在第二位。
  ///
  /// 排序依据是母语+第二语言使用者的粗略量级，只用于列表展示顺序，
  /// 不影响识别本身。列表里没有的语言排在最后，按标签字母序。
  static List<String> orderBySpeakers(List<String> ids) {
    final sorted = [...ids];
    sorted.sort((a, b) {
      final ra = _rankOf(a);
      final rb = _rankOf(b);
      if (ra != rb) return ra.compareTo(rb);
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
    return sorted;
  }

  /// 语言在「人口序」里的位置。数字越小越靠前。
  static int _rankOf(String localeId) {
    final lang = localeId.replaceAll('_', '-').split('-').first.toLowerCase();
    final i = _speakerOrder.indexOf(lang);
    if (i >= 0) {
      // 英文强制排第二（中文之后、其他语言之前）
      return lang == 'en' ? 1 : (i + 2);
    }
    return 999;
  }

  /// 除英文外，按使用人口从多到少的语言顺序。
  static const _speakerOrder = <String>[
    'zh', // 中文
    'en', // English（位置会被强制提到第二）
    'es', // 西班牙语
    'hi', // 印地语
    'ar', // 阿拉伯语
    'pt', // 葡萄牙语
    'ru', // 俄语
    'ja', // 日语
    'de', // 德语
    'fr', // 法语
    'ko', // 韩语
    'it', // 意大利语
    'tr', // 土耳其语
    'vi', // 越南语
    'th', // 泰语
    'id', // 印尼语
    'nl', // 荷兰语
    'pl', // 波兰语
    'uk', // 乌克兰语
    'ro', // 罗马尼亚语
    'el', // 希腊语
    'cs', // 捷克语
    'sv', // 瑞典语
    'hu', // 匈牙利语
    'he', // 希伯来语
    'da', // 丹麦语
    'fi', // 芬兰语
    'nb', // 挪威语
    'sk', // 斯洛伐克语
    'hr', // 克罗地亚语
    'sr', // 塞尔维亚语
    'bg', // 保加利亚语
    'ca', // 加泰罗尼亚语
    'ms', // 马来语
    'yue', // 粤语
    'wuu', // 上海话
  ];
}
