/// 离线语音识别包（语言资源）的准备状态机。
///
/// 背景：苹果 iOS 26 的端侧识别（SpeechTranscriber）用的不是「设置→键盘→听写」
/// 那份系统模型，必须由 App 自己经 AssetInventory 下载，几百兆，只能下一次。
///
/// 以前的坑：下载发生在「按下录音那一刻」，而那一刻为了把麦克风交给原生识别，
/// 普通录音已经被停掉了 —— 结果界面显示在录、麦克风其实空着，下载那几分钟
/// 说的话一个字都没进文件。
///
/// 现在的规则（用户定的）：
///   1) 冷启动就判定装没装；没装就直接开始下（后台，不挡人逛列表）
///   2) 没装完就点录音 → 弹框「离线语音识别包正在下载」+ 进度条，挡住录音
///   3) 装完才放行录音；已装过的不再重复下载
library;

import '../../i18n/strings.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import 'speech_analyzer_transcriber.dart';

enum SpeechAssetPhase {
  /// 还没查过
  idle,

  /// 正在确认语言和是否已安装
  checking,

  /// 正在下载
  downloading,

  /// 已就绪，可以录音
  ready,

  /// 下载失败
  failed,
}

class SpeechAssetService extends ChangeNotifier {
  SpeechAssetService._();

  static final SpeechAssetService instance = SpeechAssetService._();

  SpeechAssetPhase _phase = SpeechAssetPhase.idle;
  double _fraction = 0;
  String? _localeId;
  String _detail = '';
  bool _started = false;
  StreamSubscription<Map<String, dynamic>>? _sub;

  SpeechAssetPhase get phase => _phase;
  double get fraction => _fraction;
  String? get localeId => _localeId;
  String get detail => _detail;

  bool get ready => _phase == SpeechAssetPhase.ready;
  bool get busy =>
      _phase == SpeechAssetPhase.checking ||
      _phase == SpeechAssetPhase.downloading;

  /// 冷启动调用一次：查语言 → 查是否已装 → 没装就下。
  ///
  /// 重复调用无副作用（不会重复下载）。
  Future<void> start() async {
    if (_started) return;
    _started = true;

    final bridge = SpeechAnalyzerBridge();
    if (!await bridge.isSupported()) {
      // 老系统/安卓：走别的引擎，不涉及这套资源
      _phase = SpeechAssetPhase.ready;
      notifyListeners();
      return;
    }

    _sub ??= bridge.assetProgressStream().listen(_onEvent, onError: (_) {});

    String locale;
    try {
      locale = await bridge.pickLocale();
    } catch (e) {
      _phase = SpeechAssetPhase.failed;
      _detail = 'This device language is not supported by Apple speech';
      notifyListeners();
      return;
    }
    _localeId = locale;

    // 先只读确认：装了就立刻 ready，绝不重复下载
    if (await bridge.assetInstalled(locale)) {
      _phase = SpeechAssetPhase.ready;
      notifyListeners();
      return;
    }

    _phase = SpeechAssetPhase.checking;
    _fraction = 0;
    notifyListeners();

    final ok = await bridge.prepareAssets(locale);
    if (ok) {
      _phase = SpeechAssetPhase.ready;
      _fraction = 1;
    } else {
      _phase = SpeechAssetPhase.failed;
      _detail = 'The offline speech pack was not downloaded. Check your connection and retry.';
    }
    notifyListeners();
  }

  void _onEvent(Map<String, dynamic> e) {
    final phase = '${e['phase'] ?? ''}';
    final f = e['fraction'];
    if (f is num) _fraction = f.toDouble().clamp(0.0, 1.0);

    switch (phase) {
      case 'checking':
        if (_phase != SpeechAssetPhase.downloading) {
          _phase = SpeechAssetPhase.checking;
        }
        break;
      case 'downloading':
        _phase = SpeechAssetPhase.downloading;
        break;
      case 'ready':
        _phase = SpeechAssetPhase.ready;
        _fraction = 1;
        break;
      case 'failed':
        _phase = SpeechAssetPhase.failed;
        _detail = 'Offline speech pack download failed. Check your connection and retry.';
        break;
      default:
        return;
    }
    notifyListeners();
  }

  /// 失败后重来一次
  Future<void> retry() async {
    if (busy) return;
    _phase = SpeechAssetPhase.idle;
    _fraction = 0;
    _detail = '';
    notifyListeners();
    await start();
  }

  /// 录音前的闸门：没装好就弹框挡住，装完才返回 true。
  ///
  /// 返回 false 表示用户不想等、关掉了框，调用方应放弃进录音页。
  Future<bool> ensureReadyForRecording(BuildContext context) async {
    if (ready) return true;

    // 还没查过就先查（例如冷启动检查失败过）
    if (_phase == SpeechAssetPhase.idle || _phase == SpeechAssetPhase.failed) {
      if (_phase == SpeechAssetPhase.idle) {
        unawaited(start());
      } else {
        unawaited(retry());
      }
    }

    if (!context.mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _AssetDownloadDialog(),
    );
    return ok ?? false;
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

/// 「离线语音识别包正在下载」的进度框。装完自动关，放行录音。
class _AssetDownloadDialog extends StatefulWidget {
  const _AssetDownloadDialog();

  @override
  State<_AssetDownloadDialog> createState() => _AssetDownloadDialogState();
}

class _AssetDownloadDialogState extends State<_AssetDownloadDialog> {
  final _svc = SpeechAssetService.instance;
  bool _popped = false;

  @override
  void initState() {
    super.initState();
    _svc.addListener(_onChange);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onChange());
  }

  @override
  void dispose() {
    _svc.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    if (_svc.ready && !_popped) {
      _popped = true;
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final failed = _svc.phase == SpeechAssetPhase.failed;
    final pct = (_svc.fraction * 100).clamp(0, 100).toStringAsFixed(0);

    return AlertDialog(
      title: Text(failed ? 'Download failed' : 'Downloading offline speech pack'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (failed)
            Text(_svc.detail.isEmpty
                ? 'Check your connection and try again'
                : _svc.detail)
          else ...[
            LinearProgressIndicator(
              value: _svc.fraction <= 0 ? null : _svc.fraction,
              minHeight: 6,
            ),
            const SizedBox(height: 12),
            Text('$pct%',
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Text(
              'Download once. After that, all recognition runs on this device with no network.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
      actions: failed
          ? [
              TextButton(
                onPressed: () {
                  _popped = true;
                  Navigator.of(context).pop(false);
                },
                child: Text(tr('Cancel')),
              ),
              TextButton(
                onPressed: () => _svc.retry(),
                child: const Text('Retry'),
              ),
            ]
          : [
              TextButton(
                onPressed: () {
                  _popped = true;
                  Navigator.of(context).pop(false);
                },
                child: const Text('Later'),
              ),
            ],
    );
  }
}
