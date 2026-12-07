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
      localeId == null ? 'System' : displayName(localeId, localeId);

  /// 首页角标用的短标签：跟系统显示 System，固定语言显示语言代码。
  static String shortLabel(String? localeId) {
    if (localeId == null) return 'System';
    final lang = localeId.replaceAll('_', '-').split('-').first;
    return lang.toUpperCase();
  }
  /// 语言列表的写法：每种语言用它自己的文字。
  ///
  /// 日本語（日本人看得懂）、中文（普通话）、Français（法国人看得懂）；
  /// 地区用英文，保证跨语言的人都认得。中文变体单独命名，不用「中文（中国）」。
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

    // 中文变体按实际叫法区分
    if (lang == 'yue') return 'Cantonese';
    if (lang == 'wuu') return 'Wu';
    if (lang == 'zh') {
      if (region == 'TW') return 'Chinese (Taiwan)';
      if (region == 'HK') return 'Chinese (Hong Kong)';
      if (region == 'MO') return 'Chinese (Macau)';
      if (script == 'hant') return 'Chinese (Traditional)';
      return 'Chinese (Mandarin)';
    }

    final langName = _languageNames[lang] ?? lang.toUpperCase();
    if (region.isEmpty) return langName;
    final regionName = _regionNames[region] ?? region;
    return '$langName ($regionName)';
  }

  /// 语言自己的写法（母语写法），不会出现「只有英文」的情况。
  static const _languageNames = <String, String>{
    'en': 'English',
    'zh': '中文',
    'yue': '粤语',
    'wuu': '吴语',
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
    'no': 'Norsk',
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
    'bn': 'বাংলা',
    'ur': 'اردو',
    'fa': 'فارسی',
    'ta': 'தமிழ்',
    'te': 'తెలుగు',
    'ml': 'മലയാളം',
    'kn': 'ಕನ್ನಡ',
    'gu': 'ગુજરાતી',
    'mr': 'मराठी',
    'pa': 'ਪੰਜਾਬੀ',
    'ne': 'नेपाली',
    'si': 'සිංහල',
    'km': 'ខ្មែរ',
    'lo': 'ລາວ',
    'my': 'မြန်မာ',
    'sw': 'Kiswahili',
    'am': 'አማርኛ',
    'zu': 'isiZulu',
    'af': 'Afrikaans',
    'sq': 'Shqip',
    'hy': 'Հայերեն',
    'az': 'Azərbaycan dili',
    'eu': 'Euskara',
    'be': 'Беларуская',
    'bs': 'Bosanski',
    'et': 'Eesti',
    'fil': 'Filipino',
    'tl': 'Filipino',
    'ga': 'Gaeilge',
    'gl': 'Galego',
    'ka': 'ქართული',
    'kk': 'Қазақша',
    'lt': 'Lietuvių',
    'lv': 'Latviešu',
    'mk': 'Македонски',
    'mn': 'Монгол',
    'sl': 'Slovenščina',
    'uz': 'Oʻzbekcha',
    'cy': 'Cymraeg',
    'is': 'Íslenska',
    'mt': 'Malti',
    'sd': 'سنڌي',
    'so': 'Soomaali',
    'yo': 'Yorùbá',
    'ig': 'Igbo',
    'ha': 'Hausa',
    'jv': 'Basa Jawa',
    'su': 'Basa Sunda',
    'ceb': 'Cebuano',
  };

  static const _regionNames = <String, String>{
    'US': 'United States',
    'GB': 'United Kingdom',
    'CN': 'China',
    'TW': 'Taiwan',
    'HK': 'Hong Kong',
    'MO': 'Macao',
    'JP': 'Japan',
    'KR': 'Korea',
    'DE': 'Germany',
    'FR': 'France',
    'ES': 'Spain',
    'MX': 'Mexico',
    'AR': 'Argentina',
    'BR': 'Brazil',
    'PT': 'Portugal',
    'RU': 'Russia',
    'IT': 'Italy',
    'CA': 'Canada',
    'AU': 'Australia',
    'NZ': 'New Zealand',
    'IN': 'India',
    'SG': 'Singapore',
    'MY': 'Malaysia',
    'ID': 'Indonesia',
    'TH': 'Thailand',
    'VN': 'Vietnam',
    'PH': 'Philippines',
    'SA': 'Saudi Arabia',
    'AE': 'United Arab Emirates',
    'EG': 'Egypt',
    'IL': 'Israel',
    'TR': 'Türkiye',
    'NL': 'Netherlands',
    'BE': 'Belgium',
    'CH': 'Switzerland',
    'AT': 'Austria',
    'SE': 'Sweden',
    'NO': 'Norway',
    'DK': 'Denmark',
    'FI': 'Finland',
    'PL': 'Poland',
    'CZ': 'Czechia',
    'SK': 'Slovakia',
    'GR': 'Greece',
    'HU': 'Hungary',
    'RO': 'Romania',
    'BG': 'Bulgaria',
    'HR': 'Croatia',
    'RS': 'Serbia',
    'UA': 'Ukraine',
    'IE': 'Ireland',
    'ZA': 'South Africa',
    'NG': 'Nigeria',
    'KE': 'Kenya',
    'PK': 'Pakistan',
    'BD': 'Bangladesh',
    'LK': 'Sri Lanka',
    'NP': 'Nepal',
    'KZ': 'Kazakhstan',
    'UZ': 'Uzbekistan',
    'IR': 'Iran',
    'IQ': 'Iraq',
    'JO': 'Jordan',
    'LB': 'Lebanon',
    'MA': 'Morocco',
    'DZ': 'Algeria',
    'TN': 'Tunisia',
    'CL': 'Chile',
    'CO': 'Colombia',
    'PE': 'Peru',
    'VE': 'Venezuela',
    'EC': 'Ecuador',
    'UY': 'Uruguay',
    'PY': 'Paraguay',
    'BO': 'Bolivia',
    'CR': 'Costa Rica',
    'PA': 'Panama',
    'DO': 'Dominican Republic',
    'GT': 'Guatemala',
    'CU': 'Cuba',
    'PR': 'Puerto Rico',
    'KH': 'Cambodia',
    'LA': 'Laos',
    'MM': 'Myanmar',
    'TZ': 'Tanzania',
    'ET': 'Ethiopia',
    'AZ': 'Azerbaijan',
    'GE': 'Georgia',
    'AM': 'Armenia',
    'BY': 'Belarus',
    'BA': 'Bosnia and Herzegovina',
    'EE': 'Estonia',
    'LT': 'Lithuania',
    'LV': 'Latvia',
    'MK': 'North Macedonia',
    'MN': 'Mongolia',
    'SI': 'Slovenia',
    'CY': 'Cyprus',
    'IS': 'Iceland',
    'MT': 'Malta',
    'SD': 'Sudan',
    'SO': 'Somalia',
  };

  /// 语言代码的可读名称（尽量用本地写法，取不到就显示原始标签）。
  static String displayName(String localeId, String raw) {
    const known = <String, String>{
      'zh': 'Chinese',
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
      'yue': 'Cantonese',
      'wuu': 'Shanghainese',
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
