/// 和中继服务器打交道：领设备令牌、验证苹果凭证。
///
/// 服务器是唯一账本：次数、试用到期都由它算。
/// 本地只存它返回的数字用来显示，不作为放行依据。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'subscription_service.dart';

/// 服务器给的设备信息
class RelayRegistration {
  const RelayRegistration({
    required this.token,
    this.trialStart,
    this.trialDays,
    this.weeklyQuota,
    this.weekStart,
  });

  final String token;
  final DateTime? trialStart;
  final int? trialDays;
  final int? weeklyQuota;
  final DateTime? weekStart;

  static RelayRegistration? fromJson(Map<String, dynamic> j) {
    final token = j['token'];
    if (token is! String || token.isEmpty) return null;
    return RelayRegistration(
      token: token,
      trialStart: _dt(j['trial_start']),
      trialDays: j['trial_days'] is int ? j['trial_days'] as int : null,
      weeklyQuota: j['weekly_quota'] is int ? j['weekly_quota'] as int : null,
      weekStart: _dt(j['week_start']),
    );
  }

  static DateTime? _dt(Object? v) {
    if (v is! String) return null;
    return DateTime.tryParse(v);
  }
}

/// 服务器对 AI 请求的拒绝原因
enum RelayDeny { quotaExceeded, trialExpired, unauthorized, other }

class RelayService {
  RelayService._();

  static final RelayService instance = RelayService._();

  static const baseUrl = 'https://voicebrain.duckdns.org';
  static const _channel = MethodChannel('voicebrain/storekit');

  static const _kToken = 'relay_token';
  static const _kTrialStart = 'relay_trial_start';
  static const _kTrialDays = 'relay_trial_days';
  static const _kQuota = 'relay_weekly_quota';
  static const _kWeekStart = 'relay_week_start';

  SharedPreferences? _prefs;

  Future<SharedPreferences> get _p async =>
      _prefs ??= await SharedPreferences.getInstance();

  /// 设备令牌。iOS 存钥匙串（重装抹不掉），其他平台回落到本地偏好。
  Future<String?> token() async {
    final p = await _p;
    if (!kIsWeb && Platform.isIOS) {
      try {
        final t = await _channel.invokeMethod<String>('deviceToken');
        if (t != null && t.isNotEmpty) {
          await p.setString(_kToken, t);
          return t;
        }
      } catch (_) {
        // 通道异常就走本地
      }
    }
    final local = p.getString(_kToken);
    return (local == null || local.isEmpty) ? null : local;
  }

  /// 没有令牌就去服务器领一个；领不到返回 null，调用方回落旧 key。
  Future<String?> ensureToken() async {
    final t = await token();
    if (t != null) return t;
    final reg = await register();
    return reg?.token;
  }

  /// 领令牌（服务器不发账号，只发一张牌）
  Future<RelayRegistration?> register() async {
    try {
      final resp = await http
          .post(
            Uri.parse('$baseUrl/v1/device/register'),
            headers: {'Content-Type': 'application/json'},
            body: '{}',
          )
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200) {
        debugPrint('register failed: ${resp.statusCode}');
        return null;
      }
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;
      final reg = RelayRegistration.fromJson(decoded);
      if (reg == null) return null;

      await _save(reg);
      return reg;
    } catch (e) {
      debugPrint('register error: $e');
      return null;
    }
  }

  Future<void> _save(RelayRegistration reg) async {
    final p = await _p;
    await p.setString(_kToken, reg.token);
    if (!kIsWeb && Platform.isIOS) {
      try {
        await _channel.invokeMethod('setDeviceToken', reg.token);
      } catch (_) {}
    }
    if (reg.trialStart != null) {
      await p.setInt(_kTrialStart, reg.trialStart!.millisecondsSinceEpoch);
    }
    if (reg.trialDays != null) await p.setInt(_kTrialDays, reg.trialDays!);
    if (reg.weeklyQuota != null) await p.setInt(_kQuota, reg.weeklyQuota!);
    if (reg.weekStart != null) {
      await p.setInt(_kWeekStart, reg.weekStart!.millisecondsSinceEpoch);
    }

    // 服务器口径直接覆盖本地口径：试用起点、周额度都以服务器为准
    await SubscriptionService.instance.applyServerPolicy(
      trialStartMs: reg.trialStart?.millisecondsSinceEpoch,
      trialDays: reg.trialDays,
      weeklyQuota: reg.weeklyQuota,
    );
  }

  /// 问服务器"本周已经用了几次"，拿回来覆盖本地数字。
  ///
  /// 服务器暂时没开专门的查询口子，就再试 /v1/models ——
  /// 那个接口本来就会查一遍额度，只要顺手把数字带回来就能用。
  /// 两处都拿不到就返回 false，界面继续用本地估算。
  Future<bool> refreshQuota() async {
    final t = await ensureToken();
    if (t == null) return false;

    for (final path in const ['/v1/device/quota', '/v1/models']) {
      try {
        final resp = await http.get(
          Uri.parse('$baseUrl$path'),
          headers: {'Authorization': 'Bearer $t'},
        ).timeout(const Duration(seconds: 15));
        if (resp.statusCode != 200) continue;
        final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
        if (decoded is! Map) continue;
        final used = _pickInt(decoded, const ['used', 'used_week', 'count']);
        if (used == null) continue;
        final limit =
            _pickInt(decoded, const ['limit', 'weekly_quota', 'quota']);
        await SubscriptionService.instance.applyServerUsage(
          used: used,
          limit: limit,
        );
        return true;
      } catch (e) {
        debugPrint('quota sync ($path) failed: $e');
      }
    }
    return false;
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

  /// 把苹果的签名交易交给服务器验；成功则服务器记下这家是付费用户。
  ///
  /// 返回 null = 验过了；返回字符串 = 失败原因（给界面用）。
  Future<String?> verifyApple(String jws) async {
    final t = await ensureToken();
    if (t == null) return 'No device token yet.';
    try {
      final resp = await http
          .post(
            Uri.parse('$baseUrl/v1/apple/verify'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $t',
            },
            // 字段名两边都带上，服务器认哪个都行
            body: jsonEncode({'jws': jws, 'signedTransactionInfo': jws}),
          )
          .timeout(const Duration(seconds: 25));
      if (resp.statusCode == 200) {
        await SubscriptionService.instance.setPro(true);
        return null;
      }
      final code = errorCodeOf(resp.body);
      return code ?? 'apple_verify_failed';
    } catch (e) {
      return e.toString();
    }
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

  /// AI 请求被服务器拒绝时，把错误码翻成人话
  static RelayDeny classify(String? code) {
    switch (code) {
      case 'quota_exceeded':
        return RelayDeny.quotaExceeded;
      case 'trial_expired':
      case 'subscription_required':
        return RelayDeny.trialExpired;
      case 'unauthorized':
      case 'invalid_token':
        return RelayDeny.unauthorized;
      default:
        return RelayDeny.other;
    }
  }
}
