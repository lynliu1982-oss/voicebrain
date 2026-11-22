/// 苹果原生 SpeechAnalyzer 的 Flutter 侧通道。
///
/// 需求：**录音与转写同步进行** —— 用户边说边看到文字，
/// 而不是录完之后再统一转一遍。
///
/// 为什么不走老路：
/// - `SFSpeechRecognizer` 只能录完再喂文件，长录音必须切片拼接 → 漏字；
/// - whisper 也一样，是「录完 → 转」的两段式；
/// - `SpeechAnalyzer`（iOS 26 起）本身就是流式的，音频边进来边出字。
///
/// 原生实现见 `ios/Runner/SpeechAnalyzerBridge.swift`。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'reservation_policy.dart';
import 'speech_locale.dart';
import 'transcriber_engine.dart';

/// 一次转写会话里，引擎实时吐出来的文字。
class LiveTranscript {
  const LiveTranscript({required this.finalized, required this.volatileText});

  /// 已经定稿的部分（不会变了）
  final String finalized;

  /// 还在变的最后一句（引擎会反复修正）
  final String volatileText;

  /// 界面上显示的完整文字
  String get display => '$finalized$volatileText';
}

// ═══════════════════════════════════════════════════════════════════
// 语言匹配（纯函数，两条识别路径共用）
// ═══════════════════════════════════════════════════════════════════

/// 语言标签的三段拆解：语言 / 脚本（简繁拉丁等）/ 地区。
///
/// 为什么必须拆：苹果给的标签是三段式 `zh-Hans-CN`，
/// 系统给的是两段式 `zh_CN`。**直接比较字符串永远不相等**，
/// 这就是之前中文手机匹配失败、退化成「列表第一个」（挑中日语）的根因。
class LocaleParts {
  const LocaleParts({required this.language, this.script, this.region});

  /// 语言主代码，如 zh / en / ja
  final String language;

  /// 脚本代码，如 Hans（简体）/ Hant（繁体）/ Latn。
  /// 系统标签常常不带这一段 → null。
  final String? script;

  /// 地区代码，如 CN / TW / HK / US
  final String? region;

  /// 解析一个语言标签，兼容 `zh_CN`、`zh-Hans-CN`、`en_US` 等写法。
  factory LocaleParts.parse(String tag) {
    final cleaned = tag.trim().replaceAll('_', '-');
    final segs = cleaned.split('-').where((s) => s.isNotEmpty).toList();
    if (segs.isEmpty) {
      return const LocaleParts(language: '');
    }

    final language = segs.first.toLowerCase();
    String? script;
    String? region;

    for (final raw in segs.skip(1)) {
      // 脚本代码：4 个字母（Hans / Hant / Latn）
      if (raw.length == 4 && RegExp(r'^[A-Za-z]{4}$').hasMatch(raw)) {
        script ??= _normalizeScript(raw);
        continue;
      }
      // 地区代码：2 字母（CN / TW）或 3 位数字（419）
      if (RegExp(r'^[A-Za-z]{2}$').hasMatch(raw) ||
          RegExp(r'^[0-9]{3}$').hasMatch(raw)) {
        region ??= raw.toUpperCase();
      }
    }

    return LocaleParts(language: language, script: script, region: region);
  }

  static String _normalizeScript(String s) {
    final lower = s.toLowerCase();
    if (lower == 'hans') return 'Hans';
    if (lower == 'hant') return 'Hant';
    return s[0].toUpperCase() + lower.substring(1);
  }

  /// **应用侧规则（不是苹果 API 的行为）**：
  /// 当语言标签只给了地区、没给脚本时，用地区推断简繁。
  ///
  /// 依据是中文书写习惯：TW/HK/MO 用繁体，CN/SG/MY 用简体。
  /// 这条规则由本应用自己定义，**不代表苹果接口会这样推断**；
  /// 之所以需要它，是因为 `Platform.localeName` 只给两段式、不带脚本。
  String? get inferredScript {
    if (script != null) return script;
    if (language != 'zh') return null;
    switch (region) {
      case 'TW':
      case 'HK':
      case 'MO':
        return 'Hant';
      case 'CN':
      case 'SG':
      case 'MY':
        return 'Hans';
      default:
        return null;
    }
  }

