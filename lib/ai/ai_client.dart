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
import '../data/attest_service.dart';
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
      // 身份凭证：本机芯片给这次请求内容盖章（App Attest）。
      // 没盖出来：先把登记补一次，补完还盖不出才拦，并把真实原因带上。
      var auth = await DeviceAttestService.instance.signHeaders(
        jsonEncode(body),
      );
      if (auth == null) {
        final reason = DeviceAttestService.lastError;
        await DeviceAttestService.instance
            .ensureRegistered()
            .timeout(const Duration(seconds: 8), onTimeout: () => false);
        auth = await DeviceAttestService.instance.signHeaders(
          jsonEncode(body),
        );
        if (auth == null) {
          throw AiException(
            AiErrorKind.auth,
            'Device not registered: '
            '${DeviceAttestService.lastError ?? reason ?? 'sign failed'}',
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
          throw const AiException(AiErrorKind.badResponse, '返回格式异常');
        }
        final choices = decoded['choices'];
        if (choices is! List || choices.isEmpty) {
          throw const AiException(AiErrorKind.badResponse, '没有返回内容');
        }
        final first = choices.first;
        final message = first is Map ? first['message'] : null;
        final content = message is Map ? message['content'] : null;
        if (content is! String || content.trim().isEmpty) {
          throw const AiException(AiErrorKind.badResponse, '返回内容是空的');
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
        error: '请求超时（${AiConfig.timeout.inSeconds} 秒）',
      );
      throw const AiException(AiErrorKind.timeout, '等待时间过长，请检查网络后重试');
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
      debugPrint('AI 请求异常: $e');
      _logCall(
        tag: tag,
        messages: messages,
        elapsedMs: sw.elapsedMilliseconds,
        ok: false,
        status: status,
        error: '$e',
      );
      throw const AiException(AiErrorKind.network, '网络连接失败，请检查网络');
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
      // 没盖出来先把登记补一次，补完还盖不出才拦，并把真实原因带上
      var auth = await DeviceAttestService.instance.signHeaders(
        jsonEncode(body),
      );
      if (auth == null) {
        final reason = DeviceAttestService.lastError;
        await DeviceAttestService.instance
            .ensureRegistered()
            .timeout(const Duration(seconds: 8), onTimeout: () => false);
        auth = await DeviceAttestService.instance.signHeaders(
          jsonEncode(body),
        );
        if (auth == null) {
          throw AiException(
            AiErrorKind.auth,
            'Device not registered: '
            '${DeviceAttestService.lastError ?? reason ?? 'sign failed'}',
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
          debugPrint('调试页解析响应失败: $e');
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
        error: '请求超时（${AiConfig.timeout.inSeconds} 秒）',
      );
      return AiRawResponse(
        statusCode: -1,
        rawJson: '请求超时（${AiConfig.timeout.inSeconds} 秒）',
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
        rawJson: '网络异常：$e',
        elapsedMs: sw.elapsedMilliseconds,
      );
    }
  }

  /// 服务器验章失败时，把本次盖章用的钥匙号和请求体哈希附在报错后面，
  /// 方便和服务器日志逐项对照（只在测试包里显示）。
  String _attestDetail(int statusCode, Map<String, String>? auth) {
    if (!kDevTools || statusCode != 403 || auth == null) return '';
    return '\n\n— 本次盖章信息 —\n'
        '钥匙号：${auth['X-Attest-Key-Id']}\n'
        '请求体哈希：${auth['X-Attest-Client-Data-Hash']}';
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
          // 服务器丢了这台设备的记录：清本机登记，下次开机重新备案一次
          unawaited(DeviceAttestService.instance.forgetRegistration());
          return const AiException(
              AiErrorKind.auth,
              'Device not registered. Restart the app and try again.');
        case RelayDeny.invalidAttest:
          // 验章失败（多半是这把钥匙没备案成功）：清本机登记，下次重新备案；
          // 报错仍走下面的 403 分支，测试包里能看到钥匙号和哈希
          unawaited(DeviceAttestService.instance.forgetRegistration());
          break;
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
            AiErrorKind.auth, 'AI 服务暂时无法使用（密钥无效），请稍后再试');
      case 402:
        return const AiException(AiErrorKind.auth, 'AI 服务额度不足，暂时无法使用');
      case 429:
        return const AiException(AiErrorKind.rateLimit, '请求太频繁，请等几秒再试');
      case 400:
        return const AiException(
            AiErrorKind.badResponse, '请求内容有问题，请换个问法再试');
      default:
        if (statusCode >= 500) {
          return const AiException(
              AiErrorKind.network, 'AI 服务暂时繁忙，请稍后再试');
        }
        return AiException(
            AiErrorKind.unknown, 'AI 请求失败（错误码 $statusCode）');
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
