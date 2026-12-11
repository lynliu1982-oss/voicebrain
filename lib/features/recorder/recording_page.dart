/// 录音页 —— 录音与转写同步进行。
///
/// ## 这一版和以前最大的不同
///
/// 以前：录完之后才开始转写，用户录音时看到的是空白，只有停止后才出文字。
/// 现在：iOS 26 上用苹果原生 SpeechAnalyzer，**边说边出字**，
/// 用户当场就能看出识别准不准、有没有异常。
///
/// 不支持流式识别的机型（安卓 / iOS 26 以下）仍保留「录完再转」，
/// 录音本身不受影响。
library;

import '../../i18n/strings.dart';
import 'package:flutter/material.dart' hide Text;
import '../../../i18n/ttext.dart';
import 'package:just_audio/just_audio.dart' as ja;

import '../../data/audio_store.dart';
import '../../data/recording.dart';
import '../../data/recording_repository.dart';
import 'audio_slicer.dart';
import 'long_form_transcriber.dart';
import 'recording_controller.dart';
import 'transcriber_engine.dart';

class RecordingPage extends StatefulWidget {
  const RecordingPage({super.key, this.autoStart = false});

  /// 进页面立刻开始录音（首页点麦克风时传 true）。
  final bool autoStart;

  @override
  State<RecordingPage> createState() => _RecordingPageState();
}

class _RecordingPageState extends State<RecordingPage> {
  late final RecordingController _rec;
  final _repo = RecordingRepository();
  final _textScroll = ScrollController();

  bool _saving = false;
  String? _error;
  String? _sttWarning;
  String? _sttProgress;

  /// 长录音转写的分界（只在「录完再转」兜底路径用）
  static const _longFormSeconds = 45;