  bool get isEmpty => language.isEmpty;
}

/// 每种语言的「主地区」——并列无法区分时的兜底依据。
///
/// 为什么需要：系统语言英文但地区仍是中国时，`Platform.localeName` 给出
/// `en_CN`；`CN` 不在任何英文候选里，于是 en_US / en_GB / en_AU … 9 个候选
/// 全部只得"仅语言一致"的 40 分并列，按“不许猜”的规则直接失败 —— 转写就
/// 静默不工作了。并列时退回该语言的通行地区（en→US、zh→CN）是确定性规则，
/// 不是按列表顺序瞎挑。
String? primaryRegion(String language) => switch (language) {
      'en' => 'US',
      'zh' => 'CN',
      'ja' => 'JP',
      'ko' => 'KR',
      'fr' => 'FR',
      'de' => 'DE',
      'es' => 'ES',
      'pt' => 'BR',
      'ru' => 'RU',
      'it' => 'IT',
      'ar' => 'SA',
      'hi' => 'IN',
      'th' => 'TH',
      'vi' => 'VN',
      'id' => 'ID',
      'ms' => 'MY',
      'nl' => 'NL',
      'tr' => 'TR',
      'pl' => 'PL',
      'sv' => 'SE',
      'da' => 'DK',
      'fi' => 'FI',
      'cs' => 'CZ',
      'el' => 'GR',
      'he' => 'IL',
      'uk' => 'UA',
      'ro' => 'RO',
      'hu' => 'HU',
      _ => null,
    };

/// 一次匹配的结果。失败时 [locale] 为 null，[reason] 说明为什么。
class LocaleMatch {
  const LocaleMatch._(this.locale, this.score, this.reason);

  const LocaleMatch.matched(String locale, int score, String reason)
      : this._(locale, score, reason);

  const LocaleMatch.failed(String reason) : this._(null, 0, reason);

  /// 选中的语言标签；失败为 null
  final String? locale;

  /// 命中分数，越高越贴合
  final int score;

  /// 人类可读的说明（写进诊断，方便定位）
  final String reason;

  bool get ok => locale != null;
}

