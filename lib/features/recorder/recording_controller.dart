/// 录音控制器 —— 录音与转写同步进行（iOS 26 苹果原生 SpeechAnalyzer）。
///
/// ## 这一版的架构变化
///
/// 旧流程：`record 插件录音` → 存成 m4a → 录完 → 读文件 → 整段识别。
/// 问题：长录音必须切片拼接，段与段之间漏字；用户录音时看不到文字。
///
/// 新流程（仅 iOS 26）：
///   原生 `SpeechAnalyzerBridge` 一次性接管麦克风：
///   同一路音频 → ① 写文件 ② 边喂给 SpeechAnalyzer 边出字。
///   Dart 侧订阅文字流，录音页就能实时显示。
///
/// ## 兜底
///
/// 非 iOS 26（安卓 / 老 iOS）系统不支持 SpeechAnalyzer，
/// 自动退回原来的 `record` 插件录音 + 录完再转（whisper）。
/// 这条路不影响录音本身能不能存下来。
///
/// 必须成立的验收项（沿用旧版）：
/// 1. 开始 / 暂停 / 继续 / 结束
/// 2. 暂停再继续，出来的是同一条录音、同一个音频文件
/// 3. 录音中杀进程，已写入的音频还在
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import '../../data/audio_store.dart';
import 'speech_analyzer_transcriber.dart';

/// 录音界面状态。
enum RecorderState {
  /// 还没开始
  idle,

  /// 正在录
  recording,

  /// 已暂停（不写文件，但这条录音没结束）
  paused,

  /// 已结束（正在保存/转写）
  finished,
}

class RecordingController extends ChangeNotifier {
  RecordingController({AudioRecorder? recorder})
      : _recorder = recorder ?? AudioRecorder();

  final AudioRecorder _recorder;
  final _bridge = SpeechAnalyzerBridge();

  RecorderState _state = RecorderState.idle;
  RecorderState get state => _state;

  /// 本次录音的文件名（开始时确定）
  String? _fileName;
  String? get fileName => _fileName;

  DateTime? _startedAt;
  DateTime? get startedAt => _startedAt;

  /// 是否走苹果原生流式引擎（决定用哪套开始/停止逻辑）
  bool _useNative = false;

  /// 当前识别出来的文字（已定稿 + 正在改的最后一句）
  String _liveFinal = '';
  String _liveVolatile = '';
  String get liveText => '$_liveFinal$_liveVolatile';

  /// 识别出的实时错误（如语言包缺失）
  String? get liveError => _bridge.lastError;

  /// 诊断信息：为什么没在用苹果原生识别。
  ///
  /// 用户实测"录音能听到但一个字都没转出来"，而代码里退回普通录音是**静默**的，
  /// 导致无从判断卡在哪一步。这里把每一步的结果记下来，直接显示在录音页上。
  final List<String> _diag = [];
  List<String> get diagnostics => List.unmodifiable(_diag);

  void _log(String s) {
    _diag.add(s);
    debugPrint('[ASR] $s');
    notifyListeners();
  }

  StreamSubscription<LiveTranscript>? _textSub;

  Duration _accumulated = Duration.zero;
  DateTime? _segmentStart;
  Timer? _ticker;

  Duration get elapsed {
    var total = _accumulated;
    final segStart = _segmentStart;
    if (segStart != null) {
      total += DateTime.now().difference(segStart);
    }
    return total;
  }

