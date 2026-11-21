/// AI 服务配置。
///
/// ⚠️⚠️ 重要安全提示（上架前必须处理）⚠️⚠️
///
/// 第一版把 API 密钥硬编码在客户端里，**这是临时方案，绝对不能带着上架**。
///
/// 原因：打包进 App 的任何字符串都能被扒出来（反编译 / 抓包 / 内存 dump）。
/// 一旦密钥泄露，别人可以拿它刷你的账户余额，你会直接欠费。
///
/// 上架前必须改成：
///   ① 密钥放到自己的服务器上（甲骨文免费 VPS 够用）
///   ② App 只调用你自己的服务器，由服务器转发给 DeepSeek
///   ③ 服务器上做额度校验（免费 5 次/月、付费 50 次/月），
///      客户端限流能被绕过，只有服务端限流才算数
///
/// 待办见项目审批表第 29 项。
library;

class AiConfig {
  AiConfig._();

  /// 中转接口（OpenAI 兼容格式）。用户自建中转，指向 deepseek-v4.1-flash。
  /// v84 起换成域名 + HTTPS：https://voicebrain.duckdns.org/v1
  /// 旧地址 161.153.46.53:18080 / 18081 已弃用（18081 国内会被断在最后一跳）。
  static const apiBaseUrl =
      'https://voicebrain.duckdns.org/v1/chat/completions';

  /// 使用的模型
  static const model = 'deepseek-v4.1-flash';

  /// ⚠️ 临时硬编码：上架前必须移除并改为服务端
  static const apiKey = '7738ff0e1760f7d988982962d9b25d7b';

  /// 单次请求超时
  static const timeout = Duration(seconds: 45);

  /// 温度：问答要稳，不要发散
  static const temperature = 0.3;

  /// 发给模型的原文片段最多几段（审批表：3–5 段）
  static const maxSnippets = 5;

  /// 每段原文截断长度，防止单段过长把 token 顶爆
  static const maxSnippetChars = 1200;

  /// 额度：AI Key Points 与 AI 大脑共用一个每周额度
  static const aiWeeklyLimit = 100;

  /// 试用天数（与商店后台 Introductory Offer 的 3 天对齐）
  static const trialDays = 3;
}
