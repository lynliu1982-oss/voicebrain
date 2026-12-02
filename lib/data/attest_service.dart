/// 设备登记：本机钥匙对 + 苹果盖章证明（App Attest）。
///
/// 规则（用户定稿 + 第二次审批 B1/H1/H5 + 第三次审批建议）：
/// - 第一次开机：芯片生成钥匙对 → 找苹果换证明 → 交服务器备案
/// - 证明先存钥匙串（临时区）再上报；服务器没成功也保留，下次开机重投，不重新盖章
/// - 两个状态分开存：钥匙号 / 证明（含随机串）
/// - 能不能用 AI 只看「有没有钥匙」；服务器认不认由 quota 200 或 unknown_device 决定
/// - 同一会话内对服务器失败最多重投一次，仍失败按「未登记」，不循环
/// - 服务器明确判「证明无效」（4xx）时，清掉证明与钥匙、重生成一把，
///   整个会话只重生成一次，避免「每开机重投同一份、永远登记不上」
/// - 调 AI 时不向服务器要随机串，直接对请求内容算摘要盖章
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'server_config.dart';

/// 备案结果三分：成功 / 本次没答复（可再投一次）/ 明确拒绝（证明无效）
enum _Verdict { ok, transient, invalid }

/// 服务器认不认这把钥匙的三分：认 / 明确不认 / 问不出来
enum _QuotaProbe { known, unknownDevice, unclear }

class DeviceAttestService {
  DeviceAttestService._();

  static final DeviceAttestService instance = DeviceAttestService._();

  static const MethodChannel _channel = MethodChannel('voicebrain/attest');

  /// 单飞：同一时刻只允许一次登记
  Future<bool>? _inflight;

  /// 本次运行是否已经「清钥匙重生成」过一次（防止死循环）
  bool _freshRetried = false;

  /// 最近一次登记失败的原因（只给测试页显示，正式判定不看它）
  static String? lastError;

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

  /// [freshKey] = 这把钥匙是刚换出来的，服务器肯定没备案过：
  /// 不用再去问服务器认不认识（问不到时会被当成"认识"而跳过备案），
  /// 直接盖章、备案，备案成功才算完。
  Future<bool> _register({bool freshKey = false}) async {
    lastError = null;
    if (!_isIos) return false;

    try {
      final supported =
          await _channel.invokeMethod<bool>('supported') ?? false;
      if (!supported) {
        lastError = 'App Attest not supported';
        return false;
      }

      // 0) 之前盖过章但没报成功：证明还在临时区，先重投，绝不重新盖章。
      // 这一步必须放在"问服务器认不认识"之前：没备案成功的钥匙，
      // 问不到答案时不能被当成已登记。
      final pending =
          await _channel.invokeMapMethod<String, dynamic>('pending');
      if (pending != null) {
        final verdict = await _submit(pending);
        if (verdict == _Verdict.ok) return _settle();
        // 服务器明确判无效：这把钥匙在服务器侧永远认不上。
        // 丢掉证明与钥匙，往下重新生成一把；整个会话只做一次。
        if (verdict != _Verdict.invalid || _freshRetried) {
          lastError = 'pending attestation rejected';
          return false;
        }
        _freshRetried = true;
        if (!await _rotateKey()) return false;
      } else {
        final existing = freshKey ? null : await registeredKeyId();
        if (existing != null) {
          // 有钥匙不等于服务器认：问一次服务器（本地不猜，避免两笔账不同步）
          final known = await _probeQuota(existing);
          if (known != _QuotaProbe.unknownDevice) return true;
          // 服务器明确不认识这把钥匙：换一把，但清和建必须一步完成，
          // 手机不允许停在「没有钥匙」的状态
          if (!await _rotateKey()) return false;
        }
      }

      // 2) 全新走一遍：生成钥匙 → 苹果盖章 → 先落盘 → 再上报
      var keyId = await _channel.invokeMethod<String>('keyId');
      if (keyId == null || keyId.isEmpty) {
        keyId = await _channel.invokeMethod<String>('generateKey');
      }
      if (keyId == null || keyId.isEmpty) {
        lastError = 'key generation failed';
        return false;
      }

      var stamped = await _attest(keyId);
      if (stamped == null) {
        // 证明拿不到：可能这把钥匙在旧版本里已经盖过章。
        // 只有这种情况才换一把，换的时候清和建一步完成。
        if (!await _rotateKey()) return false;
        keyId = await _channel.invokeMethod<String>('keyId');
        if (keyId == null || keyId.isEmpty) {
          lastError = 'key generation failed after retry';
          return false;
        }
        stamped = await _attest(keyId);
        if (stamped == null) return false;
      }

      // 证明丢了就再也拿不回来，先落盘再上报
      await _channel.invokeMethod('savePending', {
        'keyId': keyId,
        'attestation': stamped['attestation'],
        'nonce': stamped['nonce'],
      });

      final verdict = await _submit({
        'key_id': keyId,
        'attestation': stamped['attestation'],
        'nonce': stamped['nonce'],
      });
      if (verdict == _Verdict.ok) return _settle();

      if (verdict == _Verdict.invalid && !_freshRetried) {
        // 刚拿的证明就被判无效：换一把（清完立刻存新的），本会话不再继续
        _freshRetried = true;
        await _rotateKey();
        debugPrint('attest: server rejected this key, rotated');
      }
      return false;
    } catch (e) {
      debugPrint('attest register error: $e');
      lastError = 'register error: $e';
      return false;
    }
  }

