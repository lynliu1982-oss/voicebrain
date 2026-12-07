/// 离线语音识别引擎（缺陷表第 24 + 28 条：装轻量级 asr，解决丢字）。
///
/// ## 为什么加这个
///
/// 之前用苹果自带 `SFSpeechRecognizer`，它有两个硬伤：
/// 1. 单次识别约 60 秒上限，长录音必须切成多段，段与段之间会漏字；
/// 2. 它会自己"猜"上下文，长录音里前面说的容易被后面覆盖掉。
///    这就是用户反复反馈的"只说最后一部分，前半丢了"。
///
/// 换成 whisper（离线模型，装在 App 里）后：
/// - 整段音频一次喂进去，whisper 内部按 30 秒窗口顺序解码，**不会漏段**；
/// - `maxContext: 0` 让每个窗口独立解码，**后一段不会覆盖前一段**；
/// - 加 Silero VAD 先掐掉头尾静音，避免 whisper 在静音上"编词"。
///
/// 这些设置是针对用户反馈的丢字问题专门调的，不是默认值。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:whisper_ggml/whisper_ggml.dart';

import 'transcriber_engine.dart';

/// 打包在 App 里的模型文件名（assets/models/ 下）
///
/// 文件名叫 ggml-base.bin 是历史原因（whisper_ggml 的 `transcribe()` 只认
/// `WhisperModel.base` 这个固定位置），**实际内容是 small 的 int8 量化版**。
/// 2026-11-17 实测（三段真实录音 × tiny/base/small 对比）：
/// tiny 和 base 中文错误极多，small 中文基本全对、英文也完整。
const _modelAsset = 'assets/models/ggml-base.bin';

/// 打包在 App 里的 VAD 模型文件名
const _vadAsset = 'assets/models/ggml-silero-v5.1.2.bin';

class WhisperTranscriber implements TranscriberEngine {
  WhisperTranscriber();

  final _controller = WhisperController();

  /// 模型解压到沙盒后的路径（只解一次）
  String? _modelPath;
  String? _vadPath;

  @override
  String get id => 'whisper';

  @override
  Future<TranscribeCapability> capability() async {
    try {
      final path = await _ensureModel();
      return File(path).existsSync()
          ? TranscribeCapability.available
          : TranscribeCapability.unavailable;
    } catch (e) {
      debugPrint('whisper 能力探测失败: $e');
      return TranscribeCapability.unavailable;
    }
  }

  /// 把打包在 assets 里的模型文件拷到 whisper 期望的位置。
  ///
  /// whisper.cpp 需要真实文件路径，读不了 Flutter 的 asset；
  /// 而且 `transcribe()` 只认固定目录下的 `ggml-base.bin`，
  /// 所以必须落到那个位置。落过一次就不再重复拷。
  Future<String> _ensureModel() async {
    if (_modelPath != null && File(_modelPath!).existsSync()) {
      return _modelPath!;
    }

    // whisper_ggml 认的固定位置：<库目录>/ggml-base.bin
    final target = await _controller.getPath(WhisperModel.base);
    final f = File(target);
    // 现在打包的是 small int8（约 264MB），用大小粗判是否完整
    if (!f.existsSync() || f.lengthSync() < 200 * 1024 * 1024) {
      f.parent.createSync(recursive: true);
      final data = await rootBundle.load(_modelAsset);
      await f.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
    }
    _modelPath = target;

    // VAD 是可选的：没有就不做静音裁剪，不影响主流程
    try {
      final vadTarget = p.join(f.parent.path, 'ggml-silero-v5.1.2.bin');
      final vf = File(vadTarget);
      if (!vf.existsSync() || vf.lengthSync() < 100 * 1024) {
        final data = await rootBundle.load(_vadAsset);
        await vf.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      }
      _vadPath = vadTarget;
    } catch (e) {
      debugPrint('VAD 模型缺失，跳过静音裁剪: $e');
      _vadPath = null;
    }

    return target;
  }

  @override
  Future<TranscriptionResult> transcribe(String audioPath) async {
    final file = File(audioPath);
    if (!file.existsSync()) {
      throw const TranscriberException(
        TranscribeFailure.badAudioFile,
        detail: 'Audio file not found',
      );
    }

    await _ensureModel();

    try {
      final result = await _controller.transcribe(
        model: WhisperModel.base,
        audioPath: audioPath,
        // 自动识别语言。**不要**写死 'zh'：
        // 实测 small 模型在 lang:'zh' 下遇到英文录音会直接输出字幕署名、
        // 内容全丢；改成 'auto' 后中英文都正常。
        lang: 'auto',
        // 关键：每个 30 秒窗口独立解码，
        // 后一段不会用前一段的上下文去"改写"，这是丢字的根治手段
        maxContext: 0,
        // 掐掉录音头尾的静音，避免 whisper 在静音上编词
        vadModelPath: _vadPath,
        vadSpeechPadMs: 100,
        // 时间戳用不上就不开，省一点时间
        withSegments: false,
      );

      final text = (result?.transcription.text ?? '').trim();
      if (text.isEmpty) {
        throw const TranscriberException(
          TranscribeFailure.emptyResult,
          detail: 'Whisper returned no text',
          retryable: false,
        );
      }

      return TranscriptionResult(
        text: text,
        engineId: id,
      );
    } on TranscriberException {
      rethrow;
    } catch (e) {
      debugPrint('whisper 识别失败: $e');
      throw TranscriberException(
        TranscribeFailure.unknown,
        detail: '$e',
      );
    }
  }

  @override
  Future<void> dispose() async {
    try {
      await _controller.releaseModel();
    } catch (_) {
      // 释放失败不影响退出
    }
  }
}
