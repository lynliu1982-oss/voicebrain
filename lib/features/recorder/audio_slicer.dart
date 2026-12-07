/// 音频切片：把长录音切成小段，供识别引擎逐段处理。
///
/// ## 为什么需要
///
/// 苹果 SFSpeechRecognizer 单次只能吃几十秒；1 小时录音必须切片。
/// 直接整段丢过去，超出的部分会被静默丢弃 —— 用户看到的"丢字"就是这个。
///
/// ## 为什么不引入 ffmpeg
///
/// 试过 `ffmpeg_kit_flutter_new`，安卓打包直接失败（localMaven 路径不能转成文件）。
/// 而且 ffmpeg 会额外增加几十 MB 包体积。
///
/// ## 这里的做法
///
/// **用平台提供的"从某段音频里再录一段"的能力**：
///   · iOS：AVAudioEngine / AVAssetExportSession
///   · 安卓：MediaExtractor + MediaMuxer
/// 两者都不重编码、不加依赖、不加体积。
///
/// 为了让 Dart 层保持简单、且不强依赖某个插件，
/// 这里走**桥接接口** [SliceExtractor]：真正的截取动作由原生侧实现并注册进来。
/// 桥接未注册时（例如安卓尚未接入原生实现），[NativeAudioSlicer.slice]
/// 会返回 [sliceUnavailable]，上层降级为"整段识别"，不会崩。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'long_form_transcriber.dart';

/// 原生截取能力的桥接点。
///
/// 原生侧（MethodChannel / FFI / 插件）实现好后调用 [register] 注册进来。
/// 返回值：成功时是临时切片文件的绝对路径；失败返回 null。
typedef SliceExtractor = Future<String?> Function(
  String sourcePath,
  int startSeconds,
  int durationSeconds,
  String outputPath,
);

/// 一个切片没能截出来（原生能力缺失或失败）。
class SliceUnavailable implements Exception {
  const SliceUnavailable(this.reason);
  final String reason;

  @override
  String toString() => 'SliceUnavailable: $reason';
}

class NativeAudioSlicer {
  NativeAudioSlicer._();

  static final NativeAudioSlicer instance = NativeAudioSlicer._();

  SliceExtractor? _extractor;

  /// 原生侧注册截取实现。
  static void register(SliceExtractor extractor) {
    instance._extractor = extractor;
  }

  /// 是否已接入原生截取能力（没有就只能整段识别）。
  bool get isAvailable => _extractor != null;

  Directory? _cacheDir;

  Future<Directory> _dir() async {
    if (_cacheDir != null) return _cacheDir!;
    final tmp = await getTemporaryDirectory();
    final dir = Directory(p.join(tmp.path, 'stt_slices'));
    if (!await dir.exists()) await dir.create(recursive: true);
    _cacheDir = dir;
    return dir;
  }

  /// 截出 [plan] 对应的片段，返回临时文件绝对路径。
  Future<String> slice(String sourcePath, SlicePlan plan) async {
    final extractor = _extractor;
    if (extractor == null) {
      throw const SliceUnavailable('Native trimming is not wired up');
    }

    final dir = await _dir();
    final out = p.join(
      dir.path,
      'slice_${plan.index}_${DateTime.now().microsecondsSinceEpoch}.m4a',
    );

    final result =
        await extractor(sourcePath, plan.startSeconds, plan.seconds, out);

    if (result == null || result.isEmpty) {
      throw SliceUnavailable('第 ${plan.index + 1} 段截取失败');
    }
    return result;
  }

  /// 识别完删掉临时片段（1 小时录音会产生几十个文件，必须清）。
  Future<void> cleanup(List<String> paths) async {
    for (final path in paths) {
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (e) {
        debugPrint('删除临时切片失败: $e');
      }
    }
  }

  /// 清掉整个切片目录（App 启动或异常退出后的兜底清理）
  Future<void> purgeAll() async {
    try {
      final dir = await _dir();
      if (await dir.exists()) {
        await dir.delete(recursive: true);
        _cacheDir = null;
      }
    } catch (e) {
      debugPrint('清理切片目录失败: $e');
    }
  }
}

/// 判断这段音频是否需要走切片流程。
bool needsSlicing(int? seconds, {int threshold = 45}) {
  if (seconds == null) return false;
  return seconds > threshold;
}