  @override
  void initState() {
    super.initState();
    _rec = RecordingController();
    _rec.addListener(_onRecChanged);

    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onStart());
    }
  }

  void _onRecChanged() {
    if (!mounted) return;
    setState(() {});
    // 实时文字变长时自动滚到底
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_textScroll.hasClients) {
        _textScroll.jumpTo(_textScroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    _rec.removeListener(_onRecChanged);
    _rec.dispose();
    _textScroll.dispose();
    super.dispose();
  }

  Future<void> _onStart() async {
    setState(() {
      _error = null;
      _sttWarning = null;
    });
    final ok = await _rec.start();
    if (!ok) {
      if (!mounted) return;
      setState(() => _error = 'Cannot start. Check microphone and speech permissions.');
    }
  }

  Future<void> _onPause() async {
    await _rec.pause();
  }

  Future<void> _onResume() async {
    final ok = await _rec.resume();
    if (!ok && mounted) {
      setState(() => _error = 'Failed to resume. Try again.');
    }
  }

  /// 结束并保存。
  ///
  /// 如果录音时已经在实时转写（苹果原生引擎），文字这里已经拿到，
  /// 不需要再跑一遍识别；否则走「录完再转」兜底。
  Future<void> _onStop() async {
    if (_saving) return;
    setState(() => _saving = true);

    final stopped = await _rec.stop();
    final fileName = _rec.fileName;
    final startedAt = _rec.startedAt;

    if (stopped == null || fileName == null || startedAt == null) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Save failed. The audio may be lost.';
      });
      return;
    }

    final duration = stopped.duration;
    var text = stopped.text;
    String? warn;
    TranscribeStatus status;

    // 音频落盘自检
    final size = await _rec.currentFileSize();
    if (size == 0) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'No audio captured. Check the microphone and retry.';
      });
      return;
    }

    if (text.trim().isNotEmpty) {
      // 实时转写已经有结果，直接用
      status = TranscribeStatus.done;
    } else {
      // 兜底：录完再转
      final r = await _transcribeAfterStop(fileName);
      text = r.text;
      warn = r.warn;
      status = r.status;
    }

    if (warn != null && mounted) {
      setState(() => _sttWarning = warn);
    }

    try {
      final id = await _repo.saveNew(
        fileName: fileName,
        startedAt: startedAt,
        duration: duration,
        text: text,
        status: status,
      );

      if (!mounted) return;
      Navigator.of(context).pop(true);
      debugPrint('Note #$id saved, status=${status.dbValue}');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Save failed: $e';
      });
    }
  }

  /// 兜底：录音已经结束，从文件里识别文字。
  Future<({String text, String? warn, TranscribeStatus status})>
      _transcribeAfterStop(String fileName) async {
    final engine = createTranscriberEngine();
    var text = '';
    String? warn;
    var status = TranscribeStatus.pending;

    try {
      final cap = await engine.capability();
      if (cap != TranscribeCapability.available) {
        warn = 'This device does not support live transcription. You can type the text.';
        return (text: text, warn: warn, status: status);
      }

      status = TranscribeStatus.running;
      final path = await AudioStore.instance.fullPath(fileName);
      final seconds = await _probeSeconds(path);
      final slicePaths = <String>[];

      if (seconds != null && seconds > _longFormSeconds) {
        final lf = LongFormTranscriber(
          engine: engine,
          maxSliceSeconds: 45,
          overlapSeconds: 3,
          onProgress: (done, total) {
            if (mounted) setState(() => _sttProgress = 'Transcribing $done/$total');
          },
          onPartialText: (partial) async {
            if (text.isEmpty && partial.isNotEmpty) text = partial;
          },
        );
        final result = await lf.transcribe(
          totalSeconds: seconds,
          extractSlice: (plan) async {
            final sliced = await NativeAudioSlicer.instance.slice(path, plan);
            slicePaths.add(sliced);
            return sliced;
          },
        );
        text = result.text;
        if (result.failedSlices > 0) {
          warn = '${result.failedSlices} segments failed; the rest were merged';
        }
      } else {
        final result = await engine.transcribe(path);
        text = result.text;
      }
      await NativeAudioSlicer.instance.cleanup(slicePaths);
    } on TranscriberException catch (e) {
      warn = e.message;
      debugPrint('Transcription failed: $e');
    } catch (e) {
      warn = TranscribeFailure.unknown.userMessage;
      debugPrint('Transcription error: $e');
    } finally {
      await engine.dispose();
      if (mounted) setState(() => _sttProgress = null);
    }

    status = text.trim().isEmpty ? TranscribeStatus.failed : TranscribeStatus.done;
    if (status == TranscribeStatus.failed) {
      warn ??= TranscribeFailure.emptyResult.userMessage;
    }
    return (text: text, warn: warn, status: status);
  }

  Future<int?> _probeSeconds(String path) async {
    ja.AudioPlayer? player;
    try {
      player = ja.AudioPlayer();
      final d = await player.setFilePath(path);
      return d?.inSeconds;
    } catch (e) {
      debugPrint('Could not read audio duration (falling back to full-length pass): $e');
      return null;
    } finally {
      try {
        await player?.dispose();
      } catch (_) {}
    }
  }

  Future<void> _confirmAbandon() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard this recording?'),
        content: const Text('What you recorded will be deleted. This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep recording'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _rec.discard();
      if (mounted) Navigator.of(context).pop(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final state = _rec.state;
    final started = state != RecorderState.idle;
    final liveConfirmed = _rec.liveConfirmed;
    final livePending = _rec.livePending;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (state == RecorderState.idle || state == RecorderState.finished) {
          if (mounted) Navigator.of(context).pop(false);
          return;
        }
        await _confirmAbandon();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Recording'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () async {
              if (state == RecorderState.idle) {
                Navigator.of(context).pop(false);
              } else {
                await _confirmAbandon();
              }
            },
          ),
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              children: [
                const SizedBox(height: 12),
                _StatusBadge(state: state, saving: _saving),
                const SizedBox(height: 12),
                Text(
                  _rec.elapsedLabel,
                  style: TextStyle(
                    fontSize: 48,
                    fontWeight: FontWeight.w300,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: scheme.onSurface,
                  ),
                ),
                Text(
                  started ? 'Duration' : 'Tap start and say something',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    style: TextStyle(fontSize: 13, color: scheme.error),
                    textAlign: TextAlign.center,
                  ),
                ],
                if (_sttWarning != null) ...[
                  const SizedBox(height: 10),
                  _Banner(
                    text: '$_sttWarning\n(Audio is saved safely, but there is no text.)',
                    color: scheme.tertiaryContainer,
                    onColor: scheme.onTertiaryContainer,
                  ),
                ],
                if (_rec.liveError != null) ...[
                  const SizedBox(height: 10),
                  _Banner(
                    text: _rec.liveError!,
                    color: scheme.errorContainer,
                    onColor: scheme.onErrorContainer,
                  ),
                ],
                const SizedBox(height: 14),
                // ── 实时文字区 ──
                Expanded(
                  child: _buildLiveText(
                    state,
                    liveConfirmed,
                    livePending,
                    scheme,
                  ),
                ),
                const SizedBox(height: 12),
                _buildControls(state),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLiveText(
    RecorderState state,
    String confirmed,
    String pending,
    ColorScheme scheme,
  ) {
    final all = '$confirmed$pending';
    if (state == RecorderState.idle) {
      return Center(
        child: Text(
          'Your words appear here as you speak',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
        ),
      );
    }

    if (all.trim().isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (state == RecorderState.recording) ...[
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: scheme.primary.withValues(alpha: 0.6),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Text(
              state == RecorderState.paused
                  ? 'Paused. Tap Resume to continue\n(same recording)'
                  : 'Listening… speak now',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.6,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(14),
      ),
      child: SingleChildScrollView(
        controller: _textScroll,
        child: Text.rich(
          TextSpan(
            children: [
              // 已定稿 / 已确认的文字：正常颜色
              TextSpan(
                text: confirmed,
                style: TextStyle(color: scheme.onSurface),
              ),
              // 还没确认的尾巴：淡一点，让用户知道这段还可能被改写
              if (pending.isNotEmpty)
                TextSpan(
                  text: pending,
                  style: TextStyle(
                    color: scheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
            ],
          ),
          style: TextStyle(
            fontSize: 15,
            height: 1.6,
            color: scheme.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _buildControls(RecorderState state) {
    if (_saving) {
      return SizedBox(
        height: 64,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Text(_sttProgress ?? 'Saving…'),
            ],
          ),
        ),
      );
    }

    switch (state) {
      case RecorderState.idle:
        return _BigButton(
          label: tr('Start recording'),
          icon: Icons.mic,
          onPressed: _onStart,
        );
      case RecorderState.recording:
        // 暂停 / 停止：两个等宽槽位，圆心和文字都严格对齐
        return _TwoButtons(
          left: _ControlSpec(
            label: tr('Pause'),
            icon: Icons.pause_rounded,
            onPressed: _onPause,
          ),
          right: _ControlSpec(
            label: tr('Stop'),
            icon: Icons.stop_rounded,
            onPressed: _onStop,
            filled: true,
          ),
        );
      case RecorderState.paused:
        return _TwoButtons(
          left: _ControlSpec(
            label: tr('Resume'),
            icon: Icons.play_arrow_rounded,
            onPressed: _onResume,
          ),
          right: _ControlSpec(
            label: tr('Stop'),
            icon: Icons.stop_rounded,
            onPressed: _onStop,
            filled: true,
          ),
        );
      case RecorderState.finished:
        return const SizedBox(height: 64);
    }
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.text,
    required this.color,
    required this.onColor,
  });

  final String text;
  final Color color;
  final Color onColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.info_outline, size: 15, color: onColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              style: TextStyle(fontSize: 12, height: 1.4, color: onColor),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.state, required this.saving});

  final RecorderState state;
  final bool saving;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    late final String text;
    late final Color color;

    if (saving) {
      text = 'Saving';
      color = scheme.primary;
    } else {
      switch (state) {
        case RecorderState.idle:
          text = 'Ready';
          color = scheme.outline;
        case RecorderState.recording:
          text = 'Recording · live transcript';
          color = scheme.error;
        case RecorderState.paused:
          text = 'Paused';
          color = scheme.tertiary;
        case RecorderState.finished:
          text = 'Finished';
          color = scheme.primary;
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(text, style: TextStyle(fontSize: 13, color: color)),
        ],
      ),
    );
  }
}

