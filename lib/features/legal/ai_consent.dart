/// AI 数据分享的告知与同意（苹果 5.1.1 / 5.1.2）。
///
/// 事实链路（与代码一致，不得夸大）：
///   用户笔记的**文字**（不是音频）→ HTTPS 发到开发者自建的中继服务器
///   → 转发给模型服务商 DeepSeek（deepseek-v4.1-flash）→ 结果返回本机。
/// 中继只做转发，不落库；本机只保存生成结果与调用记录。
library;

import 'package:flutter/material.dart' hide Text;
import '../../../i18n/ttext.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AiConsent {
  AiConsent._();

  static const _key = 'ai_data_consent_v1';

  static Future<bool> granted() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_key) ?? false;
  }

  static Future<void> setGranted(bool value) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_key, value);
  }

  /// 首次使用任何 AI 功能前调用：没同意过就弹出说明，同意返回 true。
  static Future<bool> ensure(BuildContext context) async {
    if (await granted()) return true;
    if (!context.mounted) return false;

    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Before AI can help'),
        content: const Text(
          'Key points, Ask AI and the diary work by sending the text of the '
          'notes involved — never the audio — over HTTPS to our server and '
          'to our AI provider (DeepSeek). The result comes back to your '
          'device. We do not keep your text on our server after forwarding '
          'it, and it is never used for advertising.\n\n'
          'Recording and transcription stay on your device and are not '
          'affected. You can turn this off at any time in Settings → '
          'AI data sharing.',
          style: TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Agree'),
          ),
        ],
      ),
    );

    if (ok == true) {
      await setGranted(true);
      return true;
    }
    return false;
  }

  /// 设置页里的开关入口：显示当前状态，可随时关闭/重新开启。
  static Future<bool?> showSettings(BuildContext context) async {
    final on = await granted();
    if (!context.mounted) return null;

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('AI data sharing'),
        content: Text(
          (on
                  ? 'On. '
                  : 'Off. AI features are unavailable until you turn this on.\n\n') +
              'When on, the text of the notes involved — never the audio — '
              'is sent over HTTPS to our server and to DeepSeek to produce '
              'the answer, key points or diary. We do not store your text on '
              'our server after forwarding it.\n\n'
              'Recording, transcription, reading and export work without this.',
          style: const TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(!on),
            child: Text(on ? 'Turn off' : 'Turn on'),
          ),
        ],
      ),
    );

    if (result == null) return null;
    await setGranted(result);
    return result;
  }
}
