/// 设备钥匙：服务器发行的每设备钥匙（替代 App Attest）。
///
/// 规则（用户定稿）：
/// - 开机先看钥匙串：有钥匙直接用，不再登记
/// - 没钥匙：拿固定口令找服务器登记一次，服务器发一把钥匙，存进钥匙串
/// - 聊天 / 查额度：Authorization: Bearer <设备钥匙>
/// - 服务器回 unknown_device：清掉本地钥匙，重新登记一次（只重试一次）
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'server_config.dart';

/// 登记门：固定口令，只在登记时用一次。
/// 换口令要发新版 App 并同时改服务器。
/// 口令不进代码仓库（仓库公开）：编译时由外部注入，见 CI 的 APP_SECRET。
const String kAppSecret =
    String.fromEnvironment('APP_SECRET', defaultValue: '');

class DeviceKeyService {
  DeviceKeyService._();

  static final DeviceKeyService instance = DeviceKeyService._();

  static const MethodChannel _channel = MethodChannel('voicebrain/device_key');

  /// 单飞：同一时刻只允许一次登记
  Future<bool>? _inflight;

  /// 本次运行是否已经因 unknown_device 重新登记过（只重试一次）
  bool _reRegistered = false;

  /// 最近一次失败的原因（只给测试页显示，日志只打钥匙前 8 位）
  static String? lastError;

  bool get _isIos => !kIsWeb && Platform.isIOS;

  /// 本机存的设备钥匙。没有就返回 null。不联网。
  Future<String?> deviceKey() async {
    if (!_isIos) return null;
    try {
      final key = await _channel.invokeMethod<String>('read');
      if (key == null || key.isEmpty) return null;
      return key;
    } catch (_) {
      return null;
    }
  }

  /// 日志只打前 8 位
  static String mask(String? key) =>
      key == null || key.length < 8 ? '(无)' : '${key.substring(0, 8)}…';

  /// 开机调用一次：没有钥匙就去登记。
  ///
  /// 返回 true = 现在有钥匙；false = 本次没有（不循环）。
  Future<bool> ensureRegistered() {
    return _inflight ??= _register().whenComplete(() => _inflight = null);
  }

  Future<bool> _register() async {
    lastError = null;
    if (!_isIos) return false;

    final existing = await deviceKey();
    if (existing != null) return true;

    if (kAppSecret.isEmpty) {
      lastError = 'build has no APP_SECRET';
      return false;
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final resp = await http
            .post(
              Uri.parse('$serverBaseUrl/v1/device/register'),
              headers: {
                'X-App-Secret': kAppSecret,
                'Content-Type': 'application/json',
              },
              body: '{}',
            )
            .timeout(const Duration(seconds: 20));

        final code = resp.statusCode;
        if (code == 429 || code >= 500) {
          lastError = 'server busy $code';
          continue;
        }
        if (code == 403) {
          lastError = 'register 403 ${_errorCode(resp.bodyBytes) ?? ''}'.trim();
          return false;
        }
        if (code != 200) {
          lastError = 'register $code ${_errorCode(resp.bodyBytes) ?? ''}'.trim();
          return false;
        }

        final j = _decode(resp.bodyBytes);
        final key = j is Map ? j['device_key'] : null;
        if (key is! String || key.isEmpty) {
          lastError = 'server gave no device_key';
          return false;
        }

        try {
          await _channel.invokeMethod('write', {'key': key});
        } on PlatformException catch (e) {
          lastError = 'keychain write failed: ${e.code}';
          return false;
        }
        debugPrint('device key registered: ${mask(key)}');
        return true;
      } catch (e) {
        lastError = 'register error: $e';
        debugPrint('device key register error: $e');
      }
    }
    lastError ??= 'server gave no answer';
    return false;
  }

  /// 调 AI / 查额度时带的请求头。
  ///
  /// 没有钥匙、或这次登记不成功就返回 null，调用方按「未登记」拦住。
  Future<Map<String, String>?> authHeaders() async {
    var key = await deviceKey();
    if (key == null) {
      await ensureRegistered();
      key = await deviceKey();
    }
    if (key == null) {
      lastError ??= 'no device key';
      return null;
    }
    lastError = null;
    return {'Authorization': 'Bearer $key'};
  }

  /// 服务器说「不认识这把钥匙」时调用：清掉本地钥匙，重新登记一次。
  /// 一次运行只做一次，避免反复折腾。
  Future<void> forgetRegistration() async {
    if (_reRegistered) return;
    _reRegistered = true;
    try {
      await _channel.invokeMethod('clear');
      debugPrint('device key: server forgot this device, local key cleared');
    } catch (e) {
      debugPrint('device key: clear failed $e');
    }
    // 清完立刻重新登记，手机不能空着钥匙等到下次开机
    await ensureRegistered();
  }

  /// 调试用：丢掉本机设备钥匙（只在带开发者工具的测试包里挂入口）
  Future<void> debugReset() async {
    try {
      await _channel.invokeMethod('clear');
    } catch (_) {}
  }

  /// 供设置页显示：这台机器现在有没有设备钥匙
  Future<bool> isRegistered() async {
    if (!_isIos) return false;
    return (await deviceKey()) != null;
  }

  String? _errorCode(List<int> bytes) {
    final j = _decode(bytes);
    if (j is Map && j['error'] is Map) {
      final c = (j['error'] as Map)['code'];
      if (c is String) return c;
    }
    if (j is Map && j['code'] is String) return j['code'] as String;
    return null;
  }

  Object? _decode(List<int> bytes) {
    try {
      return jsonDecode(utf8.decode(bytes));
    } catch (_) {
      return null;
    }
  }
}
