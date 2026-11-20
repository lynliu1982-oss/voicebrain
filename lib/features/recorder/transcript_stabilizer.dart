/// 把引擎的 partial / final 结果整理成「已确认 + 待确认」两段文字。
///
/// 解决的问题（老代码的直接赋值会踩到的坑）：
/// 1. **整段被改写**：partial 不是"往后追加"，引擎会重写整段
///    （"我想去北京" → "我想去背景" → "我想去北京玩"）。
///    直接把新文本映到屏幕上会来回跳；把它当追加又会出现重复字。
/// 2. **旧结果覆盖新结果**：final 快照可能晚到、乱序。这里拒绝"变短"的 final。
/// 3. **确认后仍要允许纠错**：确认只是"界面上不再抖"，不是"写死"。
///    后续 partial 若改写了已确认的部分，必须回退重算，而不是往上贴。
///
/// 因此内部状态拆成三段：
/// - [base]      引擎给出的 final 文本（权威，永不往后追加）
/// - [committed] 已经过了稳定窗口的 partial 尾巴
/// - [pending]   最新 partial 里还没被确认的部分
///
/// 对外暴露 [TranscriptView]：`confirmed`（可放心的部分）+ `pending`（还在变的部分）。
library;

import 'dart:async';

import 'transcript_mode.dart';

/// 当前应该显示的文字。
class TranscriptView {
  const TranscriptView({required this.confirmed, required this.pending});

  /// engine final + 已过稳定窗口的 partial
  final String confirmed;

  /// 还没确认的尾巴（稳定档不显示）
  final String pending;

  /// 拼起来的完整文字
  String get display => '$confirmed$pending';

  bool get isEmpty => display.trim().isEmpty;

  static const empty = TranscriptView(confirmed: '', pending: '');
}

/// 显示稳定器。纯 Dart，无 Flutter 依赖，可直接写单元测试。
class TranscriptStabilizer {
  TranscriptStabilizer({
    required TranscriptMode mode,
    required this.onChange,
    // 命名参数不能直接初始化私有字段，这里保持显式赋值
    // ignore: prefer_initializing_formals
  }) : _mode = mode;

  TranscriptMode _mode;
  TranscriptMode get mode => _mode;

  /// 状态变化时回调（已做去抖：内容没变不回调）
  final void Function(TranscriptView view) onChange;

  /// 引擎 final（权威文本，已包含整段历史）
  String _base = '';

  /// 过了稳定窗口的 partial 尾巴
  String _committed = '';

  /// 最新 partial 里未确认的部分
  String _pending = '';

  /// 上一次收到的 partial，用来判断"没变化就不重新计时"
  String _lastVolatile = '';

  Timer? _timer;

  /// 计时器代号：每次重新计时 +1，旧计时器醒来时发现自己过期就什么都不做
  int _epoch = 0;

  TranscriptView get view => TranscriptView(
        confirmed: '$_base$_committed',
        pending: _mode.showsPending ? _pending : '',
      );

  /// 切换模式：切到"即时"时把手上未确认的立刻确认掉。
  void setMode(TranscriptMode mode) {
    if (mode == _mode) return;
    _mode = mode;
    if (mode == TranscriptMode.immediate) {
      _commitNow(notify: true);
    } else {
      // 换到更慢的档位：未确认的部分保持未确认状态，重新开窗
      _restartTimer();
      onChange(view);
    }
  }

  /// 喂入一条引擎结果。
  ///
  /// [finalized] 引擎的 final 累积文本（**整段**，不是增量）
  /// [volatile]  当前还在变的那一段（同样是整段，会反复被改写）
  void ingest({required String finalized, required String volatile}) {
    var changed = false;

    // ── ① final：权威，整段替换；拒绝"变短"的旧快照 ──
    if (finalized != _base) {
      final stale = _base.startsWith(finalized) && finalized.length < _base.length;
      if (!stale) {
        _base = finalized;
        // final 已经覆盖了之前确认过的临时尾巴，清掉，避免同一句出现两遍
        _committed = '';
        _pending = '';
        _lastVolatile = '';
        _cancelTimer();
        changed = true;
      }
    }

    // ── ② partial：判断是"往后长"还是"整段被改写" ──
    if (volatile != _lastVolatile) {
      _lastVolatile = volatile;
      changed = true;

      if (volatile.isEmpty) {
        _pending = '';
        _cancelTimer();
      } else if (_committed.isNotEmpty && volatile.startsWith(_committed)) {
        // 在已确认的部分后面继续长 → 只把新增的部分记为待确认
        _pending = volatile.substring(_committed.length);
        _restartTimer();
      } else if (_committed.isEmpty) {
        _pending = volatile;
        _restartTimer();
      } else {
        // 整段被改写：回退已确认的尾巴，用新结果**替换**（绝不追加）
        _committed = '';
        _pending = volatile;
        _restartTimer();
      }
    }

    if (changed) onChange(view);
  }

  /// 稳定窗口到点：把待确认的部分转成已确认。
  void _restartTimer() {
    _cancelTimer();
    final window = _mode.stableWindow;
    if (window == Duration.zero) {
      _commitNow(notify: false);
      return;
    }
    final epoch = ++_epoch;
    _timer = Timer(window, () {
      if (epoch != _epoch) return; // 期间又来过新结果，这次作废
      _commitNow(notify: true);
    });
  }

  void _commitNow({required bool notify}) {
    if (_pending.isEmpty) return;
    _committed = '$_committed$_pending';
    _pending = '';
    _cancelTimer();
    if (notify) onChange(view);
  }

  void _cancelTimer() {
    _epoch++;
    _timer?.cancel();
    _timer = null;
  }

  /// 新一次录音开始前清空。
  void reset() {
    _cancelTimer();
    _base = '';
    _committed = '';
    _pending = '';
    _lastVolatile = '';
  }

  void dispose() {
    _cancelTimer();
  }
}
