/// 语音转写引擎抽象层。
///
/// ## 各平台现状
///
/// **Android（已实测不可用）**：
///   诊断页结果 `initialize()` 返回 true，但 `locales()` 返回 0 个语言。
///   机器上没有系统语音识别引擎。已做兜底：详情页可手动填写转录稿。
///
/// **iOS（本轮接入）**：
///   用 `apple_speech` 插件直接调苹果 `SFSpeechRecognizer`，
///   通过 `AudioSource.file` 对**已有音频文件**识别（不是边录边听）。
///   - 不需要内嵌任何模型，不加包体积
///   - 单次有 60 秒上限，超长音频需要分段，见 [SFSpeechTranscriber]
///   - 不支持离线时，苹果可能走在线服务（用户需联网）
///
/// ## 失败原因要能区分
///
/// 不能一律显示"识别失败"。见 [TranscribeFailure]。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';

import 'ios_speech_transcriber.dart';
import 'whisper_transcriber.dart';

export 'ios_speech_transcriber.dart' show SFSpeechTranscriber;

/// 转写结果。
class TranscriptionResult {
  const TranscriptionResult({
    required this.text,
    this.engineId = '',
    this.durationMs = 0,
  });

  final String text;
  final String engineId;
  final int durationMs;

  bool get isEmpty => text.trim().isEmpty;
}

/// 转写引擎能力。
enum TranscribeCapability {
  /// 可用
  available,

  /// 平台不支持 / 本机缺引擎（安卓）
  unavailable,

  /// 需要用户先授权
  needsPermission,

  /// 当前构建里还没实现
  notImplemented,
}

/// 转写失败的具体原因。
///
/// 上层用它显示不同的提示，而不是笼统的"识别失败"。
enum TranscribeFailure {
  /// 用户拒绝了语音识别权限
  permissionDenied('No speech permission. Allow it in system settings.'),

  /// 这台设备不支持所选语言
  unsupportedLocale('This device does not support this language.'),

  /// 音频太长，单次处理不了
  audioTooLong('This recording is too long to transcribe in one pass.'),

  /// 识别结果是空的（没听到人声 / 音频有问题）
  emptyResult('Nothing recognizable was heard.'),

  /// 音频文件有问题（不存在、格式不支持）
  badAudioFile('Cannot read the audio file.'),

  /// 需要联网但没网（苹果对不支持离线识别的语言会走在线服务）
  networkRequired('This language needs a network connection. Check your network.'),

  /// 正在被别的地方占用（如同时开了麦克风识别）
  busy('Speech recognition is busy. Try again shortly.'),

  /// 其他
  unknown('Recognition error. Try again.');

  const TranscribeFailure(this.userMessage);

  /// 直接显示给用户的话
  final String userMessage;
}

class TranscriberException implements Exception {
  const TranscriberException(
    this.failure, {
    this.detail = '',
    this.retryable = true,
  });

  final TranscribeFailure failure;

  /// 技术细节（写日志用，不给用户看）
  final String detail;

  final bool retryable;

  /// 给用户看的文案：优先用具体原因，细节不进 UI
  String get message => failure.userMessage;

  @override
  String toString() => '${failure.name}: $detail';
}

/// 转写引擎接口。
abstract interface class TranscriberEngine {
  String get id;

  /// 探测本机是否能用。
  Future<TranscribeCapability> capability();

  /// 把音频文件转成文字。
  ///
  /// [audioPath] 是设备上的绝对路径（m4a）。
  Future<TranscriptionResult> transcribe(String audioPath);

  Future<void> dispose() async {}
}

/// 按平台选择引擎。
///
/// **iOS 26 起**：主用苹果原生 `SpeechAnalyzer`，它支持录音与转写同步
/// （边说边出字），不再是"录完再转"。这条路在
/// `speech_analyzer_transcriber.dart` + `ios/Runner/SpeechAnalyzerBridge.swift`，
/// 正常录音流程不经过这里。
///
/// 这个工厂只服务「录完再转」的兜底路径：
/// 安卓、以及 iOS 26 以下的老设备，统一用打包的 whisper 离线模型。
TranscriberEngine createTranscriberEngine() {
  return WhisperTranscriber();
}

// iOS 的具体实现见 ios_speech_transcriber.dart（apple_speech 插件）
// ═══════════════════════════════════════════════════════════════
// Android：系统识别引擎（已实测不可用）
// ═══════════════════════════════════════════════════════════════

/// 安卓：系统识别引擎。
///
/// 实测记录（小米 12）：`initialize()` 成功但 `locales()` 返回 0 个语言，
/// 说明系统里根本没有语音识别引擎。各机型不保证带，此路不可靠。
///
/// 保留这个类是为了让 [createTranscriberEngine] 永远返回一个对象，
/// 业务层不用到处判空。真实原因记录在 [diagnosticNote]。
class NoSystemTranscriber implements TranscriberEngine {
  const NoSystemTranscriber();

  /// 实测记录，界面上会展示这个原因
  static const diagnosticNote =
      'This device has no speech engine (0 languages available).';

  @override
  String get id => 'none';

  @override
  Future<TranscribeCapability> capability() async =>
      TranscribeCapability.unavailable;

  @override
  Future<TranscriptionResult> transcribe(String audioPath) async {
    debugPrint('Transcription unavailable: $diagnosticNote');
    throw const TranscriberException(
      TranscribeFailure.unsupportedLocale,
      detail: diagnosticNote,
      retryable: false,
    );
  }

  @override
  Future<void> dispose() async {}
}
