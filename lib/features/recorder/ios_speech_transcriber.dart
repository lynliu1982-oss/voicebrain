/// iOS 专属：苹果系统语音识别。
///
/// **这个文件只被 [transcriber_engine.dart] 在 iOS 分支里引用**，
/// 但 Dart 的 import 是编译期静态解析的，安卓编译时也会解析它。
/// 因此 `apple_speech` 包必须在 pubspec 里声明（它声明了 iOS/macOS 平台），
/// 安卓构建时该包的原生部分不会被链接，Dart 层也能正常编译。
///
/// ## 为什么两个包都用前缀
///
/// `apple_speech` 和 `just_audio` 都导出了名为 `AudioSource` 的类，
/// 同时裸 import 会直接编译失败。因此这里统一用前缀：
/// - `apple.` → apple_speech（苹果语音识别）
/// - `ja.`    → just_audio（只用它读音频时长）
/// 本文件自己的类型（TranscriberException / TranscribeFailure 等）
/// 来自 `transcriber_engine.dart`，那个 import 没有冲突，**不加前缀**。
library;

import 'dart:io';

import 'package:apple_speech/apple_speech.dart' as apple;
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart' as ja;

import 'speech_analyzer_transcriber.dart' show matchLocale;
import 'speech_locale.dart';
import 'transcriber_engine.dart';

/// 用苹果 `SFSpeechRecognizer` 对**已有音频文件**做识别。
///
/// ## 为什么用 `apple_speech` 而不是 `speech_to_text`
///
/// `speech_to_text` 只有 `listen()`（实时听麦克风），**没有喂文件的 API**。
/// 用它就只能"边播边识别"：靠扬声器放出来、再被麦克风采进去。
/// 那条路依赖音量和环境噪声，识别质量很差，不可靠。
///
/// `apple_speech` 直接暴露苹果原生的
/// `SFSpeechRecognizer.recognize(source: AudioSource.file(...))`，
/// 是真正的"文件进、文字出"，不经过麦克风。
class SFSpeechTranscriber implements TranscriberEngine {
  SFSpeechTranscriber();

  /// 单次识别的安全上限（苹果约 60 秒，留余量）。
  static const maxSinglePassSeconds = 55;

  @override
  String get id => 'sfspeech';

  @override
  Future<TranscribeCapability> capability() async {
    if (!Platform.isIOS) return TranscribeCapability.notImplemented;
    try {
      final status = await apple.SpeechRecognizer.authorizationStatus();
      if (status == apple.AuthorizationStatus.notDetermined) {
        return TranscribeCapability.needsPermission;
      }
      if (status == apple.AuthorizationStatus.denied ||
          status == apple.AuthorizationStatus.restricted) {
        return TranscribeCapability.unavailable;
      }
      final info =
          await apple.SpeechRecognizer.info(locale: await pickLocale());
      if (info == null || !info.isAvailable) {
        return TranscribeCapability.unavailable;
      }
      return TranscribeCapability.available;
    } catch (e) {
      debugPrint('iOS 语音识别能力探测失败: $e');
      return TranscribeCapability.unavailable;
    }
  }

  /// 请求语音识别授权（必须由用户操作触发）。
  Future<bool> requestPermission() async {
    try {
      final status = await apple.SpeechRecognizer.requestAuthorization();
      return status == apple.AuthorizationStatus.authorized;
    } catch (e) {
      debugPrint('请求语音识别权限失败: $e');
      return false;
    }
  }

