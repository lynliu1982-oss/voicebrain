/// 音频播放条（详情页顶部）。
///
/// 录音 App 不能重听录音等于废了，所以这是必备件。
///
/// 功能：播放 / 暂停 / 拖动进度 / 显示 当前时间 与 总时长。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import '../../i18n/ttext.dart';
import 'package:just_audio/just_audio.dart';

import '../../data/audio_store.dart';

class AudioPlayerBar extends StatefulWidget {
  const AudioPlayerBar({super.key, required this.fileName});

  /// 音频文件名（不是完整路径）
  final String fileName;

  @override
  State<AudioPlayerBar> createState() => _AudioPlayerBarState();
}

class _AudioPlayerBarState extends State<AudioPlayerBar> {
  final _player = AudioPlayer();

  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  bool _ready = false;
  bool _playing = false;
  String? _error;

  /// 拖动进度时的临时位置（松手前不跟随播放进度）
  double? _dragValue;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<PlayerState>? _stateSub;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _stateSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final path = await AudioStore.instance.fullPath(widget.fileName);
      // 用户可能已经退出详情页，别再用已销毁的 State
      if (!mounted) return;

      if (!File(path).existsSync()) {
        setState(() => _error = 'Audio file is missing');
        return;
      }

      final d = await _player.setFilePath(path);
      if (!mounted) return;

      setState(() {
        _duration = d ?? Duration.zero;
        _ready = true;
      });

      _posSub = _player.positionStream.listen((p) {
        if (!mounted) return;
        // 拖动时不更新，避免进度条乱跳
        if (_dragValue != null) return;
        setState(() => _position = p);
      });

      _stateSub = _player.playerStateStream.listen((s) {
        if (!mounted) return;
        setState(() => _playing = s.playing);

        // 播放结束后回到开头
        if (s.processingState == ProcessingState.completed) {
          _player.pause();
          _player.seek(Duration.zero);
          if (mounted) setState(() => _position = Duration.zero);
        }
      });
    } catch (e) {
      debugPrint('Failed to load audio: $e');
      if (!mounted) return;
      setState(() => _error = 'Cannot play this recording');
    }
  }

  Future<void> _toggle() async {
    if (!_ready) return;
    try {
      if (_player.playing) {
        await _player.pause();
      } else {
        // 注意：play() 会一直等到播放结束才 resolve。
        // 这里刻意不 await，否则点一下按钮就会"卡住"到整段播完。
        unawaited(_player.play());
      }
    } catch (e) {
      debugPrint('Playback error: $e');
      if (!mounted) return;
      setState(() => _error = 'Cannot play this recording');
    }
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    if (_error != null) {
      return Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(Icons.volume_off_outlined, size: 18, color: scheme.outline),
            const SizedBox(width: 8),
            Text(_error!,
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          ],
        ),
      );
    }

    final total = _duration.inMilliseconds.toDouble();
    final max = total <= 0 ? 1.0 : total;
    final value = _dragValue ?? _position.inMilliseconds.toDouble().clamp(0.0, max);

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          // 播放/暂停
          IconButton.filled(
            onPressed: _ready ? _toggle : null,
            icon: _ready
                ? Icon(_playing ? Icons.pause : Icons.play_arrow)
                : const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
          ),
          const SizedBox(width: 4),
          // 进度条 + 时间
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 7),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 14),
                  ),
                  child: Slider(
                    value: value,
                    max: max,
                    onChanged: _ready
                        ? (v) => setState(() => _dragValue = v)
                        : null,
                    onChangeEnd: _ready
                        ? (v) async {
                            await _player.seek(
                              Duration(milliseconds: v.round()),
                            );
                            if (!mounted) return;
                            setState(() {
                              _dragValue = null;
                              _position =
                                  Duration(milliseconds: v.round());
                            });
                          }
                        : null,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _fmt(Duration(milliseconds: value.round())),
                        style: TextStyle(
                            fontSize: 11, color: scheme.onSurfaceVariant),
                      ),
                      Text(
                        _fmt(_duration),
                        style: TextStyle(
                            fontSize: 11, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