class _ControlSpec {
  const _ControlSpec({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.filled = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool filled;
}

/// 暂停 / 停止这排按钮：两个等宽槽位，圆形按钮尺寸固定，
/// 圆心落在同一条水平线上，标签也居中对齐。
class _TwoButtons extends StatelessWidget {
  const _TwoButtons({required this.left, required this.right});

  final _ControlSpec left;
  final _ControlSpec right;

  static const double _slotWidth = 112;
  static const double _diameter = 76;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(width: _slotWidth, child: _button(context, left)),
          const SizedBox(width: 28),
          SizedBox(width: _slotWidth, child: _button(context, right)),
        ],
      ),
    );
  }

  Widget _button(BuildContext context, _ControlSpec spec) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: _diameter,
          height: _diameter,
          child: spec.filled
              ? FilledButton(
                  onPressed: spec.onPressed,
                  style: FilledButton.styleFrom(
                    shape: const CircleBorder(),
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                    padding: EdgeInsets.zero,
                  ),
                  child: Icon(spec.icon, size: 34),
                )
              : OutlinedButton(
                  onPressed: spec.onPressed,
                  style: OutlinedButton.styleFrom(
                    shape: const CircleBorder(),
                    padding: EdgeInsets.zero,
                    side: BorderSide(color: scheme.outlineVariant, width: 1.5),
                    foregroundColor: scheme.onSurface,
                  ),
                  child: Icon(spec.icon, size: 34),
                ),
        ),
        const SizedBox(height: 10),
        Text(
          spec.label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _BigButton extends StatelessWidget {
  const _BigButton({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 60,
      child: FilledButton.icon(
        onPressed: onPressed,
        icon: Icon(icon),
        label: Text(label, style: const TextStyle(fontSize: 17)),
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
    );
  }
}