  /// 选语言：与 SpeechAnalyzer 路径**共用同一个** [matchLocale]，
  /// 避免两套语言匹配逻辑产生差异。
  ///
  /// 以前这里的兜底依次是：回退 en-US → 最后 `return supported.first`。
  /// 后者正是「中文手机挑中日语」的同一个 bug（按候选列表顺序决定语言），
  /// 现已全部删除：匹配不出唯一结果就抛 [TranscriberException]，绝不瞎配。
  ///
  /// 注：首发市场是美国和欧洲、英文优先级高 —— 这个产品取向**不能**
  /// 靠"回退 en-US"实现（那会让中文用户被配成英文），而是由系统语言
  /// 本身决定：英文系统的用户自然会匹配到英文。
  Future<String> pickLocale() async {
    final List<String> supported;
    try {
      supported = await apple.SpeechRecognizer.supportedLocales();
    } catch (e) {
      debugPrint('查询识别语言失败: $e');
      throw TranscriberException(
        TranscribeFailure.unsupportedLocale,
        detail: '无法获取苹果支持的语言列表：$e',
        retryable: true,
      );
    }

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

  @override
  Future<TranscriptionResult> transcribe(String audioPath) async {
    final sw = Stopwatch()..start();

    if (!Platform.isIOS) {
      throw const TranscriberException(
        TranscribeFailure.unknown,
        detail: 'Not an iOS platform',
        retryable: false,
      );
    }

    // ① 文件检查
    final file = File(audioPath);
    if (!await file.exists()) {
      throw TranscriberException(
        TranscribeFailure.badAudioFile,
        detail: 'File not found: $audioPath',
      );
    }
    if (await file.length() == 0) {
      throw TranscriberException(
        TranscribeFailure.badAudioFile,
        detail: 'File is 0 bytes: $audioPath',
      );
    }

    // ② 权限
    var status = await apple.SpeechRecognizer.authorizationStatus();
    if (status == apple.AuthorizationStatus.notDetermined) {
      status = await apple.SpeechRecognizer.requestAuthorization();
    }
    if (status != apple.AuthorizationStatus.authorized) {
      throw const TranscriberException(
        TranscribeFailure.permissionDenied,
        retryable: false,
      );
    }

    // ③ 语言可用性
    final locale = await pickLocale();
    final info = await apple.SpeechRecognizer.info(locale: locale);
    if (info == null || !info.isAvailable) {
      throw TranscriberException(
        TranscribeFailure.unsupportedLocale,
        detail: 'locale=$locale unavailable',
        retryable: false,
      );
    }

    // ④ 量时长：只为日志与超长判断，不阻塞识别
    final seconds = await _probeDurationSeconds(audioPath);
    if (seconds != null && seconds > maxSinglePassSeconds) {
      debugPrint('音频 ${seconds}s 超过单次上限 $maxSinglePassSeconds s，'
          '仍尝试整段识别，失败则报"太长"');
    }

    // ⑤ 发起文件识别
    apple.SpeechRecognition? request;
    try {
      request = await apple.SpeechRecognizer.recognize(
        source: apple.AudioSource.file(audioPath),
        locale: locale,
        requiresOnDeviceRecognition: info.supportsOnDeviceRecognition,
        shouldReportPartialResults: true,
        addsPunctuation: true,
        // 多人对话录音：用 dictation 而不是 search，
        // 并开启自动标点，避免换人时把前一个人的话整段覆盖掉。
        taskHint: apple.RecognitionTaskHint.dictation,
      );

      // ⚠️ 老代码的两种写法都错了，这里说清楚：
      //
      // 1) 最早：`best = 最新一条` → 长音频只留最后几秒（用户实测"前半丢"）
      // 2) 后来：`只留最长的`      → 短音频可行，但长音频里引擎会分段吐结果，
      //    说第二段时第一段不再出现，"最长"就只剩后半段（用户实测"前半丢"）
      // 3) 再后来：无脑追加      → 引擎重复吐整段时同一句接十几遍
      //
      // 正确做法：**按每段的起始时间戳去重拼接**。
      // 同一时间点只保留一条（后者替换前者，作为更准的修正）；
      // 不同时间点按时间排序拼接。这样既不丢前半段，也不重复。
      final byStart = <int, String>{};

      await for (final result in request.results) {
        final t = result.bestTranscription;
        for (final seg in t.segments) {
          final s = seg.text.trim();
          if (s.isEmpty) continue;
          // startTime 可能为空（引擎没给），用它在整段文本里的位置兜底，
          // 保证顺序不会错乱。
          final start = seg.startTime?.inMilliseconds ?? seg.range.start;
          // 同一时刻的结果，用最新的覆盖（引擎自我修正通常更准）
          byStart[start] = s;
        }
      }
      await request.done;

      // 按时间戳排序后拼接，得到完整文稿
      final starts = byStart.keys.toList()..sort();
      final buf = StringBuffer();
      for (final k in starts) {
        final part = byStart[k]!;
        if (buf.isEmpty) {
          buf.write(part);
        } else {
          if (_needsSeparator(buf.toString(), part)) buf.write(' ');
          buf.write(part);
        }
      }
      final best = _stripLeadingMarks(buf.toString().trim());

      if (best.isEmpty) {
        throw const TranscriberException(
          TranscribeFailure.emptyResult,
          detail: 'Recognition returned no text',
        );
      }

      sw.stop();
      return TranscriptionResult(
        text: best,
        engineId: id,
        durationMs: sw.elapsedMilliseconds,
      );
    } on TranscriberException {
      rethrow;
    } catch (e) {
      throw _translate(e);
    } finally {
      try {
        await request?.cancel();
      } catch (_) {}
    }
  }

  // ────────────── 防重复用的小工具 ──────────────

  /// 引擎的自动标点有时会把一个孤立问号单独吐成一段，
  /// 拼到最前面就成了「？ 北京有大象吗」。这类句首孤立标点无信息量，直接去掉。
  static String _stripLeadingMarks(String s) {
    var out = s.trim();
    while (out.isNotEmpty &&
        (out.startsWith('?') ||
            out.startsWith('？') ||
            out.startsWith('，') ||
            out.startsWith(','))) {
      out = out.substring(1).trimLeft();
    }
    return out;
  }

  /// 去掉空格和标点，只留文字本体，用来判断两段是不是"同一句话"。
  static String _normalize(String s) => s
      .replaceAll(RegExp(r'[\s\u3000]'), '')
      .replaceAll(RegExp(r'[，。！？、,.!?；;：:"“”‘’()（）]'), '');

  /// 中文直接接，英文单词之间补空格。
  static bool _needsSeparator(String existing, String next) {
    if (existing.isEmpty || next.isEmpty) return false;
    final last = existing.codeUnitAt(existing.length - 1);
    final first = next.codeUnitAt(0);
    const cjkStart = 0x4E00, cjkEnd = 0x9FFF;
    final lastCjk = last >= cjkStart && last <= cjkEnd;
    final firstCjk = first >= cjkStart && first <= cjkEnd;
    return !(lastCjk || firstCjk);
  }

  /// 读音频时长（秒）。读不到返回 null，不影响主流程。
  Future<int?> _probeDurationSeconds(String audioPath) async {
    ja.AudioPlayer? player;
    try {
      player = ja.AudioPlayer();
      final d = await player.setFilePath(audioPath);
      return d?.inSeconds;
    } catch (e) {
      debugPrint('读取音频时长失败（不影响识别）: $e');
      return null;
    } finally {
      try {
        await player?.dispose();
      } catch (_) {}
    }
  }

  /// 把底层错误翻译成用户能懂的原因。
  ///
  /// 苹果错误码含义不稳定，按关键字粗略分类；
  /// 判不准就归 unknown，不假装知道原因。
  TranscriberException _translate(Object e) {
    final s = e.toString().toLowerCase();

    if (s.contains('notauthorized') ||
        s.contains('denied') ||
        s.contains('permission')) {
      return TranscriberException(
        TranscribeFailure.permissionDenied,
        detail: s,
        retryable: false,
      );
    }
    if (s.contains('locale') ||
        s.contains('languagenotrecognized') ||
        s.contains('unsupportedlanguage')) {
      return TranscriberException(
        TranscribeFailure.unsupportedLocale,
        detail: s,
        retryable: false,
      );
    }
    if (s.contains('toolong') ||
        s.contains('duration') ||
        s.contains('timeout') ||
        s.contains('limit') ||
        s.contains('exceed')) {
      return TranscriberException(
        TranscribeFailure.audioTooLong,
        detail: s,
      );
    }
    if (s.contains('network') ||
        s.contains('offline') ||
        s.contains('connection')) {
      return TranscriberException(
        TranscribeFailure.networkRequired,
        detail: s,
      );
    }
    if (s.contains('busy') || s.contains('inuse') || s.contains('occupied')) {
      return TranscriberException(
        TranscribeFailure.busy,
        detail: s,
      );
    }
    debugPrint('Unclassified iOS speech error: $e');
    return TranscriberException(
      TranscribeFailure.unknown,
      detail: s,
    );
  }

  @override
  Future<void> dispose() async {}
}