/// 从苹果支持的语言列表里，挑出与系统语言最贴合的一个。
///
/// ## 规则（按优先级）
/// 1. **语言必须一致**。语言不同直接排除，永不入选。
/// 2. **脚本（简/繁）优先于地区**。系统是简体就绝不选繁体，反之亦然。
/// 3. **地区作为进一步参考**。脚本相同、地区不同的候选，按地区是否一致加分。
/// 4. **绝不按候选列表顺序决定结果**。最高分并列且无法区分时，报错。
///
/// 返回的 [LocaleMatch] 里带具体命中的候选原文（保持苹果的原始写法）。
LocaleMatch matchLocale({
  required String systemLocale,
  required List<String> supported,
}) {
  if (supported.isEmpty) {
    return const LocaleMatch.failed('苹果没有返回任何可用识别语言');
  }
  if (supported.toSet().length != supported.length) {
    // 重复候选会让"并列"判断失真，先明确拒绝，不猜
    return const LocaleMatch.failed('候选语言列表里有重复项，无法可靠判断');
  }

  final sys = LocaleParts.parse(systemLocale);
  if (sys.isEmpty) {
    return LocaleMatch.failed('系统语言为空（原始值：$systemLocale）');
  }

  // 系统的脚本：标签自带就用，没带则按应用侧地区规则推断
  final sysScript = sys.inferredScript;

  // 打分：每项记录分数与候选原文
  final scored = <({String raw, int score, String why})>[];

  for (final raw in supported) {
    final cand = LocaleParts.parse(raw);

    // ── 规则 1：语言必须一致 ──
    if (cand.language != sys.language) continue;

    final candScript = cand.inferredScript;
    final sameRegion = sys.region != null && cand.region == sys.region;

    // ── 规则 2：脚本优先。脚本明确冲突 → 直接排除 ──
    if (sysScript != null && candScript != null && sysScript != candScript) {
      continue;
    }

    int score;
    String why;
    if (candScript != null && cand.script != null && sysScript == candScript) {
      // 双方都明确写了脚本且一致
      if (sameRegion) {
        score = 100;
        why = '语言+脚本+地区全等';
      } else {
        score = 80;
        why = '语言+脚本一致，地区不同';
      }
    } else if (candScript == null && sysScript == null) {
      // 双方都没法判断脚本（如 en_US）
      if (sameRegion) {
        score = 90;
        why = '语言+地区一致（均无脚本）';
      } else {
        score = 40;
        why = '仅语言一致';
      }
    } else if (candScript != null && sysScript == candScript) {
      // 候选有脚本，系统靠推断得出同一脚本
      score = sameRegion ? 90 : 70;
      why = sameRegion ? '语言+推断脚本+地区一致' : '语言+推断脚本一致，地区不同';
    } else {
      // 系统有脚本，候选没写脚本 → 只能按地区反推是否吻合
      if (sameRegion) {
        score = 60;
        why = '语言一致且地区一致（候选未标脚本）';
      } else {
        score = 30;
        why = '仅语言一致（候选未标脚本）';
      }
    }

    scored.add((raw: raw, score: score, why: why));
  }

  if (scored.isEmpty) {
    return LocaleMatch.failed(
      '系统语言 ${sys.language}'
      '${sysScript != null ? "/$sysScript" : ""}'
      ' 在苹果支持列表里没有任何语言一致的候选项。'
      '支持列表：${supported.join(", ")}',
    );
  }

  // 取最高分
  scored.sort((a, b) => b.score.compareTo(a.score));
  final top = scored.first;
  final ties = scored.where((s) => s.score == top.score).toList();

  // ── 规则 4：并列时先用语言主地区兜底，仍无法区分才报错 ──
  if (ties.length > 1) {
    final primary = primaryRegion(sys.language);
    if (primary != null) {
      final narrowed = ties
          .where((t) => LocaleParts.parse(t.raw).region == primary)
          .toList();
      if (narrowed.length == 1) {
        return LocaleMatch.matched(
          narrowed.first.raw,
          narrowed.first.score,
          '${narrowed.first.why}；并列 ${ties.length} 项，按语言主地区 $primary 兜底',
        );
      }
    }
    return LocaleMatch.failed(
      '有 ${ties.length} 个候选同样贴合（${ties.map((t) => t.raw).join(", ")}），'
      '无法可靠判断该用哪个，因此不猜。',
    );
  }

  return LocaleMatch.matched(top.raw, top.score, top.why);
}

/// 实时转写桥。
class SpeechAnalyzerBridge {
  SpeechAnalyzerBridge();

  static const _channel = MethodChannel('voicebrain/speech_analyzer');
  static const _events = EventChannel('voicebrain/speech_analyzer/text');
  static const _assetEvents = EventChannel('voicebrain/speech_analyzer/assets');

  /// 语言资源（离线识别包）准备进度流。
  ///
  /// 事件形如 {phase: checking|downloading|ready|failed, fraction: 0~1}
  Stream<Map<String, dynamic>> assetProgressStream() {
    if (!Platform.isIOS) return const Stream.empty();
    return _assetEvents.receiveBroadcastStream().map((e) {
      if (e is Map) return e.map((k, v) => MapEntry('$k', v));
      return <String, dynamic>{};
    });
  }