  /// 问一次服务器：这把钥匙认不认识。
  ///
  /// 只看 quota 接口的结论：200 = 认；403 unknown_device = 明确不认；
  /// 其余（断网、5xx、429、超时）一律当「问不出来」，按认识处理，
  /// 不许因为网络抖一下就把好钥匙清掉重备案（那会白烧一把钥匙）。
  Future<_QuotaProbe> _probeQuota(String keyId) async {
    try {
      final resp = await http
          .get(
            Uri.parse('$serverBaseUrl/v1/device/quota'),
            headers: {'X-Attest-Key-Id': keyId},
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200) return _QuotaProbe.known;
      if (resp.statusCode == 403) {
        final code = _errorCode(resp.bodyBytes);
        if (code == 'unknown_device') return _QuotaProbe.unknownDevice;
      }
      return _QuotaProbe.unclear;
    } catch (_) {
      return _QuotaProbe.unclear;
    }
  }

  /// 清掉旧钥匙、立刻生成并存好一把新钥匙。
  /// 手机端不允许出现「没有钥匙」的状态：清和建必须成对出现，
  /// 只清不建，下一次点 AI 就会被判未登记。
  Future<bool> _rotateKey() async {
    try {
      await _channel.invokeMethod('clearPending');
      await _channel.invokeMethod('clearKey');
      final kid = await _channel.invokeMethod<String>('generateKey');
      if (kid == null || kid.isEmpty) {
        lastError = 'key generation failed after clear';
        return false;
      }
      return true;
    } catch (e) {
      lastError = 'key rotation failed: $e';
      return false;
    }
  }

  /// 服务器认了：删掉临时证明。
  /// 不再单独写「已登记」标记：本地能不能用 AI 只看有没有钥匙，
  /// 服务器认不认由服务器回 unknown_device 决定（单一来源，避免两笔账不同步）。
  Future<bool> _settle() async {
    await _channel.invokeMethod('clearPending');
    return true;
  }

  /// 找苹果盖章。返回证明与本次随机串，失败返回 null。
  Future<Map<String, dynamic>?> _attest(String keyId) async {
    try {
      return await _channel.invokeMapMethod<String, dynamic>('attest', {
        'keyId': keyId,
      });
    } catch (e) {
      debugPrint('attest failed: $e');
      lastError = 'Apple attestation failed: $e';
      return null;
    }
  }

  /// 交给服务器备案。按应答字段判定，不看状态码；没给结论可再投一次。
  ///
  /// 4xx（429 除外）= 服务器明确拒绝，同一份证明再投也没用，判 invalid；
  /// 5xx / 429 / 超时 / 断网 = 本次没答复，判 transient。
  Future<_Verdict> _submit(Map<String, dynamic> payload) async {
    final sent = payload['key_id'] ?? payload['keyId'];
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final resp = await http
            .post(
              Uri.parse('$serverBaseUrl/v1/device/attest'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'key_id': sent,
                'attestation': payload['attestation'],
                'nonce': payload['nonce'],
                'platform': 'apple',
              }),
            )
            .timeout(const Duration(seconds: 20));

        final code = resp.statusCode;
        if (code == 429 || code >= 500) {
          debugPrint('attest: server busy $code, retrying');
          continue;
        }
        if (code >= 400) {
          final errCode = _errorCode(resp.bodyBytes);
          debugPrint('attest rejected: $code $errCode ${_bodyText(resp)}');
          lastError = 'server $code ${errCode ?? ''}'.trim();
          // 只有服务器明确判「证明无效」才清钥匙重生成；
          // 参数错、平台写错这类是配置问题，清钥匙只会越修越乱
          // 服务器现在回 attestation_invalid，新约定写 invalid_attestation，
          // 两者是同一个意思；等服务器定稿后只留一个
          if (errCode == 'attestation_invalid' ||
              errCode == 'invalid_attestation') {
            return _Verdict.invalid;
          }
          return _Verdict.transient;
        }

