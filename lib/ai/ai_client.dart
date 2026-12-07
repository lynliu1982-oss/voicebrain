/// DeepSeek 大模型客户端。
///
/// 只做最朴素的事：发 messages → 拿回文本。
/// 重试、额度、提示词都在上层处理，这里只管网络。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'ai_config.dart';
import '../data/app_database.dart';
import '../data/device_key_service.dart';
import '../data/relay_service.dart';
import '../dev_flags.dart';
import '../features/legal/ai_consent.dart';

/// 调用失败的原因分类（界面按这个给用户不同提示）
enum AiErrorKind {
  /// 网络不通
  network,

  /// 密钥无效 / 欠费
  auth,

  /// 模型限流
  rateLimit,

  /// 返回内容无法解析
  badResponse,

  /// 超时
  timeout,

  /// 其他
  unknown,
}

class AiException implements Exception {
  const AiException(this.kind, this.message);

  final AiErrorKind kind;
  final String message;

  @override
  String toString() => message;
}

class AiClient {
  AiClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// 构造请求体（[chat] 和调试用的 [chatRaw] 共用，保证两边参数完全一致）
  static Map<String, Object> buildBody(
    List<Map<String, String>> messages, {
    bool jsonMode = false,
    double? temperature,
  }) {
    return <String, Object>{
      'model': AiConfig.model,
      'messages': messages,
      'temperature': temperature ?? AiConfig.temperature,
      'stream': false,
      if (jsonMode) 'response_format': {'type': 'json_object'},
    };
  }

  /// 发一次对话请求，返回模型输出的文本。
  ///
  /// [jsonMode] 为 true 时要求模型返回严格 JSON（DeepSeek 支持 response_format）。
  /// [tag] 是这次调用的用途标签（如 ask.keywords / ask.answer / summary），
  /// 会连同 prompt、返回原文、耗时一起写进 llm_calls 表，测试页可随时回看。
  Future<String> chat(
    List<Map<String, String>> messages, {
    bool jsonMode = false,
    double? temperature,
    String tag = 'chat',
  }) async {
    // 最后一道闸：用户关掉 AI 数据共享后，这里直接不发请求。
    // 上层每个入口都会先问一次，这里再兜一层，保证任何路径都发不出去。
    if (!await AiConsent.granted()) {
      throw const AiException(
        AiErrorKind.auth,
        'AI data sharing is off. Turn it on in Settings → AI data sharing.',
      );
    }

    final body = buildBody(
      messages,
      jsonMode: jsonMode,
      temperature: temperature,
    );
    final sw = Stopwatch()..start();
    var status = 0;

    try {
      // 身份凭证：服务器发的设备钥匙（Authorization: Bearer）。
      // 没有钥匙：先把登记补一次，补完还没有才拦，并把真实原因带上。
      var auth = await DeviceKeyService.instance.authHeaders();
      if (auth == null) {
        final reason = DeviceKeyService.lastError;
        await DeviceKeyService.instance
            .ensureRegistered()
            .timeout(const Duration(seconds: 8), onTimeout: () => false);
        auth = await DeviceKeyService.instance.authHeaders();
        if (auth == null) {
          throw AiException(
            AiErrorKind.auth,
            'Device not registered: '
            '${DeviceKeyService.lastError ?? reason ?? 'no device key'}',
          );
        }
      }
      final resp = await _client
        .post(
          Uri.parse(AiConfig.apiBaseUrl),
          headers: {
            'Content-Type': 'application/json',
            ...auth,
          },
          body: jsonEncode(body),
        )
        .timeout(AiConfig.timeout);
      status = resp.statusCode;

      if (resp.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
        if (decoded is! Map<String, dynamic>) {
          throw const AiException(AiErrorKind.badResponse, 'Unexpected response format');
        }
        final choices = decoded['choices'];
        if (choices is! List || choices.isEmpty) {
          throw const AiException(AiErrorKind.badResponse, 'Empty response');
        }
        final first = choices.first;
        final message = first is Map ? first['message'] : null;
        final content = message is Map ? message['content'] : null;
        if (content is! String || content.trim().isEmpty) {
          throw const AiException(AiErrorKind.badResponse, 'Response content is empty');
        }
        final reasoning =
            message is Map ? (message['reasoning_content'] as String? ?? '') : '';
        sw.stop();
        _logCall(
          tag: tag,
          messages: messages,
          response: content,
          reasoning: reasoning,
          elapsedMs: sw.elapsedMilliseconds,
          ok: true,
          status: status,
        );
        return content;
      }

      final raw = utf8.decode(resp.bodyBytes, allowMalformed: true);
      throw _httpError(resp.statusCode, raw + _attestDetail(resp.statusCode, auth));
    } on TimeoutException {
      sw.stop();
      _logCall(
        tag: tag,
        messages: messages,
        elapsedMs: sw.elapsedMilliseconds,
        ok: false,
        status: -1,
        error: 'Request timed out after ${AiConfig.timeout.inSeconds}s',
      );
      throw const AiException(AiErrorKind.timeout, 'Request timed out. Check your network and try again');
    } on AiException catch (e) {
      sw.stop();
      _logCall(
        tag: tag,
        messages: messages,
        elapsedMs: sw.elapsedMilliseconds,
        ok: false,
        status: status,
        error: e.message,
      );
      rethrow;
    } catch (e) {
      sw.stop();
      debugPrint('AI request error: $e');
      _logCall(
        tag: tag,
        messages: messages,
        elapsedMs: sw.elapsedMilliseconds,
        ok: false,
        status: status,
        error: '$e',
      );
      throw const AiException(AiErrorKind.network, 'Network error. Check your connection');
    }
  }

