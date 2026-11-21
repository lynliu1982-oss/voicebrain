/// 识别语言偏好：跟系统 / 中文 / English。
///
/// 为什么需要：识别语言原来是直接拿 `Platform.localeName` 去匹配，
/// 系统语言改成英文后（尤其地区还在中国，读到 `en_CN`）会匹配失败，
/// 转写静默不工作。这里让用户能显式固定识别语言，不再依赖系统语言。
library;

import 'package:shared_preferences/shared_preferences.dart';

enum SpeechLocaleMode {
  /// 跟系统（默认）：用 `Platform.localeName` 匹配。
  system,

  /// 固定中文（zh_CN）。
  chinese,

  /// 固定英文（en_US）。
  english,
}

extension SpeechLocaleModeX on SpeechLocaleMode {
  String get label => switch (this) {
        SpeechLocaleMode.system => '跟系统 / System',
        SpeechLocaleMode.chinese => '中文 / Chinese',
        SpeechLocaleMode.english => 'English',
      };

  /// 固定语言时用的标签；跟系统返回 null。
  String? get localeId => switch (this) {
        SpeechLocaleMode.system => null,
        SpeechLocaleMode.chinese => 'zh_CN',
        SpeechLocaleMode.english => 'en_US',
      };

  static SpeechLocaleMode fromStorage(String? raw) {
    for (final m in SpeechLocaleMode.values) {
      if (m.name == raw) return m;
    }
    return SpeechLocaleMode.system;
  }
}

class SpeechLocaleStore {
  SpeechLocaleStore._();

  static const _key = 'speech_locale_mode';

  /// 最近一次读到的值。录音开始时直接用，避免每次都读磁盘。
  static SpeechLocaleMode current = SpeechLocaleMode.system;

  static Future<SpeechLocaleMode> load() async {
    final p = await SharedPreferences.getInstance();
    current = SpeechLocaleModeX.fromStorage(p.getString(_key));
    return current;
  }

  static Future<void> save(SpeechLocaleMode mode) async {
    current = mode;
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, mode.name);
  }

  /// 匹配语言时该用的输入值：固定语言优先，否则交给调用方（系统语言）。
  static String? forcedLocaleId() => current.localeId;
}