        final j = _decode(resp.bodyBytes);
        if (j is Map && j['registered'] == true) {
          final echoed = j['key_id'];
          if (echoed is String && echoed.isNotEmpty && echoed != sent) {
            debugPrint('attest register: key_id mismatch');
            lastError = 'server echoed a different key id';
            return _Verdict.transient;
          }
          return _Verdict.ok;
        }
        debugPrint('attest register: body not registered');
        lastError = 'server said not registered';
        return _Verdict.transient;
      } catch (e) {
        debugPrint('attest submit error: $e');
        lastError = 'submit error: $e';
      }
    }
    lastError ??= 'server gave no answer';
    return _Verdict.transient;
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

  String _bodyText(http.Response resp) {
    final text = resp.body;
    return text.length > 200 ? text.substring(0, 200) : text;
  }

  /// 调 AI 前给请求内容盖章，返回要带的请求头。
  ///
  /// 没有证明、或这次盖不出来（离线 / 通道异常）就返回 null，
  /// 调用方直接按「未登记」拦住，不许用别的方式放行。
  Future<Map<String, String>?> signHeaders(String body) async {
    final keyId = await registeredKeyId();
    if (keyId == null) {
      lastError = 'no key in keychain';
      return null;
    }
    final signed = await _assert(keyId, body);
    if (signed != null) return signed;

    // 苹果明确说这把钥匙废了（error 2 输入无效 / error 3 钥匙无效）：
    // 苹果侧的本机编号已换，旧钥匙永远盖不出章，服务器认也没用。
    // 换一把 → 重新盖章 → 重新备案 → 再盖一次。一次运行只换一次。
    // 不是苹果判「钥匙废」的错（断网、通道异常、别的码）不动钥匙
    if (_lastDcCode != 2 && _lastDcCode != 3) return null;
    if (_deadKeyRotated) return null;
    _deadKeyRotated = true;
    debugPrint('attest: apple says key is dead ($lastError), rotating');
    if (!await _rotateKey()) return null;
    lastError = null;
    if (!await _register(freshKey: true)) return null;
    final fresh = await registeredKeyId();
    if (fresh == null) {
      lastError ??= 'no key after rotation';
      return null;
    }
    return _assert(fresh, body);
  }

  bool _deadKeyRotated = false;
  int? _lastDcCode;

  Future<Map<String, String>?> _assert(String keyId, String body) async {
    try {
      final signed = await _channel.invokeMapMethod<String, dynamic>('assert', {
        'keyId': keyId,
        'payload': body,
      });
      if (signed == null) {
        lastError = 'assert returned nothing';
        return null;
      }
      final assertion = signed['assertion'] as String?;
      final hash = signed['hash'] as String?;
      if (assertion == null || assertion.isEmpty) {
        lastError = 'assertion empty';
        return null;
      }
      lastError = null;
      return {
        'X-Attest-Key-Id': keyId,
        'X-Attest-Assertion': assertion,
        if (hash != null) 'X-Attest-Client-Data-Hash': hash,
      };
    } on PlatformException catch (e) {
      final d = e.details;
      _lastDcCode = d is Map && d['dcCode'] is int ? d['dcCode'] as int : null;
      debugPrint('assert failed: ${e.code} dc=$_lastDcCode ${e.message}');
      lastError = 'assert failed (${e.code}${_lastDcCode != null ? ' dc=$_lastDcCode' : ''}): ${e.message ?? ''}'.trim();
      return null;
    } catch (e) {
      debugPrint('assert failed: $e');
      lastError = 'assert failed: $e';
      return null;
    }
  }

  /// 服务器说「不认识这台设备」时调用：清掉钥匙、临时证明、已备案标记，
  /// 下次开机重新生成钥匙并重走一遍备案。一次运行只清一次，避免反复折腾。
  bool _forgotThisRun = false;

  Future<void> forgetRegistration() async {
    if (_forgotThisRun) return;
    _forgotThisRun = true;
    try {
      await _channel.invokeMethod('clear');
      debugPrint('attest: server forgot this device, local registration cleared');
    } catch (e) {
      debugPrint('attest: clear failed $e');
    }
    // 清完立刻补一把新钥匙并重备案，手机不能空着钥匙等到下次开机
    await ensureRegistered();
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
