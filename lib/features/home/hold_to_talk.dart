/// 首页搜索框旁的「按住说话」语音输入。
///
/// 用户要求（缺陷表第 16 条）：
/// - 不要跳转、不要弹面板
/// - **按住红麦说话，松手出文字**
/// - 文字直接填进搜索框，不留下录音
///
/// 实现：
/// - 按下：开始录音（录到缓存临时文件，不进录音列表）
/// - 松手：停止录音 → 转文字 → 删临时文件 → 把文字回调给首页
/// - 手机上用系统自带的语音识别，不额外装模型
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import '../../../i18n/ttext.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import '../recorder/ios_speech_transcriber.dart';
import '../recorder/transcriber_engine.dart';

/// 按住说话控制器。
///
/// 由首页持有，红麦按钮按下 / 松开时调用。
class HoldToTalk {
  HoldToTalk({required this.onText, required this.onState});

  /// 转文字成功后的回调
  final void Function(String text) onText;

  /// 状态变化回调：listening / converting / null
  final void Function(String? state) onState;

  final _recorder = AudioRecorder();
  final _transcriber = SFSpeechTranscriber();

  String? _tempPath;
  bool _busy = false;
  Completer<void>? _started;

  /// 按下：立刻开始录。
  Future<void> start() async {
    if (_busy) return;
    _busy = true;
    try {
      if (!await _recorder.hasPermission()) {
        _busy = false;
        onState('Microphone permission denied');
        return;
      }
      final path = p.join(
        Directory.systemTemp.path,
        'hold_talk_${DateTime.now().millisecondsSinceEpoch}.m4a',
      );
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 96000,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: path,
      );
      _tempPath = path;
      onState('listening');
      _started = Completer<void>()..complete();
    } catch (e) {
      _busy = false;
      onState('Cannot open the microphone');
      debugPrint('Hold-to-talk failed to start: $e');
    }
  }

  /// 松开：停止并转成文字。
  Future<void> stop() async {
    final path = _tempPath;
    _tempPath = null;
    try {
      await _recorder.stop();
    } catch (_) {}

    if (path == null) {
      _busy = false;
      onState(null);
      return;
    }

    onState('converting');

    final f = File(path);
    if (!await f.exists()) {
      _busy = false;
      onState(null);
      return;
    }
    final size = await f.length();
    // 太短说明只是误触，不折腾
    if (size < 2000) {
      try {
        await f.delete();
      } catch (_) {}
      _busy = false;
      onState(null);
      return;
    }

    String? text;
    try {
      final r = await _transcriber.transcribe(path);
      text = r.text.trim();
    } catch (e) {
      debugPrint('Hold-to-talk transcription failed: $e');
    }

    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}

    _busy = false;
    onState(null);
    if (text != null && text.isNotEmpty) onText(text);
  }

  void dispose() {
    _started = null;
    _recorder.dispose();
  }
}

/// 按住说话时的提示条（浮在麦克风上方，不遮挡页面）。
class HoldToTalkOverlay extends StatelessWidget {
  const HoldToTalkOverlay({super.key, required this.state, required this.seconds});

  /// listening / converting / 其他提示文字 / null
  final String? state;
  final int seconds;

  @override
  Widget build(BuildContext context) {
    if (state == null) return const SizedBox.shrink();

    final listening = state == 'listening';
    final text = listening
        ? 'Listening… release to stop'
        : state == 'converting'
            ? 'Transcribing…'
            : state!;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xF21D1D1B),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (listening || state == 'converting') ...[
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 10),
          ],
          Text(
            text,
            style: const TextStyle(
              fontSize: 13,
              color: Colors.white,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (listening) ...[
            const SizedBox(width: 10),
            Text(
              '${seconds}s',
              style: const TextStyle(fontSize: 13, color: Colors.white70),
            ),
          ],
        ],
      ),
    );
  }
}
