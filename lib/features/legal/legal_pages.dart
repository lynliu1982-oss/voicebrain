/// 隐私政策与服务条款（苹果审核要求：订阅类 App 必须能点开这两份文件）。
///
/// 文字按苹果对自动续订订阅的要求写：试用期、自动续订、如何取消、退款渠道、
/// 数据存在哪里、用到了哪些第三方处理（语音识别与模型服务）。
/// 联系方式统一用开发者的邮箱。
library;

import 'package:flutter/material.dart';

import '../../ai/ai_config.dart';

/// 对外公开的地址（上架时填到 App Store Connect 的隐私政策 URL 里）
const String kPrivacyUrl = 'https://lynliu1982-oss.github.io/voicebrain-legal/privacy.html';
const String kTermsUrl = 'https://lynliu1982-oss.github.io/voicebrain-legal/terms.html';

/// 苹果的订阅管理页（用户自己能取消、能看扣费记录）
const String kManageSubsUrl = 'https://apps.apple.com/account/subscriptions';

const String kContactEmail = 'lynliu1982@gmail.com';
const String kEffectiveDate = 'November 22, 2026';

class PrivacyPolicyPage extends StatelessWidget {
  const PrivacyPolicyPage({super.key});

  @override
  Widget build(BuildContext context) =>
      const _LegalScaffold(title: 'Privacy Policy', body: _privacyBody);
}

class TermsPage extends StatelessWidget {
  const TermsPage({super.key});

  @override
  Widget build(BuildContext context) =>
      const _LegalScaffold(title: 'Terms of Use', body: _termsBody);
}

class _LegalScaffold extends StatelessWidget {
  const _LegalScaffold({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
        child: SelectableText(
          body,
          style: const TextStyle(fontSize: 14, height: 1.55),
        ),
      ),
    );
  }
}

const String _privacyBody = '''
VoiceBrain — Privacy Policy

Effective date: $kEffectiveDate

1. Who we are
VoiceBrain ("the app") is developed and published by an independent developer.
For any privacy question, contact: $kContactEmail

2. What the app stores on your device
- Recordings: the audio files you record are saved in the app's own storage on your device.
- Transcripts, notes, key points, to-dos and diary entries: saved in a local database on your device.
- AI request history (the prompt text sent and the answer returned): also saved in that local database so you can review it.
- Subscription state as answered by Apple, and the last weekly AI count our server reported: saved in the app's local preferences so the screen can show them without waiting for the network.
We do not operate a user account system. Your library is never uploaded to us as a whole.

3. When data leaves your device
The app only sends data off the device when you use a feature that needs it:
- Speech recognition. Recording is transcribed on your device with Apple's on-device speech framework. The quick voice search on the home screen also uses Apple's speech recognition; if your device or language cannot run it on device, Apple may process that short clip on its servers under Apple's privacy policy. We never send audio to our own servers.
- Device attestation and AI usage count. On first launch the app uses Apple's App Attest to generate a cryptographic key on your device and obtains a signed attestation from Apple; the private key never leaves the device. The key identifier and Apple's attestation are sent once to our server, which keeps only the key identifier and the public key to verify that later AI requests come from this device, and to count how many AI requests you make each week (100 per week, resetting Monday). None of this contains personal information, is derived from your Apple ID, or can be used to identify you. Our server keeps this record and the weekly counter until you ask us to delete it (see Retention below); old records are not cleared automatically. If Apple's attestation is unavailable (for example on a simulator), AI features stay off; all other features keep working.
- AI answers, key points and diary. Only the text of the notes involved (never the audio) is sent over HTTPS to a server operated by the developer, which forwards it to our AI provider, DeepSeek, solely to produce the result you asked for. We do not store your text on that server after the request completes. DeepSeek's handling of API data is described in DeepSeek's privacy policy (https://platform.deepseek.com). We do not use your notes for advertising or to build a profile of you.
- Purchases. Handled entirely by Apple on your device; we never see or store your payment details, and no purchase receipt is sent to our server. The app reads your current subscription directly from Apple (StoreKit) to decide whether to show the subscription prompt; that answer stays on your device.

AI features stay switched off until you agree to this sharing in the app, and you can turn them off at any time in Settings → AI data sharing. With it off, nothing is sent to DeepSeek.

4. What we do not do
- We do not sell your data.
- We do not use your notes for advertising.
- We do not track you across other apps or websites.

5. Retention and deletion
Your recordings, notes and AI request history stay on your device until you delete them in the app. Deleting a note removes its audio and text. Deleting the app removes everything the app stored, including your library and the local AI request history.

On our server we keep only: the device key identifier, Apple's public attestation for that key, and the weekly AI usage count. None of these contain your notes, and we hold no record of your purchases. They are not removed automatically; email us at the address below and we will delete the record for your device.

6. Children
The app is not directed to children under 13, and we do not knowingly collect data from them.

7. Your rights
Because your content lives on your device, you can access, export and delete it directly in the app, and you can withdraw the AI sharing consent at any time. For any request about data we may hold (for example a purchase record held by Apple), contact us at the address above.

8. Changes to this policy
If this policy changes, the updated version will be published at the same address with a new effective date.

Contact: $kContactEmail
''';

const String _termsBody = '''
VoiceBrain — Terms of Use

Effective date: $kEffectiveDate

1. Agreement
By downloading or using VoiceBrain you agree to these Terms and to Apple's Standard End User License Agreement (EULA) for licensed applications, available at https://www.apple.com/legal/internet-services/itunes/dev/stdeula/

2. What the app does
VoiceBrain records audio, transcribes it into text, and — when you ask — produces key points, answers about your notes, and a daily diary. Speech recognition and AI features depend on device capability and network availability; results may contain errors and must not be treated as a substitute for professional advice.

3. Free use and subscription
- New users get a free trial period starting from the first launch of the app.
- Recording, transcription, reading your notes, editing titles, tagging and export are free and are not limited by the AI quota.
- AI answers, AI key points and AI diary share one quota of ${AiConfig.aiWeeklyLimit} actions per calendar week, resetting every Monday at 00:00 local time.
- After the free trial ends, AI features require an active subscription. Everything listed in the previous bullet remains available without a subscription.
- Subscriptions are offered as auto-renewable plans (weekly or annual). The price, billing period and any introductory offer are shown on the purchase screen before you confirm, and are charged to your Apple Account.
- Payment is charged to your Apple Account at confirmation of purchase. A subscription renews automatically unless cancelled at least 24 hours before the end of the current period. Your account is charged for renewal within 24 hours before the period ends.
- You can manage or cancel a subscription at any time in your Apple Account settings. Cancelling stops future renewals; the current period still runs to its end.
- Refunds are handled by Apple under its refund policy. We cannot issue refunds directly.

4. Acceptable use
You agree not to use the app to record people without the consent required by the law where you are, to infringe copyright, or to attempt to bypass purchase verification or quota limits.

5. Your content
You keep all rights to your recordings and notes. You are responsible for the content you record and for having the right to record it. We claim no ownership over your content and do not publish it.

6. Availability and changes
We may improve, change or discontinue individual features. We aim to keep the app working, but we do not guarantee uninterrupted or error-free operation.

7. Limitation of liability
To the extent permitted by law, the developer is not liable for indirect or consequential loss arising from use of the app, including loss of data caused by device failure. Keep your own backups of anything important.

8. Governing terms
These Terms are governed by the laws applicable where the developer resides, without prejudice to consumer rights you have where you live.

Contact: $kContactEmail
''';