  /// 【只读】这个语言包装了没有。不触发下载。
  Future<bool> assetInstalled(String localeId) async {
    if (!Platform.isIOS) return true;
    try {
      final map =
          await _channel.invokeMapMethod<String, dynamic>('assetStatus',
              {'locale': localeId});
      return (map?['installed'] as bool?) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 确保语言资源就绪：已装直接返回，没装才下载（全局只有一个下载任务）。
  Future<bool> prepareAssets(String localeId) async {
    if (!Platform.isIOS) return true;
    try {
      final r = await _channel
          .invokeMethod<String>('prepareAssets', {'locale': localeId});
      return r == 'ready';
    } catch (_) {
      return false;
    }
  }

  StreamSubscription<dynamic>? _sub;
  final _controller = StreamController<LiveTranscript>.broadcast();

  /// 实时文字流（录音过程中持续推送）
  Stream<LiveTranscript> get textStream => _controller.stream;

  /// 最近一次的错误（界面用来提示）
  String? lastError;

  /// 本机是否支持（iOS 26 及以上）
  Future<bool> isSupported() async {
    if (!Platform.isIOS) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('isSupported');
      return ok ?? false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 支持哪些语言（一般中英文都自带）
  Future<List<String>> locales() async {
    try {
      final list = await _channel.invokeListMethod<String>('locales');
      return list ?? const [];
    } catch (_) {
      return const [];
    }
  }

  /// 请求语音识别权限。第一次录音前要调。
  Future<bool> requestPermission() async {
    try {
      final ok = await _channel.invokeMethod<bool>('requestPermission');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 选语言：交给共用的纯函数 [matchLocale]，匹配不上就报错，绝不瞎配。
  ///
  /// 历史教训：这里以前最后一步是 `return supported.first`，
  /// 结果中文手机上挑成了 ja_JP（苹果列表第一个），
  /// 用户说中文、引擎按日语解码 → 全程零文字。
  ///
  /// 现在不再有任何按列表顺序兜底的写法，规则全部集中在 [matchLocale]：
  /// 语言必须一致 → 脚本（简繁）优先 → 地区参考 → 无法判断就报错。
  ///
  /// 关于输入源：这里用 `Platform.localeName`（同步、本地、两段式、不带脚本）。
  /// 没有改用 `Locale.preferredLanguages` 的原因：
  /// 它只能经原生通道异步取回，iOS 26 以下的兜底实现拿不到，
  /// 用它做匹配输入会让结果依赖一次远程往返；且其首项通常等于
  /// `Locale.current`，而后者已纳入诊断（「查看语言诊断」可见）。
  /// 待诊断值确认后再评估是否切换。
  Future<String> pickLocale() async {
    final supported = await locales();
    final forced = SpeechLocaleStore.forcedLocaleId();
    final result = matchLocale(
      systemLocale: forced ?? Platform.localeName,
      supported: supported,
    );
    if (!result.ok) {
      throw TranscriberException(
        TranscribeFailure.unsupportedLocale,
        detail: result.reason,
        retryable: false,
      );
    }
    return result.locale!;
  }

  /// 【诊断专用·只读】取回资源生命周期时间线。
  ///
  /// 每个阶段一帧：A申请前 / B申请后 / C停止后立即 / D停止后10秒，
  /// 并算出每帧相对上一帧的新增与消失语言。
  Future<List<String>> reservationTimeline() async {
    try {
      final list = await _channel.invokeListMethod<String>('reservationTimeline');
      if (list == null || list.isEmpty) {
        return ['（时间线为空，请先录音一次）'];
      }
      return list;
    } catch (e) {
      return ['读取时间线失败：$e'];
    }
  }

  /// 【诊断专用】清空时间线，便于做新一轮实验。不碰预留本身。
  Future<void> clearReservationTimeline() async {
    try {
      await _channel.invokeMethod<void>('clearReservationTimeline');
    } catch (_) {}
  }

  /// 【诊断专用·只读】查询苹果当前"已预留"的语言名额与真实上限。
  ///
  /// 严格只读：不调用 reserve() / release()，不触发下载安装，
  /// 不改动录音流程。返回可直接显示的文字行。
  ///
  /// 概念区分（不可混为一谈）：
  /// - **已预留**：占掉配额的语言名额（本方法查询对象）
  /// - **已安装**：语言包文件是否已下载到本机（本方法不涉及）
  Future<List<String>> reservedLocaleReport() async {
    final lines = <String>[];
    lines.add('【已预留语言名额】查询时间 ${DateTime.now().toIso8601String()}');
    try {
      final map =
          await _channel.invokeMapMethod<String, dynamic>('reservedLocales');
      if (map == null) {
        lines.add('原生没有返回数据');
        return lines;
      }
      lines.add('查询时间（原生）= ${map['queriedAt']}');
      lines.add('配额上限 maximumReservedLocales = ${map['maxReserved']}');
      lines.add('已预留数量 = ${map['reservedCount']}');
      lines.add('剩余可申请 = ${map['remaining']}');
      final detail = map['reservedDetail'];
      if (detail is List && detail.isNotEmpty) {
        lines.add('已预留语言明细：');
        for (var i = 0; i < detail.length; i++) {
          lines.add('  ${i + 1}. ${detail[i]}');
        }
      } else {
        lines.add('已预留语言明细：空');
      }
    } catch (e) {
      lines.add('查询已预留语言失败：$e');
    }
    return lines;
  }

  /// 【诊断专用·只读】取回每次申请语言资源前后的预留快照。
  ///
  /// 用来观察"重复申请同一个语言是否真的多占名额"。
  Future<List<String>> localeAuditReport() async {
    final lines = <String>[];
    lines.add('【每次申请的预留快照】');
    try {
      final list = await _channel.invokeListMethod<String>('localeAuditLog');
      if (list == null || list.isEmpty) {
        lines.add('暂无记录（本次启动后还没有申请过语言）');
      } else {
        for (var i = 0; i < list.length; i++) {
          lines.add('${i + 1}. ${list[i]}');
        }
      }
    } catch (e) {
      lines.add('读取申请快照失败：$e');
    }
    return lines;
  }

  /// 【A 方案】归还本功能占用的语言资源预留。
  ///
  /// 页面退出 / 对象销毁时必须调用：否则原生侧会话与预留名额会一直挂着，
  /// 录够次数就把 5 个名额占满，之后识别永远起不来。
  ///
  /// 只归还「本功能登记过、且已经没有任务在用」的，不会误放别人的资源。
  Future<void> releaseNow() async {
    try {
      await _channel.invokeMethod<void>('releaseNow');
    } catch (e) {
      debugPrint('[ASR] 释放语音资源失败：$e');
    }
  }

  /// 【A 方案·只读】当前预留 / 占用 / 待释放清单，并按规则算出每条该放还是该留。
  ///
  /// 用来在真机上核对：连续录音后名额有没有持续增长、每次结束后状态对不对。
  Future<List<String>> reservationStateReport() async {
    final lines = <String>['【资源占用状态】'];
    try {
      final map =
          await _channel.invokeMapMethod<String, dynamic>('reservationState');
      if (map == null) {
        lines.add('原生没有返回数据');
        return lines;
      }

      lines.add('查询时间 = ${map['queriedAt']}');
      lines.add('配额上限 = ${map['maxReserved']}');
      lines.add('已预留数量 = ${map['reservedCount']}');

      final reservedIds =
          (map['reservedIds'] as List?)?.cast<String>() ?? const <String>[];
      lines.add('已预留语言 = ${reservedIds.isEmpty ? "空" : reservedIds.join(", ")}');

      // 原生回报的占用计数，形如 "zh_cn=1"
      final rawInUse = (map['inUse'] as List?)?.cast<String>() ?? const <String>[];
      final inUse = <String, int>{};
      for (final entry in rawInUse) {
        final parts = entry.split('=');
        if (parts.length == 2) {
          inUse[parts[0]] = int.tryParse(parts[1]) ?? 0;
        }
      }
      lines.add('正在使用的语言 = ${rawInUse.isEmpty ? "无" : rawInUse.join(", ")}');

      final ledger =
          ((map['ledger'] as List?)?.cast<String>() ?? const <String>[]).toSet();
      lines.add('本功能待释放清单 = ${ledger.isEmpty ? "空" : ledger.join(", ")}');

      // 用同一套规则推演一遍，和原生实际行为对照
      final plan = ReservationPolicy.plan(
        reservedIds: reservedIds,
        inUse: inUse,
        ledger: ledger,
      );
      lines.add('按规则推演：');
      if (plan.isEmpty) {
        lines.add('  （当前没有任何预留）');
      }
      for (final item in plan) {
        final tag = item.shouldRelease ? '应释放' : '应保留';
        lines.add('  $tag ${item.locale} —— ${item.reason}');
      }
    } catch (e) {
      lines.add('查询资源状态失败：$e');
    }
    return lines;
  }

  /// 【A 方案·只读】资源生命周期日志（原生侧持久化，重启后仍可查）。
  Future<List<String>> reservationLogReport() async {
    final lines = <String>['【资源日志（最近 300 条）】'];
    try {
      final list = await _channel.invokeListMethod<String>('reservationLog');
      if (list == null || list.isEmpty) {
        lines.add('暂无记录（本机还没走过申请/释放流程）');
        return lines;
      }
      // 只显示最后 40 条，避免界面被刷屏；完整记录仍在设备本地
      final tail = list.length > 40 ? list.sublist(list.length - 40) : list;
      if (list.length > 40) {
        lines.add('（共 ${list.length} 条，下面只显示最近 40 条）');
      }
      lines.addAll(tail);
    } catch (e) {
      lines.add('读取资源日志失败：$e');
    }
    return lines;
  }

  /// 诊断用：把系统语言和苹果给的语言列表原样拿出来。
  Future<String> describeLocales() async {
    try {
      final supported = await locales();
      final sys = Platform.localeName;
      return '系统语言=$sys；苹果支持=${supported.join(", ")}';
    } catch (e) {
      return '读取语言列表失败：$e';
    }
  }

  /// 【诊断专用·只读】把五组真实数据原样取出来，不做任何匹配。
  ///
  /// 目的：在改任何匹配逻辑之前，先把「系统到底报了什么」记录成事实。
  /// 这个方法**不参与**录音流程的任何判断，只被界面显示。
  Future<List<String>> localeDebug({String? appDeclaredLocales}) async {
    final lines = <String>[];

    // ① Flutter/Dart 侧看到的系统语言（原始值，不做任何转换）
    final raw = Platform.localeName;
    // 内部自检：按现在的写法会变成什么，用来证明"完全相等"为什么必然失败
    final normalized = raw.replaceAll('_', '-').toLowerCase();
    lines.add('① Platform.localeName 原始值 = $raw');
    lines.add('   转小写+下划线换横线后 = $normalized');
    lines.add('   语言部分 = ${normalized.split('-').first}');

    // ②③ iOS 原生侧的真实值
    try {
      final map =
          await _channel.invokeMapMethod<String, dynamic>('localeDebug');
      if (map == null) {
        lines.add('② iOS 原生没有返回数据');
      } else {
        lines.add('② Locale.current.identifier = ${map['current']}');
        lines.add('   三段拆解 = ${map['currentParts']}');
        final pref = map['preferred'];
        if (pref is List && pref.isNotEmpty) {
          lines.add('③ Locale.preferredLanguages 完整列表（${pref.length} 项）：');
          for (var i = 0; i < pref.length; i++) {
            lines.add('   ${i + 1}. ${pref[i]}');
          }
        } else {
          lines.add('③ Locale.preferredLanguages = 空');
        }
        lines.add('   苹果识别支持总数 = ${map['supportedCount']}');
        final same = map['sameLangCandidates'];
        if (same is List) {
          lines.add('   系统语种下苹果支持的同语种（${same.length} 项）：');
          for (final s in same) {
            lines.add('     · $s');
          }
        }
      }
    } catch (e) {
      lines.add('②③ 读取 iOS 原生语言失败：$e');
    }

    // ④ APP 自己声明支持的语言：由调用方传入，这里不臆测
    lines.add('④ APP 声明支持的语言 = ${appDeclaredLocales ?? "未提供"}');

    // ⑤ 现有匹配过程逐步复现 —— 只读，不改变 pickLocale 的行为
    try {
      final supported = await locales();
      lines.add('⑤ 现有匹配过程（苹果返回 ${supported.length} 个语言）：');
      String? step1;
      for (final s in supported) {
        if (s.toLowerCase() == normalized) {
          step1 = s;
          break;
        }
      }
      lines.add('   第①步 完全相等 → ${step1 ?? "无命中"}');
      if (step1 == null) {
        final sysLang = normalized.split('-').first;
        final sameLang = supported
            .where((s) =>
                s.toLowerCase().startsWith('$sysLang-') ||
                s.toLowerCase() == sysLang)
            .toList();
        lines.add('   第②步 同语言前缀 → ${sameLang.length} 项：'
            '${sameLang.join(" | ")}');
        if (sameLang.isNotEmpty) {
          lines.add('   ⚠ 现有代码会直接取第一项：${sameLang.first}');
          lines.add('     （不比较简繁/地区，只因为它在列表里靠前）');
        } else {
          lines.add('   第②步也失败 → 现有代码会抛「不支持该语言」');
        }
      }
    } catch (e) {
      lines.add('⑤ 复现匹配过程失败：$e');
    }

    return lines;
  }

  /// 开始录音 + 开始转写（同一个动作）。
  ///
  /// [path] 是录音要写到的文件路径。原生侧用同一路音频既存文件又做识别。
  Future<void> start({
    required String path,
    required String locale,
    bool append = false,
  }) async {
    lastError = null;
    _listen();
    await _channel.invokeMethod<void>('start', {
      'path': path,
      'locale': locale,
      'append': append,
    });
  }

  /// 暂停：停采集、停识别，但保留正在写的音频文件，继续时接着写同一个文件。
  Future<void> pause() async {
    try {
      await _channel.invokeMethod<void>('pause');
    } catch (_) {}
    await _stopListening();
  }

  /// 停止录音。返回最终完整文字。
  ///
  /// 会等识别器把最后一句吐完才返回，**不会截断结尾**。
  Future<String> stop() async {
    final res = await _channel.invokeMapMethod<String, dynamic>('stop');
    await _stopListening();
    _controller.close();
    return (res?['text'] as String?)?.trim() ?? '';
  }

  /// 放弃（用户点叉）：停止但不返回文字。
  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {}
    await _stopListening();
    if (!_controller.isClosed) await _controller.close();
  }

  void _listen() {
    _sub?.cancel();
    _sub = _events.receiveBroadcastStream().listen(
      (event) {
        if (event is Map) {
          final err = event['error'];
          if (err is String && err.isNotEmpty) {
            lastError = err;
            debugPrint('SpeechAnalyzer: $err');
            return;
          }
          final finalized = (event['finalized'] as String?) ?? '';
          final volatileText = (event['volatile'] as String?) ?? '';
          if (!_controller.isClosed) {
            _controller.add(
              LiveTranscript(finalized: finalized, volatileText: volatileText),
            );
          }
        }
      },
      onError: (Object e) {
        lastError = '$e';
        debugPrint('SpeechAnalyzer 事件流错误: $e');
      },
    );
  }

  Future<void> _stopListening() async {
    await _sub?.cancel();
    _sub = null;
  }

  Future<void> dispose() async {
    // 【A 方案】先让原生侧把会话停掉并归还预留，再断开监听。
    // 缺这一步的话，用户直接退出页面时，会话和名额都会一直挂着。
    await releaseNow();
    await _stopListening();
    if (!_controller.isClosed) await _controller.close();
  }
}

/// 把苹果原生引擎包装成 [TranscriberEngine]。
///
/// 注意：它的 [transcribe] 只在「设备不支持流式」的场景用；
/// 正常录音流程走 [SpeechAnalyzerBridge] 的实时通道，
/// 不经过这个类。
class SpeechAnalyzerTranscriber implements TranscriberEngine {
  SpeechAnalyzerTranscriber({SpeechAnalyzerBridge? bridge})
      : _bridge = bridge ?? SpeechAnalyzerBridge();

  final SpeechAnalyzerBridge _bridge;

  @override
  String get id => 'speech_analyzer';

  @override
  Future<TranscribeCapability> capability() async {
    if (!Platform.isIOS) return TranscribeCapability.notImplemented;
    if (!await _bridge.isSupported()) return TranscribeCapability.unavailable;
    return TranscribeCapability.available;
  }

  @override
  Future<TranscriptionResult> transcribe(String audioPath) async {
    // 这个引擎是为流式录音设计的，不吃"事后喂文件"。
    // 真有这个需求时交给 whisper 兜底，这里明确报错而不是假装成功。
    throw const TranscriberException(
      TranscribeFailure.unknown,
      detail: 'SpeechAnalyzer 引擎只支持录音时实时转写，不支持事后转写',
      retryable: false,
    );
  }

  @override
  Future<void> dispose() async {
    await _bridge.dispose();
  }
}
