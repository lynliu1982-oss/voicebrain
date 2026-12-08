/// 【诊断专用】Android 原生语音识别能力检查。
///
/// 直接通过 MethodChannel 调 Android 原生 SpeechRecognizer 做只读探测：
/// 不改动录音 / 转写主流程，不动 iOS。
///
/// 对应检查项：
///   A isRecognitionAvailable
///   B isOnDeviceRecognitionAvailable（API 31+）
///   C RECORD_AUDIO 清单声明 / 运行时授权
///   D RecognitionService 能否查询到（Android 11+ 可见性）
///   E 能否创建普通 SpeechRecognizer
///   F 系统识别服务支持的语言列表
///   G 是否含 zh-CN
///   H 真实起识别，收回调与错误码（普通在线 / 端侧离线分开跑）
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import '../../../i18n/ttext.dart';
import 'package:flutter/services.dart';

class AndroidAsrDiagnosticsPage extends StatefulWidget {
  const AndroidAsrDiagnosticsPage({super.key});

  @override
  State<AndroidAsrDiagnosticsPage> createState() =>
      _AndroidAsrDiagnosticsPageState();
}

class _AndroidAsrDiagnosticsPageState
    extends State<AndroidAsrDiagnosticsPage> {
  static const _channel = MethodChannel('voicebrain/asr_diagnostics');

  bool _running = false;
  String _status = '尚未运行';
  Map<String, dynamic>? _report;
  final _liveLog = <String>[];

  bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

  void _appendLive(String line) {
    if (!mounted) return;
    final t = DateTime.now();
    final ts = '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}:'
        '${t.second.toString().padLeft(2, '0')}';
    setState(() => _liveLog.insert(0, '[$ts] $line'));
  }

  Future<void> _ensurePermission() async {
    if (!_isAndroid) return;
    setState(() => _status = '请求录音权限…');
    try {
      final granted =
          await _channel.invokeMethod<bool>('ensureRecordPermission') ?? false;
      _appendLive('录音权限 granted=$granted');
      setState(() => _status = granted ? '录音权限已授权' : '录音权限未授权');
      if (!granted) {
        _appendLive('提示：拒绝授权后可去系统设置里手动打开（右上角按钮）');
      }
    } on PlatformException catch (e) {
      _appendLive('权限请求失败：${e.code} ${e.message}');
    }
  }

  Future<void> _openAppSettings() async {
    if (!_isAndroid) return;
    await _channel.invokeMethod<bool>('openAppSettings');
  }

  Future<void> _run() async {
    if (!_isAndroid) return;
    setState(() {
      _running = true;
      _report = null;
      _liveLog.clear();
      _status = '正在探测系统识别服务…';
    });

    Timer? ticker;
    var seconds = 0;
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      seconds += 1;
      if (mounted) {
        setState(() => _status = '正在真实起识别测试，请对着手机说一句中文'
            '（已 $seconds 秒，最多约 50 秒）');
      }
    });

    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'runDiagnostics',
      );
      if (mounted) {
        setState(() {
          _report = raw == null ? null : Map<String, dynamic>.from(raw);
          _status = '诊断完成';
        });
        for (final l in (_report?['logs'] as List?) ?? const []) {
          _appendLive('$l');
        }
      }
    } on PlatformException catch (e) {
      _appendLive('诊断失败：${e.code} ${e.message}');
      if (mounted) setState(() => _status = '诊断失败');
    } catch (e) {
      _appendLive('诊断失败：$e');
      if (mounted) setState(() => _status = '诊断失败');
    } finally {
      ticker.cancel();
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _copyAll() async {
    final text = _buildReportText();
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制全部诊断结果')),
    );
  }

  // ─────────────────────────── 文本报告 ───────────────────────────

  String _buildReportText() {
    final r = _report;
    if (r == null) return _liveLog.join('\n');

    final b = StringBuffer();
    b.writeln('===== Android ASR 诊断报告 =====');
    b.writeln('生成时间: ${DateTime.now().toIso8601String()}');

    final dev = r['device'] as Map?;
    if (dev != null) {
      b.writeln('设备: ${dev['manufacturer']} ${dev['brand']} ${dev['model']}');
      b.writeln('系统: Android ${dev['release']} (API ${dev['sdkInt']})');
      b.writeln('应用: ${dev['packageName']} ${dev['appVersion'] ?? ''}');
    }
    b.writeln('');

    b.writeln('A. isRecognitionAvailable: ${r['A_isRecognitionAvailable']}');
    b.writeln('B. isOnDeviceRecognitionAvailable: '
        '${r['B_isOnDeviceRecognitionAvailable'] ?? '不适用(API<31)'}');
    b.writeln('C. RECORD_AUDIO 清单声明: ${r['C_permissionDeclared']} / '
        '运行时授权: ${r['C_permissionGranted']}');
    b.writeln('D. 查询到 RecognitionService 数量: '
        '${r['D_recognitionServiceCount']}');
    b.writeln('   系统默认识别服务: ${r['D_defaultService'] ?? '未设置'}');
    final services = r['D_services'] as List?;
    if (services != null) {
      for (final s in services) {
        final m = s as Map;
        b.writeln('   - ${m['component']} (${m['appLabel'] ?? ''}) '
            'enabled=${m['enabled']} exported=${m['exported']} '
            'permission=${m['permission']}');
      }
    }

    final langs = (r['F_languages'] as List?) ?? const [];
    b.writeln('F. 语言列表(${langs.length}): ${langs.join(', ')}');
    b.writeln('G. 中文条目: ${(r['G_zhLanguages'] as List?)?.join(', ') ?? '无'}'
        ' / 判定 zhSupported=${r['G_zhSupported']}');
    b.writeln('E. 能否创建普通 SpeechRecognizer: '
        '${r['E_canCreateRecognizer']}');
    b.writeln('');

    final tests = (r['H_tests'] as List?) ?? const [];
    b.writeln('H. 真实识别试验(${tests.length} 项)：');
    for (final t in tests) {
      final m = t as Map;
      b.writeln('   [${m['id']}] ${m['label']}');
      b.writeln('       语言=${m['language']} preferOffline=${m['preferOffline']} '
          '端侧=${m['onDevice']}');
      b.writeln('       结果=${m['summary']}');
      b.writeln('       事件=${(m['events'] as List?)?.join(' | ') ?? ''}');
      if (m['exception'] != null) {
        b.writeln('       异常=${m['exception']}');
      }
    }
    b.writeln('');

    final v = r['verdicts'] as Map?;
    if (v != null) {
      b.writeln('结论标签: ${(v['tags'] as List?)?.join(', ')}');
      b.writeln('错误码: ${(v['errorCodes'] as List?)?.map((e) => (e as Map)['name']).join(', ')}');
      b.writeln('命中成功=${v['anySuccess']} 超时=${v['anyTimeout']}');
      b.writeln('说明: ${v['hint']}');
    }
    b.writeln('');
    b.writeln('----- 原始日志 -----');
    for (final l in (r['logs'] as List?) ?? const []) {
      b.writeln(l);
    }
    return b.toString();
  }

  // ─────────────────────────── 界面 ───────────────────────────

  Widget _row(String label, String value, {bool warn = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(label,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          ),
          Expanded(
            child: Text(value,
                style: TextStyle(
                    fontSize: 12.5,
                    color: warn ? scheme.error : scheme.onSurface)),
          ),
        ],
      ),
    );
  }

  Widget _summaryCard() {
    final r = _report;
    if (r == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final tests = (r['H_tests'] as List?) ?? const [];
    final langs = (r['F_languages'] as List?) ?? const [];
    final v = r['verdicts'] as Map?;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row('A 系统可用', '${r['A_isRecognitionAvailable']}'),
            _row('B 端侧可用',
                '${r['B_isOnDeviceRecognitionAvailable'] ?? '不适用(API<31)'}'),
            _row('C 权限',
                '清单=${r['C_permissionDeclared']} / 授权=${r['C_permissionGranted']}',
                warn: r['C_permissionGranted'] != true),
            _row('D 识别服务', '${r['D_recognitionServiceCount']} 个'
                '（默认: ${r['D_defaultService'] ?? '未设置'}）'),
            _row('E 创建识别器', '${r['E_canCreateRecognizer']}'),
            _row('F 语言数', '${langs.length}'),
            _row('G 中文', '${(r['G_zhLanguages'] as List?)?.join(', ') ?? '无'}'
                '（判定: ${r['G_zhSupported']}）'),
            const Divider(height: 18),
            if (tests.isEmpty)
              const Text('H 未执行识别试验', style: TextStyle(fontSize: 12.5))
            else
              ...tests.map((t) {
                final m = t as Map;
                final failed = (m['errorCode'] != null) || (m['exception'] != null);
                return _row('[${m['id']}] ${m['label']}', '${m['summary']}',
                    warn: failed);
              }),
            if (v != null) ...[
              const Divider(height: 18),
              _row('结论', '${(v['tags'] as List?)?.join(', ')}'),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('${v['hint']}',
                    style: TextStyle(fontSize: 12, color: scheme.outline)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Android ASR 原生诊断'),
        actions: [
          IconButton(
            tooltip: '系统设置',
            onPressed: _isAndroid ? _openAppSettings : null,
            icon: const Icon(Icons.settings_applications_outlined),
          ),
        ],
      ),
      body: !_isAndroid
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('这个页面只用于 Android 设备诊断（iOS 不涉及）。'),
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _running ? null : _ensurePermission,
                              icon: const Icon(Icons.mic_none),
                              label: const Text('授权录音'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _running ? null : _run,
                              icon: const Icon(Icons.play_arrow),
                              label: const Text('运行诊断'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _report == null && _liveLog.isEmpty
                                  ? null
                                  : _copyAll,
                              icon: const Icon(Icons.copy_all_outlined),
                              label: const Text('复制全部'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          if (_running)
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          if (_running) const SizedBox(width: 8),
                          Expanded(
                            child: Text(_status,
                                style: TextStyle(
                                    fontSize: 12.5,
                                    color: _running
                                        ? scheme.primary
                                        : scheme.outline)),
                          ),
                          Text('日志 ${_liveLog.length} 行',
                              style: TextStyle(
                                  fontSize: 11.5, color: scheme.outline)),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                    children: [
                      _summaryCard(),
                      if (_report != null) const SizedBox(height: 12),
                      if (_liveLog.isNotEmpty)
                        Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('原始日志',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600)),
                                const SizedBox(height: 6),
                                for (final l in _liveLog)
                                  Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 1),
                                    child: Text(
                                      l,
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          fontFamily: 'monospace'),
                                    ),
                                  ),
                              ],
                            ),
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
