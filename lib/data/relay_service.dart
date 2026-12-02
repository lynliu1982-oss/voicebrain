/// 和服务器打交道：查本周次数、翻译拒绝原因。
///
/// 规则（用户定稿）：
/// - 次数只认服务器返回的数字；本地不存、不数、不兜底
/// - 服务器没返回数字 → 界面显示「同步中」，请求照发
/// - 放行与拦截由服务器判，本地不判「用完了」
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'attest_service.dart';
import 'server_config.dart';

/// 服务器给的这一周数字
class QuotaSnapshot {
  const QuotaSnapshot({required this.remaining, this.limit});

  /// 本周还剩几次；服务器没给就是 null
  final int? remaining;

  /// 本周上限（服务器给了就用它显示）
  final int? limit;
}

/// 服务器对 AI 请求的拒绝原因
enum RelayDeny {
  quotaExceeded,
  subscriptionRequired,
  unknownDevice,
  invalidAttest,
  unauthorized,
  other,
}

class RelayService {
  RelayService._();

  static final RelayService instance = RelayService._();

  /// 上一次查额度的失败原因（界面要显示卡在哪一步，不能一直「同步中」）
  static String? lastError;

  /// 问服务器这张证明本周还剩几次。
  ///
  /// 只认 remaining；拉不到返回 null，并把原因写进 lastError，本地什么都不算。
  Future<QuotaSnapshot?> fetchQuota() async {
    lastError = null;
    final keyId = await DeviceAttestService.instance.registeredKeyId();
    if (keyId == null) {
      lastError = 'no key in keychain';
      return null;
    }
    try {
      final resp = await http.get(
        Uri.parse('$serverBaseUrl/v1/device/quota'),
        headers: {'X-Attest-Key-Id': keyId},
      ).timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) {
        final code = errorCodeOf(utf8.decode(resp.bodyBytes, allowMalformed: true));
        lastError = 'http ${resp.statusCode} ${code ?? ''}'.trim();
        debugPrint('quota fetch failed: ${resp.statusCode} $code');
        // 服务器不认识这台设备：清本机登记，下次开机重新备案
        if (code == 'unknown_device') {
          await DeviceAttestService.instance.forgetRegistration();
        }
        return null;
      }
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is! Map) {
        lastError = 'body not a map';
        return null;
      }
      final left = _pickInt(decoded, const ['remaining']);
      if (left == null) lastError = 'no remaining field';
      return QuotaSnapshot(
        remaining: left,
        limit: _pickInt(decoded, const ['weekly_quota', 'limit']),
      );
    } catch (e) {
      lastError = 'network: $e';
      debugPrint('quota fetch error: $e');
      return null;
    }
  }

  static int? _pickInt(Map<dynamic, dynamic> j, List<String> keys) {
    for (final k in keys) {
      final v = j[k];
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) {
        final n = int.tryParse(v);
        if (n != null) return n;
      }
    }
    return null;
  }

  /// 从 401/403 的响应体里取错误码
  static String? errorCodeOf(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map) {
        final c = j['code'];
        if (c is String) return c;
        final e = j['error'];
        if (e is Map && e['code'] is String) return e['code'] as String;
      }
    } catch (_) {}
    return null;
  }

  /// AI 请求被服务器拒绝时，把错误码翻成判定
  static RelayDeny classify(String? code) {
    switch (code) {
      case 'quota_exceeded':
        return RelayDeny.quotaExceeded;
      case 'subscription_required':
      case 'trial_expired':
        return RelayDeny.subscriptionRequired;
      case 'unknown_device':
      case 'unattested':
        return RelayDeny.unknownDevice;
      case 'invalid_attestation':
      case 'attestation_invalid':
        return RelayDeny.invalidAttest;
      case 'unauthorized':
      case 'invalid_token':
        return RelayDeny.unauthorized;
      default:
        return RelayDeny.other;
    }
  }
}