  /// 写一条调用记录。失败不能影响主流程，所以吞掉一切异常。
  void _logCall({
    required String tag,
    required List<Map<String, String>> messages,
    String response = '',
    String reasoning = '',
    required int elapsedMs,
    required bool ok,
    int status = 0,
    String error = '',
  }) {
    String clip(String s) =>
        s.length > 20000 ? '${s.substring(0, 20000)}\n…（已截断）' : s;
    final promptText = clip(messages
        .map((m) => '[${m['role']}] ${m['content'] ?? ''}')
        .join('\n\n'));
    unawaited(
      AppDatabase.instance
          .insertLlmCall(
            tag: tag,
            prompt: promptText,
            response: clip(response),
            reasoning: clip(reasoning),
            elapsedMs: elapsedMs,
            ok: ok,
            status: status,
            error: clip(error),
          )
          .catchError((Object _) => 0),
    );
  }

  /// 【仅调试页使用】发同样的一次请求，但把**原始 HTTP 响应**也带回来。
  ///
  /// 与 [chat] 共用 [buildBody]，所以发出去的内容完全一致，
  /// 只是不吞掉状态码和原始 JSON，便于在手机上排查。
  Future<AiRawResponse> chatRaw(
    List<Map<String, String>> messages, {
    bool jsonMode = false,
    double? temperature,
    String tag = 'debug',
  }) async {
    final body = buildBody(
      messages,
      jsonMode: jsonMode,
      temperature: temperature,
    );
    final sw = Stopwatch()..start();

    try {
      // 没有钥匙先把登记补一次，补完还没有才拦，并把真实原因带上
      var auth = await DeviceKeyService.instance.authHeaders();
      if (auth == null) {
        final reason = DeviceKeyService.lastError;
        await DeviceKeyService.instance
            .ensureRegistered()
            .timeout(const Duration(seconds: 8), onTimeout: () => false);
        auth = await DeviceKeyService.instance.authHeaders();
        if (auth == null) {
          throw AiException(
            AiErrorKind.auth,
            'Device not registered: '
            '${DeviceKeyService.lastError ?? reason ?? 'no device key'}',
          );
        }
      }
      final resp = await _client
          .post(
            Uri.parse(AiConfig.apiBaseUrl),
            headers: {
              'Content-Type': 'application/json',
              ...auth,
            },
            body: jsonEncode(body),
          )
          .timeout(AiConfig.timeout);
      sw.stop();

      final rawText = utf8.decode(resp.bodyBytes, allowMalformed: true);
      String? extracted;
      if (resp.statusCode == 200) {
        try {
          final decoded = jsonDecode(rawText);
          if (decoded is Map) {
            final choices = decoded['choices'];
            if (choices is List && choices.isNotEmpty) {
              final first = choices.first;
              final message = first is Map ? first['message'] : null;
              final content = message is Map ? message['content'] : null;
              if (content is String) extracted = content;
            }
          }
        } catch (e) {
          debugPrint('Debug page could not parse the response: $e');
        }
      }

      _logCall(
        tag: tag,
        messages: messages,
        response: extracted ?? '',
        elapsedMs: sw.elapsedMilliseconds,
        ok: resp.statusCode == 200 && extracted != null,
        status: resp.statusCode,
        error: resp.statusCode == 200 ? '' : rawText,
      );

      return AiRawResponse(
        statusCode: resp.statusCode,
        rawJson: rawText + _attestDetail(resp.statusCode, auth),
        extractedContent: extracted,
        elapsedMs: sw.elapsedMilliseconds,
      );
    } on TimeoutException {
      sw.stop();
      _logCall(
        tag: tag,
        messages: messages,
        elapsedMs: sw.elapsedMilliseconds,
        ok: false,
        status: -1,
        error: 'Request timed out after ${AiConfig.timeout.inSeconds}s',
      );
      return AiRawResponse(
        statusCode: -1,
        rawJson: 'Request timed out after ${AiConfig.timeout.inSeconds}s',
        elapsedMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      _logCall(
        tag: tag,
        messages: messages,
        elapsedMs: sw.elapsedMilliseconds,
        ok: false,
        status: -1,
        error: '$e',
      );
      return AiRawResponse(
        statusCode: -1,
        rawJson: 'Network error: $e',
        elapsedMs: sw.elapsedMilliseconds,
      );
    }
  }

  /// 服务器回 403 时，把本次用的设备钥匙（只显示前 8 位）附在报错后面，
  /// 方便和服务器日志对照（只在测试包里显示）。
  String _attestDetail(int statusCode, Map<String, String>? auth) {
    if (!kDevTools || statusCode != 403 || auth == null) return '';
    final bearer = auth['Authorization'] ?? '';
    final key = bearer.startsWith('Bearer ') ? bearer.substring(7) : bearer;
    return '\n\n— device key used for this call —\n'
        'first 8 chars: ${DeviceKeyService.mask(key)}';
  }

  AiException _httpError(int statusCode, [String rawBody = '']) {
    // 服务器会带错误码回来：quota_exceeded / trial_expired / unauthorized
    final code = RelayService.errorCodeOf(rawBody);
    if (code != null) {
      switch (RelayService.classify(code)) {
        case RelayDeny.quotaExceeded:
          return const AiException(
              AiErrorKind.rateLimit, 'Weekly AI quota used up.');
        case RelayDeny.subscriptionRequired:
          return const AiException(
              AiErrorKind.auth, 'Your 7-day free trial has ended.');
        case RelayDeny.unknownDevice:
          // 服务器不认识这把钥匙：清掉本机钥匙、重新登记一次（只重试一次）
          unawaited(DeviceKeyService.instance.forgetRegistration());
          return const AiException(
              AiErrorKind.auth,
              'Device not registered. Restart the app and try again.');
        case RelayDeny.unauthorized:
          return const AiException(
              AiErrorKind.auth, 'Device not recognised, please reopen the app.');
        case RelayDeny.other:
          break;
      }
    }
    switch (statusCode) {
      case 401:
      case 403:
        return const AiException(
            AiErrorKind.auth, 'AI service unavailable (invalid key). Try again later.');
      case 402:
        return const AiException(AiErrorKind.auth, 'AI quota used up. Try again later.');
      case 429:
        return const AiException(AiErrorKind.rateLimit, 'Too many requests. Wait a few seconds and retry.');
      case 400:
        return const AiException(
            AiErrorKind.badResponse, 'The request was rejected. Try asking in a different way.');
      default:
        if (statusCode >= 500) {
          return const AiException(
              AiErrorKind.network, 'AI service is busy. Try again later.');
        }
        return AiException(
            AiErrorKind.unknown, 'AI request failed (code $statusCode)');
    }
  }

  void dispose() => _client.close();
}

/// 【仅调试页使用】一次原始 HTTP 响应。
class AiRawResponse {
  const AiRawResponse({
    required this.statusCode,
    required this.rawJson,
    this.extractedContent,
    this.elapsedMs = 0,
  });

  /// HTTP 状态码；-1 表示请求根本没发出去（超时/断网）
  final int statusCode;

  /// 响应体原文（不做美化）
  final String rawJson;

  /// 从 JSON 里抽出的 `choices[0].message.content`，解析失败为 null
  final String? extractedContent;

  final int elapsedMs;

  bool get ok => statusCode == 200 && extractedContent != null;
}