  String get elapsedLabel {
    final d = elapsed;
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  String get stateLabel {
    switch (_state) {
      case RecorderState.idle:
        return 'Ready';
      case RecorderState.recording:
        return 'Recording';
      case RecorderState.paused:
        return 'Paused';
      case RecorderState.finished:
        return 'Finished';
    }
  }

  // ─────────────────────── 开始 ───────────────────────

  /// 开始一段全新的录音。iOS 26 上同时开始转写。
  ///
  /// **先用普通录音立刻开录**，保证"点了就录"永远成立、不会再出现
  /// 「点了麦克风却停在开始按钮」的中间页；苹果原生识别在后台尝试，
  /// 成功就切过去，失败就保留普通录音并把原因显示出来。
  Future<bool> start() async {
    if (_state == RecorderState.recording) return true;
    if (_state == RecorderState.paused && _fileName != null) {
      return resume();
    }

    _diag.clear();

    final now = DateTime.now();
    final name = AudioStore.newFileName(now);
    final path = await AudioStore.instance.fullPath(name);

    // ① 先确保真的在录（这一步不能失败，否则用户点了没反应）
    try {
      if (!await _recorder.hasPermission()) {
        _log('Microphone permission denied');
        return false;
      }
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 128000,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: path,
      );
      _log('录音已开始');
    } catch (e) {
      _log('Recording failed to start: $e');
      return false;
    }

    _fileName = name;
    _startedAt = now;
    _accumulated = Duration.zero;
    _segmentStart = now;
    _liveFinal = '';
    _liveVolatile = '';
    _setState(RecorderState.recording);
    _startTicker();

    // ② 后台尝试苹果原生流式识别。成功就停掉普通录音，把麦克风交给它。
    unawaited(_upgradeToNative(path, name, now));

    return true;
  }

  /// 尝试切换到苹果原生识别。失败不影响已经开始的录音。
  Future<void> _upgradeToNative(String path, String name, DateTime startedAt) async {
    try {
      final supported = await _bridge.isSupported();
      _log(supported ? '设备支持苹果识别' : '设备不支持（系统低于 26）');
      if (!supported) return;

      final granted = await _bridge.requestPermission();
      _log(granted ? '语音识别权限已授权' : '语音识别权限未授予');
      if (!granted) return;

      // 诊断：把系统语言和苹果支持的语言原样打出来，方便定位匹配问题
      _log(await _bridge.describeLocales());

      final locale = await _bridge.pickLocale();
      _log('识别语言：$locale');

      // 停掉普通录音，把麦克风让给原生识别
      String segmentText = _liveFinal;
      await _recorder.stop();

      // 关键：苹果识别只是"后台升级"，它失败绝不能连累录音。
      // 所以停掉普通录音之后，只要苹果这一步没成功，立刻把普通录音接回来。
      try {
        await _bridge.start(path: path, locale: locale);
      } catch (e) {
        _log('苹果识别启动失败：$e');
        await _restartPlainRecorder(fallbackFrom: name);
        return;
      }

      _textSub?.cancel();
      var recvCount = 0;
      _textSub = _bridge.textStream.listen((t) {
        recvCount++;
        if (recvCount <= 3 || recvCount % 20 == 0) {
          _log('收到实时文字 #$recvCount：已定稿 ${t.finalized.length} 字，临时 ${t.volatileText.length} 字');
        }
        _liveFinal = segmentText + t.finalized;
        _liveVolatile = t.volatileText;
        notifyListeners();
      });

      _useNative = true;
      _fileName = name;
      _startedAt = startedAt;
      _log('苹果识别已启动');
      notifyListeners();
    } catch (e) {
      // 这一步失败发生在「还没停普通录音」之前，普通录音仍在正常写文件，不打断
      _log('苹果识别启动失败：$e');
    }
  }

  /// 苹果识别没起来时，把普通录音接回来，保证这段录音不会变成空文件。
  ///
  /// 普通录音不能往已结束的文件里续写，所以另开一个新文件；
  /// 之前那个只写了几百毫秒的半截文件删掉，避免留下空壳记录。
  Future<void> _restartPlainRecorder({String? fallbackFrom}) async {
    if (_state != RecorderState.recording) return;
    if (_useNative) return;

    // 普通录音本来就还在跑（说明没走到交接那一步），这次就不用管
    try {
      if (await _recorder.isRecording()) {
        _log('普通录音仍在进行，无需切回');
        return;
      }
    } catch (_) {}

    final now = DateTime.now();
    final newName = AudioStore.newFileName(now);
    final newPath = await AudioStore.instance.fullPath(newName);

    try {
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 128000,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: newPath,
      );
    } catch (e) {
      _log('切回普通录音也失败：$e');
      return;
    }

    _fileName = newName;
    _log('Fell back to plain recording (new file); live text is unavailable, transcription runs after stop');

