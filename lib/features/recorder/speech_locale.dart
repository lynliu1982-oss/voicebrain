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

  /// 首页角标用的短标签：跟系统显示「系统」，固定语言显示中文短写法。
  static String shortLabel(String? localeId) {
    if (localeId == null) return '系统';
    final lang = localeId.replaceAll('_', '-').split('-').first.toLowerCase();
    const short = <String, String>{
      'zh': '中文',
      'en': '英语',
      'ja': '日语',
      'ko': '韩语',
      'es': '西语',
      'fr': '法语',
      'de': '德语',
      'pt': '葡语',
      'ru': '俄语',
      'ar': '阿语',
      'hi': '印地语',
      'it': '意语',
      'tr': '土语',
      'vi': '越语',
      'th': '泰语',
      'id': '印尼语',
      'yue': '粤语',
    };
    return short[lang] ?? lang.toUpperCase();
  }

  /// 语言的完整写法：英语（美国）、中文（普通话）、中文（粤语）、中文（台湾）。
  ///
  /// 列表里不用 en-US 这种简称，用户看不出地区差别。
  static String fullName(String localeId) {
    final parts = localeId.replaceAll('_', '-').split('-');
    final lang = parts.first.toLowerCase();
    var script = '';
    var region = '';
    for (final part in parts.skip(1)) {
      final lower = part.toLowerCase();
      if (lower == 'hans' || lower == 'hant') {
        script = lower;
      } else if (part.length == 2) {
        region = part.toUpperCase();
      }
    }

    // 中文按实际变体命名，不用「中文（中国）」这种说法
    if (lang == 'yue') return '中文（粤语）';
    if (lang == 'wuu') return '中文（吴语）';
    if (lang == 'zh') {
      if (region == 'TW') return '中文（台湾）';
      if (region == 'HK') return '中文（香港）';
      if (region == 'MO') return '中文（澳门）';
      if (script == 'hant') return '中文（繁体）';
      return '中文（普通话）';
    }

    final langName = _languageNames[lang] ?? lang.toUpperCase();
    if (region.isEmpty) return langName;
    final regionName = _regionNames[region] ?? region;
    return '$langName（$regionName）';
  }

  static const _languageNames = <String, String>{
    'en': '英语',
    'zh': '中文',
    'yue': '粤语',
    'wuu': '吴语',
    'ja': '日语',
    'ko': '韩语',
    'fr': '法语',
    'de': '德语',
    'es': '西班牙语',
    'pt': '葡萄牙语',
    'ru': '俄语',
    'it': '意大利语',
    'ar': '阿拉伯语',
    'hi': '印地语',
    'th': '泰语',
    'vi': '越南语',
    'id': '印尼语',
    'ms': '马来语',
    'nl': '荷兰语',
    'tr': '土耳其语',
    'pl': '波兰语',
    'sv': '瑞典语',
    'da': '丹麦语',
    'fi': '芬兰语',
    'nb': '挪威语',
    'no': '挪威语',
    'cs': '捷克语',
    'sk': '斯洛伐克语',
    'el': '希腊语',
    'he': '希伯来语',
    'uk': '乌克兰语',
    'ro': '罗马尼亚语',
    'hu': '匈牙利语',
    'ca': '加泰罗尼亚语',
    'hr': '克罗地亚语',
    'sr': '塞尔维亚语',
    'bg': '保加利亚语',
    'bn': '孟加拉语',
    'ur': '乌尔都语',
    'fa': '波斯语',
    'ta': '泰米尔语',
    'te': '泰卢固语',
    'ml': '马拉雅拉姆语',
    'kn': '卡纳达语',
    'gu': '古吉拉特语',
    'mr': '马拉地语',
    'pa': '旁遮普语',
    'ne': '尼泊尔语',
    'si': '僧伽罗语',
    'km': '高棉语',
    'lo': '老挝语',
    'my': '缅甸语',
    'sw': '斯瓦希里语',
    'am': '阿姆哈拉语',
    'zu': '祖鲁语',
    'af': '南非荷兰语',
    'sq': '阿尔巴尼亚语',
    'hy': '亚美尼亚语',
    'az': '阿塞拜疆语',
    'eu': '巴斯克语',
    'be': '白俄罗斯语',
    'bs': '波斯尼亚语',
    'et': '爱沙尼亚语',
    'fil': '菲律宾语',
    'tl': '菲律宾语',
    'ga': '爱尔兰语',
    'gl': '加利西亚语',
    'ka': '格鲁吉亚语',
    'kk': '哈萨克语',
    'lt': '立陶宛语',
    'lv': '拉脱维亚语',
    'mk': '马其顿语',
    'mn': '蒙古语',
    'sl': '斯洛文尼亚语',
    'uz': '乌兹别克语',
    'cy': '威尔士语',
    'is': '冰岛语',
    'mt': '马耳他语',
    'sd': '信德语',
    'so': '索马里语',
    'yo': '约鲁巴语',
    'ig': '伊博语',
    'ha': '豪萨语',
    'jv': '爪哇语',
    'su': '巽他语',
    'ceb': '宿务语',
  };

  static const _regionNames = <String, String>{
    'US': '美国',
    'GB': '英国',
    'CN': '中国',
    'TW': '台湾',
    'HK': '香港',
    'MO': '澳门',
    'JP': '日本',
    'KR': '韩国',
    'DE': '德国',
    'FR': '法国',
    'ES': '西班牙',
    'MX': '墨西哥',
    'AR': '阿根廷',
    'BR': '巴西',
    'PT': '葡萄牙',
    'RU': '俄罗斯',
    'IT': '意大利',
    'CA': '加拿大',
    'AU': '澳大利亚',
    'NZ': '新西兰',
    'IN': '印度',
    'SG': '新加坡',
    'MY': '马来西亚',
    'ID': '印度尼西亚',
    'TH': '泰国',
    'VN': '越南',
    'PH': '菲律宾',
    'SA': '沙特阿拉伯',
    'AE': '阿联酋',
    'EG': '埃及',
    'IL': '以色列',
    'TR': '土耳其',
    'NL': '荷兰',
    'BE': '比利时',
    'CH': '瑞士',
    'AT': '奥地利',
    'SE': '瑞典',
    'NO': '挪威',
    'DK': '丹麦',
    'FI': '芬兰',
    'PL': '波兰',
    'CZ': '捷克',
    'SK': '斯洛伐克',
    'GR': '希腊',
    'HU': '匈牙利',
    'RO': '罗马尼亚',
    'BG': '保加利亚',
    'HR': '克罗地亚',
    'RS': '塞尔维亚',
    'UA': '乌克兰',
    'IE': '爱尔兰',
    'ZA': '南非',
    'NG': '尼日利亚',
    'KE': '肯尼亚',
    'PK': '巴基斯坦',
    'BD': '孟加拉国',
    'LK': '斯里兰卡',
    'NP': '尼泊尔',
    'KZ': '哈萨克斯坦',
    'UZ': '乌兹别克斯坦',
    'IR': '伊朗',
    'IQ': '伊拉克',
    'JO': '约旦',
    'LB': '黎巴嫩',
    'MA': '摩洛哥',
    'DZ': '阿尔及利亚',
    'TN': '突尼斯',
    'CL': '智利',
    'CO': '哥伦比亚',
    'PE': '秘鲁',
    'VE': '委内瑞拉',
    'EC': '厄瓜多尔',
    'UY': '乌拉圭',
    'PY': '巴拉圭',
    'BO': '玻利维亚',
    'CR': '哥斯达黎加',
    'PA': '巴拿马',
    'DO': '多米尼加',
    'GT': '危地马拉',
    'CU': '古巴',
    'PR': '波多黎各',
    'KH': '柬埔寨',
    'LA': '老挝',
    'MM': '缅甸',
    'TZ': '坦桑尼亚',
    'ET': '埃塞俄比亚',
    'AZ': '阿塞拜疆',
    'GE': '格鲁吉亚',
    'AM': '亚美尼亚',
    'BY': '白俄罗斯',
    'BA': '波黑',
    'EE': '爱沙尼亚',
    'LT': '立陶宛',
    'LV': '拉脱维亚',
    'MK': '北马其顿',
    'MN': '蒙古',
    'SI': '斯洛文尼亚',
    'CY': '塞浦路斯',
    'IS': '冰岛',
    'MT': '马耳他',
    'SD': '苏丹',
    'SO': '索马里',
  };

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
