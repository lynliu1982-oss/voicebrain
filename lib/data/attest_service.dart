/// 设备登记：本机钥匙对 + 苹果盖章证明（App Attest）。
///
/// 规则（用户定稿 + 第二次审批 B1/H1/H5）：
/// - 第一次开机：芯片生成钥匙对 → 找苹果换证明 → 交服务器备案
/// - 证明先存钥匙串（临时区）再上报；服务器没成功也保留，下次开机重投，不重新盖章
/// - 三个状态分开存：钥匙号 / 证明（含随机串）/ 已备案
/// - 是否跳过备案只看「已备案」；只有证明丢失或损坏才删钥匙重来
/// - 同一会话内对服务器失败最多重投一次，仍失败按「未登记」，不循环
/// - 调 AI 时不向服务器要随机串，直接对请求内容算摘要盖章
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

  /// 冷启动调用一次：没有备案就去登记。
  ///
  /// 返回 true = 现在能用 AI；false = 本次按「未登记」走（不循环）。
  Future<bool> ensureRegistered() {
    return _inflight ??= _register().whenComplete(() => _inflight = null);
  }

  Future<bool> _register() async {
    if (await registeredKeyId() != null) return true;
    if (!_isIos) return false;

    try {
      final supported =
          await _channel.invokeMethod<bool>('supported') ?? false;
      if (!supported) return false;

      // 之前盖过章但没报成功：证明还在临时区，直接重投，绝不重新盖章
      final pending =
          await _channel.invokeMapMethod<String, dynamic>('pending');
      if (pending != null) {
        if (await _submit(pending)) {
          await _channel.invokeMethod('markRegistered');
          await _channel.invokeMethod('clearPending');
          return true;
        }
        return false;
      }

      var keyId = await _channel.invokeMethod<String>('keyId');
      if (keyId == null || keyId.isEmpty) {
        keyId = await _channel.invokeMethod<String>('generateKey');
      }
      if (keyId == null || keyId.isEmpty) return false;

      var stamped = await _attest(keyId);
      if (stamped == null) {
        // 证明拿不到：可能这把钥匙在旧版本里已经盖过章。
        // 只有这种情况才删钥匙重新生成一把，随后再走一次完整流程。
        await _channel.invokeMethod('clearKey');
        keyId = await _channel.invokeMethod<String>('generateKey');
        if (keyId == null || keyId.isEmpty) return false;
        stamped = await _attest(keyId);
        if (stamped == null) return false;
      }

      // 先落盘再上报：证明丢了就再也拿不回来
      await _channel.invokeMethod('savePending', {
        'keyId': keyId,
        'attestation': stamped['attestation'],
        'nonce': stamped['nonce'],
      });

      if (await _submit({
        'key_id': keyId,
        'attestation': stamped['attestation'],
        'nonce': stamped['nonce'],
      })) {
        await _channel.invokeMethod('markRegistered');
        await _channel.invokeMethod('clearPending');
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('attest register error: $e');
      return false;
    }
  }

  /// 找苹果盖章。返回证明与本次随机串，失败返回 null。
  Future<Map<String, dynamic>?> _attest(String keyId) async {
    try {
      return await _channel.invokeMapMethod<String, dynamic>('attest', {
        'keyId': keyId,
      });
    } catch (e) {
      debugPrint('attest failed: $e');
      return null;
    }
  }

  /// 交给服务器备案。按应答字段判定，不看状态码；失败重投一次。
  Future<bool> _submit(Map<String, dynamic> payload) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final resp = await http
            .post(
              Uri.parse('$serverBaseUrl/v1/device/attest'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'key_id': payload['key_id'] ?? payload['keyId'],
                'attestation': payload['attestation'],
                'nonce': payload['nonce'],
                'platform': 'ios',
              }),
            )
            .timeout(const Duration(seconds: 20));
        if (resp.statusCode == 200) {
          final j = jsonDecode(utf8.decode(resp.bodyBytes));
          if (j is Map && j['registered'] == true) {
            final echoed = j['key_id'];
            final sent = payload['key_id'] ?? payload['keyId'];
            if (echoed is String && echoed.isNotEmpty && echoed != sent) {
              debugPrint('attest register: key_id mismatch');
              return false;
            }
            return true;
          }
          debugPrint('attest register: body not registered');
          return false;
        }
        debugPrint('attest register failed: ${resp.statusCode}');
      } catch (e) {
        debugPrint('attest submit error: $e');
      }
    }
    return false;
  }

  /// 调 AI 前给请求内容盖章，返回要带的请求头。
  ///
  /// 没有证明、或这次盖不出来（离线 / 通道异常）就返回 null，
  /// 调用方直接按「未登记」拦住，不许用别的方式放行。
  Future<Map<String, String>?> signHeaders(String body) async {
    final keyId = await registeredKeyId();
    if (keyId == null) return null;
    try {
      final signed = await _channel.invokeMapMethod<String, dynamic>('assert', {
        'keyId': keyId,
        'payload': body,
      });
      if (signed == null) return null;
      final assertion = signed['assertion'] as String?;
      final hash = signed['hash'] as String?;
      if (assertion == null || assertion.isEmpty) return null;
      return {
        'X-Attest-Key-Id': keyId,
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