    final old = fallbackFrom;
    if (old != null && old != newName) {
      try {
        await AudioStore.instance.delete(old);
      } catch (_) {}
    }
  }

  // ─────────────────────── 暂停 / 继续 ───────────────────────

  /// 暂停。
  ///
  /// 原生引擎没有真正的暂停：这里用「停止采集 + 停止计时」实现，
  /// 继续时会重新打开采集并**接着写同一个文件**。
  /// 注意：暂停期间的识别会中断，继续后重新开始识别内容（文字接在后面）。
  Future<void> pause() async {
    if (_state != RecorderState.recording) return;

    final segStart = _segmentStart;
    final segmentElapsed =
        segStart == null ? Duration.zero : DateTime.now().difference(segStart);

    try {
      if (_useNative) {
        await _bridge.pause();
      } else {
        await _recorder.pause();
      }
    } catch (e) {
      debugPrint('暂停失败: $e');
      _setState(RecorderState.recording);
      return;
    }

    _accumulated += segmentElapsed;
    _segmentStart = null;
    _stopTicker();
    _setState(RecorderState.paused);
  }

  /// 继续：接回同一条录音，继续往同一个文件写。
  Future<bool> resume() async {
    if (_state != RecorderState.paused) return false;
    try {
      if (_useNative) {
        // 原生引擎继续时文字由原生侧累积，这里直接跟着它显示即可
        _liveVolatile = '';
        _textSub?.cancel();
        _textSub = _bridge.textStream.listen((t) {
          _liveFinal = t.finalized;
          _liveVolatile = t.volatileText;
          notifyListeners();
        });
        final locale = await _bridge.pickLocale();
        final path = await AudioStore.instance.fullPath(_fileName!);
        await _bridge.start(path: path, locale: locale, append: true);
      } else {
        await _recorder.resume();
      }
    } catch (e) {
      debugPrint('继续录音失败: $e');
      return false;
    }
    _segmentStart = DateTime.now();
    _setState(RecorderState.recording);
    _startTicker();
    return true;
  }

  // ─────────────────────── 结束 ───────────────────────

  /// 结束录音。返回 (最终时长, 转录文字)。
  Future<({Duration duration, String text})?> stop() async {
    if (_state == RecorderState.idle || _state == RecorderState.finished) {
      return null;
    }
    final segStart = _segmentStart;
    if (segStart != null) {
      _accumulated += DateTime.now().difference(segStart);
    }
    _segmentStart = null;
    _stopTicker();

    var text = '';

    try {
      if (_useNative) {
        // 原生 stop 会等最后一句吐完才返回，所以结尾不会截断
        text = await _bridge.stop();
      } else {
        if (_state == RecorderState.paused) {
          try {
            await _recorder.resume();
          } catch (_) {}
        }
        await _recorder.stop();
      }
    } catch (e) {
      debugPrint('停止录音失败: $e');
    }

    await _textSub?.cancel();
    _textSub = null;

    _liveFinal = text;
    _liveVolatile = '';
    _setState(RecorderState.finished);
    return (duration: _accumulated, text: text);
  }

  // ─────────────────────── 清理 ───────────────────────

  Future<void> discard() async {
    final name = _fileName;
    _stopTicker();
    await _textSub?.cancel();
    _textSub = null;
    try {
      if (_useNative) {
        await _bridge.cancel();
      } else {
        await _recorder.stop();
      }
    } catch (_) {}
    if (name != null) {
      await AudioStore.instance.delete(name);
    }
    reset();
  }

  void reset() {
    _stopTicker();
    _state = RecorderState.idle;
    _fileName = null;
    _startedAt = null;
    _accumulated = Duration.zero;
    _segmentStart = null;
    _liveFinal = '';
    _liveVolatile = '';
    _useNative = false;
    notifyListeners();
  }

  Future<int> currentFileSize() async {
    final name = _fileName;
    if (name == null) return 0;
    final path = await AudioStore.instance.fullPath(name);
    final f = File(path);
    if (!await f.exists()) return 0;
    return f.length();
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      notifyListeners();
    });
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  void _setState(RecorderState s) {
    _state = s;
    notifyListeners();
  }

  @override
  void dispose() {
    _stopTicker();
    _textSub?.cancel();
    _recorder.dispose();
    _bridge.dispose();
    super.dispose();
  }
}

/// 目前只用来提示：文件是否真的落盘了。
String debugAudioPath(String dir, String name) => p.join(dir, name);
