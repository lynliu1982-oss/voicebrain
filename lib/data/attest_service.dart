/// 设备登记：本机钥匙对 + 苹果盖章证明（App Attest）。
///
/// 规则（用户定稿）：
/// - 第一次开机：芯片生成钥匙对 → 找苹果换证明 → 交服务器备案 → 成功才存
/// - 失败不重试、不循环；本次按「未登记」走，下次开机自动再试一次
/// - 以后每次开机：只读已有证明，不联网、不找苹果、不备案
/// - 同一时刻只允许一次登记请求，绝不覆盖已有证明
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'server_config.dart';

class DeviceAttestService {
  DeviceAttestService._();

  static final DeviceAttestService instance = DeviceAttestService._();

  static const MethodChannel _channel = MethodChannel('voicebrain/attest');

  /// 单飞：同一时刻只允许一次登记
  Future<bool>? _inflight;

  bool get _isIos => !kIsWeb && Platform.isIOS;

  /// 已备案的证明（keyId）。没有就返回 null。不联网。
  ///
  /// 备案标记跟证明一起存在钥匙串里，卸载重装不丢，
  /// 重装后不会拿一把已备过案的钥匙再去找苹果盖第二次。
  Future<String?> registeredKeyId() async {
    if (!_isIos) return null;
    try {
      final id = await _channel.invokeMethod<String>('registeredKeyId');
      if (id == null || id.isEmpty) return null;
      return id;
    } catch (_) {
      return null;
    }
  }

  /// 冷启动调用一次：没有证明就去登记。
  ///
  /// 返回 true = 现在能用 AI；false = 本次按未登记走（不重试、不循环）。
  Future<bool> ensureRegistered() {
    return _inflight ??= _register().whenComplete(() => _inflight = null);
  }

  Future<bool> _register() async {
    // 已有证明：直接读出来用，不联网、不找苹果、不备案
    if (await registeredKeyId() != null) return true;
    if (!_isIos) return false;

    try {
      final supported =
          await _channel.invokeMethod<bool>('supported') ?? false;
      if (!supported) return false;

      var keyId = await _channel.invokeMethod<String>('keyId');
      if (keyId == null || keyId.isEmpty) {
        keyId = await _channel.invokeMethod<String>('generateKey');
      }
      if (keyId == null || keyId.isEmpty) return false;

      final challenge = await fetchChallenge();
      if (challenge == null) return false;

      final attestation = await _channel.invokeMethod<String>('attest', {
        'keyId': keyId,
        'challenge': challenge,
      });
      if (attestation == null || attestation.isEmpty) return false;

      final resp = await http
          .post(
            Uri.parse('$serverBaseUrl/v1/device/attest'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'key_id': keyId,
              'attestation': attestation,
              'challenge': challenge,
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (resp.statusCode != 200) {
        debugPrint('attest register failed: ${resp.statusCode}');
        return false;
      }
      await _channel.invokeMethod('markRegistered');
      return true;
    } catch (e) {
      debugPrint('attest register error: $e');
      return false;
    }
  }

  /// 找服务器要一个一次性随机串（盖证明 / 盖请求都要它）
  Future<String?> fetchChallenge() async {
    try {
      final resp = await http
          .get(Uri.parse('$serverBaseUrl/v1/device/challenge'))
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(resp.bodyBytes));
      if (j is! Map) return null;
      final c = j['challenge'];
      return c is String && c.isNotEmpty ? c : null;
    } catch (e) {
      debugPrint('challenge fetch failed: $e');
      return null;
    }
  }

  /// 调 AI 前给请求内容盖章，返回要带的请求头。
  ///
  /// 没有证明、或这次盖不出来（离线 / 通道异常）就返回 null，
  /// 调用方直接按「未登记」拦住，不许用别的方式放行。
  Future<Map<String, String>?> signHeaders(String body) async {
    final keyId = await registeredKeyId();
    if (keyId == null) return null;
    final challenge = await fetchChallenge();
    if (challenge == null) return null;
    try {
      final signed = await _channel.invokeMapMethod<String, dynamic>('assert', {
        'keyId': keyId,
        'challenge': challenge,
        'payload': body,
      });
      if (signed == null) return null;
      final assertion = signed['assertion'] as String?;
      final hash = signed['hash'] as String?;
      if (assertion == null || assertion.isEmpty) return null;
      return {
        'X-Attest-Key-Id': keyId,
        'X-Attest-Challenge': challenge,
        'X-Attest-Assertion': assertion,
        if (hash != null) 'X-Attest-Client-Data-Hash': hash,
      };
    } catch (e) {
      debugPrint('assert failed: $e');
      return null;
    }
  }

  /// 调试用：丢掉本机证明（只在带开发者工具的测试包里挂入口）
  Future<void> debugReset() async {
    try {
      await _channel.invokeMethod('clear');
    } catch (_) {}
  }

  /// 供设置页显示：这台机器现在能不能用 AI（仅看登记，不看会员）
  Future<bool> isRegistered() async {
    if (!_isIos) return false;
    return (await registeredKeyId()) != null;
  }
}
