/// 语言匹配的单元测试。
///
/// 目的：锁死"绝不按候选列表顺序选语言"这条底线。
/// 两条识别路径（SpeechAnalyzer / SFSpeechRecognizer）共用同一个
/// `matchLocale()`，所以这一套测试同时覆盖两条路径的语言选择逻辑。
///
/// 背景：以前两处都有 `return supported.first`，导致中文手机上
/// 被配成日语（js-JP 恰好在列表第一个）→ 引擎按日语解码中文 → 零文字。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:memory_voice/features/recorder/speech_analyzer_transcriber.dart';

/// 苹果真实返回列表的一种典型排布：日语、英语排在中文前面。
/// 所有测试默认都用它，任何测试若"按顺序选"就会立刻选到 ja-JP 并失败。
const _realistic = <String>[
  'ja-JP',
  'en-US',
  'en-GB',
  'zh-Hans-CN',
  'zh-Hant-TW',
  'zh-Hant-HK',
  'ko-KR',
  'fr-FR',
  'de-DE',
];

void main() {
  group('五组指定语言（真实候选列表）', () {
    test('zh_CN → zh-Hans-CN（简体，不被前面的 ja-JP 抢走）', () {
      final r = matchLocale(systemLocale: 'zh_CN', supported: _realistic);
      expect(r.ok, isTrue);
      expect(r.locale, 'zh-Hans-CN');
      expect(r.score, 100);
    });

    test('zh_TW → zh-Hant-TW（繁体，不被简体抢走）', () {
      final r = matchLocale(systemLocale: 'zh_TW', supported: _realistic);
      expect(r.ok, isTrue);
      expect(r.locale, 'zh-Hant-TW');
      expect(r.score, 100);
    });

    test('zh_HK → zh-Hant-HK（港繁，不是 TW 也不是简体）', () {
      final r = matchLocale(systemLocale: 'zh_HK', supported: _realistic);
      expect(r.ok, isTrue);
      expect(r.locale, 'zh-Hant-HK');
      expect(r.score, 100);
    });

    test('en_US → en-US', () {
      final r = matchLocale(systemLocale: 'en_US', supported: _realistic);
      expect(r.ok, isTrue);
      expect(r.locale, 'en-US');
      // 英文两端都不带脚本代码，因此是"语言+地区一致"档（90），
      // 拿不到"语言+脚本+地区全等"的 100 —— 这是分档设计的正常结果。
      expect(r.score, 90);
    });

    test('ja_JP → ja-JP（日文系统才选日文）', () {
      final r = matchLocale(systemLocale: 'ja_JP', supported: _realistic);
      expect(r.ok, isTrue);
      expect(r.locale, 'ja-JP');
      // 日文同样不带脚本代码 → "语言+地区一致"档（90）
      expect(r.score, 90);
    });
  });

  group('候选列表顺序变化不影响结果', () {
    const systems = <String, String>{
      'zh_CN': 'zh-Hans-CN',
      'zh_TW': 'zh-Hant-TW',
      'zh_HK': 'zh-Hant-HK',
      'en_US': 'en-US',
      'ja_JP': 'ja-JP',
    };

    systems.forEach((sys, expected) {
      test('$sys：正序', () {
        expect(matchLocale(systemLocale: sys, supported: _realistic).locale,
            expected);
      });

      test('$sys：倒序', () {
        final reversed = _realistic.reversed.toList();
        expect(matchLocale(systemLocale: sys, supported: reversed).locale,
            expected);
      });

      test('$sys：目标项被排到最后一位', () {
        final target = expected;
        final rotated = _realistic.where((e) => e != target).toList()
          ..add(target);
        expect(matchLocale(systemLocale: sys, supported: rotated).locale,
            expected);
      });

      test('$sys：目标项被排到第一位', () {
        final target = expected;
        final rotated = [target, ..._realistic.where((e) => e != target)];
        expect(matchLocale(systemLocale: sys, supported: rotated).locale,
            expected);
      });
    });
  });

  group('简繁体冲突必须排除而不是凑合', () {
    test('简体系统 + 只有繁体候选 → 报错', () {
      final r = matchLocale(
        systemLocale: 'zh_CN',
        supported: ['zh-Hant-TW', 'zh-Hant-HK'],
      );
      expect(r.ok, isFalse);
      expect(r.reason, contains('没有任何语言一致的候选项'));
    });

    test('繁体系统 + 只有简体候选 → 报错', () {
      final r = matchLocale(
        systemLocale: 'zh_TW',
        supported: ['zh-Hans-CN', 'zh-Hans-SG'],
      );
      expect(r.ok, isFalse);
    });

    test('简体系统 + 简繁都有 → 只选简体', () {
      final r = matchLocale(
        systemLocale: 'zh_CN',
        supported: ['zh-Hant-TW', 'zh-Hans-HK', 'zh-Hant-HK'],
      );
      expect(r.locale, 'zh-Hans-HK');
    });

    test('繁体系统 + 简繁都有 → 只选繁体', () {
      final r = matchLocale(
        systemLocale: 'zh_TW',
        supported: ['zh-Hans-CN', 'zh-Hant-HK', 'zh-Hans-SG'],
      );
      expect(r.locale, 'zh-Hant-HK');
    });

    test('地区不同也要保持脚本：zh_CN 在无 CN 候选时选简体而非繁体', () {
      final r = matchLocale(
        systemLocale: 'zh_CN',
        supported: ['zh-Hant-TW', 'zh-Hans-SG'],
      );
      expect(r.locale, 'zh-Hans-SG');
      expect(r.score, 80);
    });
  });

  group('候选缺失', () {
    test('空列表 → 报错', () {
      final r = matchLocale(systemLocale: 'zh_CN', supported: const []);
      expect(r.ok, isFalse);
      expect(r.reason, contains('没有返回任何可用识别语言'));
    });

    test('系统语言在支持列表里完全没有 → 报错并列出支持项', () {
      final r = matchLocale(
        systemLocale: 'th_TH',
        supported: ['ja-JP', 'en-US'],
      );
      expect(r.ok, isFalse);
      expect(r.reason, contains('没有任何语言一致的候选项'));
      expect(r.reason, contains('en-US'));
    });

    test('系统语言为空 → 报错', () {
      final r = matchLocale(systemLocale: '', supported: _realistic);
      expect(r.ok, isFalse);
      expect(r.reason, contains('系统语言为空'));
    });
  });

  group('候选重复', () {
    test('列表里有重复项 → 报错，不猜', () {
      final r = matchLocale(
        systemLocale: 'zh_CN',
        supported: ['zh-Hans-CN', 'zh-Hans-CN', 'en-US'],
      );
      expect(r.ok, isFalse);
      expect(r.reason, contains('重复'));
    });
  });

  group('多个候选同分 → 必须报错', () {
    test('系统只有语言没有地区，两个繁体候选同分 → 报错', () {
      // 系统 zh 无地区：两个 Hant 候选都只能拿"语言+脚本一致"的 80 分
      final r = matchLocale(
        systemLocale: 'zh',
        supported: ['zh-Hant-TW', 'zh-Hant-HK'],
      );
      expect(r.ok, isFalse);
      expect(r.reason, contains('无法可靠判断'));
      expect(r.reason, contains('zh-Hant-TW'));
      expect(r.reason, contains('zh-Hant-HK'));
    });

    test('系统只有语言没有地区，两个简体候选同分 → 报错', () {
      final r = matchLocale(
        systemLocale: 'zh',
        supported: ['zh-Hans-CN', 'zh-Hans-SG'],
      );
      expect(r.ok, isFalse);
      expect(r.reason, contains('无法可靠判断'));
    });

    test('系统只有语言没有地区，两个英文候选同分 → 报错', () {
      final r = matchLocale(
        systemLocale: 'en',
        supported: ['en-US', 'en-GB'],
      );
      expect(r.ok, isFalse);
      expect(r.reason, contains('无法可靠判断'));
    });

    test('同分但系统带地区可区分时 → 正常选出，不报错', () {
      final r = matchLocale(
        systemLocale: 'zh_TW',
        supported: ['zh-Hant-TW', 'zh-Hant-HK'],
      );
      expect(r.ok, isTrue);
      expect(r.locale, 'zh-Hant-TW');
    });
  });

  group('地区推断脚本（应用侧规则）', () {
    test('zh_MO → 推断为繁体', () {
      final r = matchLocale(
        systemLocale: 'zh_MO',
        supported: ['zh-Hans-CN', 'zh-Hant-HK'],
      );
      expect(r.locale, 'zh-Hant-HK');
    });

    test('zh_SG → 推断为简体', () {
      final r = matchLocale(
        systemLocale: 'zh_SG',
        supported: ['zh-Hant-TW', 'zh-Hans-SG'],
      );
      expect(r.locale, 'zh-Hans-SG');
    });

    test('zh 无地区 → 不做脚本推断，简繁同分时报错', () {
      final r = matchLocale(
        systemLocale: 'zh',
        supported: ['zh-Hans-CN', 'zh-Hant-TW'],
      );
      expect(r.ok, isFalse);
    });

    test('LocaleParts.inferredScript 明确标注为应用侧规则', () {
      expect(LocaleParts.parse('zh_TW').inferredScript, 'Hant');
      expect(LocaleParts.parse('zh_HK').inferredScript, 'Hant');
      expect(LocaleParts.parse('zh_CN').inferredScript, 'Hans');
      expect(LocaleParts.parse('zh-Hans-TW').inferredScript, 'Hans',
          reason: '标签自带脚本时以标签为准，不被地区覆盖');
      expect(LocaleParts.parse('en_US').inferredScript, isNull,
          reason: '非中文不做脚本推断');
    });
  });

  group('LocaleParts 解析', () {
    test('两段式 zh_CN', () {
      final p = LocaleParts.parse('zh_CN');
      expect(p.language, 'zh');
      expect(p.script, isNull);
      expect(p.region, 'CN');
    });

    test('三段式 zh-Hans-CN', () {
      final p = LocaleParts.parse('zh-Hans-CN');
      expect(p.language, 'zh');
      expect(p.script, 'Hans');
      expect(p.region, 'CN');
    });

    test('脚本大小写归一', () {
      expect(LocaleParts.parse('zh-hans-cn').script, 'Hans');
      expect(LocaleParts.parse('zh-HANT-tw').script, 'Hant');
    });

    test('只有语言', () {
      final p = LocaleParts.parse('ja');
      expect(p.language, 'ja');
      expect(p.script, isNull);
      expect(p.region, isNull);
    });

    test('空字符串', () {
      expect(LocaleParts.parse('  ').isEmpty, isTrue);
    });
  });

  group('不得按列表顺序选语言（回归底线）', () {
    test('中文系统：无论 ja-JP 排在哪，都不会选到日语', () {
      for (final list in [
        ['ja-JP', 'zh-Hans-CN'],
        ['zh-Hans-CN', 'ja-JP'],
        ['en-US', 'ja-JP', 'zh-Hans-CN'],
      ]) {
        final r = matchLocale(systemLocale: 'zh_CN', supported: list);
        expect(r.locale, 'zh-Hans-CN', reason: '列表=$list');
      }
    });

    test('完全无中文候选时绝不返回日语，而是报错', () {
      final r = matchLocale(
        systemLocale: 'zh_CN',
        supported: ['ja-JP', 'en-US', 'ko-KR'],
      );
      expect(r.ok, isFalse, reason: '旧代码会返回 ja-JP');
      expect(r.locale, isNull);
    });
  });
}
