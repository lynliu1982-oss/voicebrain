/// 语言资源预留的「该不该释放」规则。
///
/// 背景：Apple 的 Speech 框架给每个 App 有限的 locale 预留名额
/// （`AssetInventory.maximumReservedLocales`）。申请识别资源时框架会自动占用
/// 一个名额，**不主动归还就永远占着**，占满之后每次识别都报
/// `Too many allocated locales`。
///
/// 这里放的是**纯规则**，不碰通道、不碰原生：给一份「当前预留列表 / 谁在用 /
/// 待释放清单 / 保护清单」，算出每条预留该放还是该留，以及理由。
///
/// 原生侧 `SpeechAnalyzerBridge.swift` 里的判断必须与本文件保持一致；
/// 之所以两边都有，是因为原生无法在本机单测，而这段规则必须能被验证。
library;

/// 对某一条预留的处理决定。
enum ReleaseDecision {
  /// 可以归还
  release,

  /// 本次会话要用，不能放
  keepForSession,

  /// 还有别的任务在用，不能放
  keepInUse,

  /// 在保护清单里（别的模块共用），不能放
  keepProtected,

  /// 没有证据表明是本功能产生的，不能放
  keepNoEvidence,
}

/// 单条预留的判断结果。
class ReservationPlanItem {
  const ReservationPlanItem({
    required this.locale,
    required this.decision,
    required this.reason,
  });

  /// 原始 locale 标识（苹果返回的写法）
  final String locale;

  final ReleaseDecision decision;

  /// 人类可读的理由，直接显示在诊断页
  final String reason;

  bool get shouldRelease => decision == ReleaseDecision.release;
}

/// 预留处理规则。
class ReservationPolicy {
  const ReservationPolicy._();

  /// 归一化标识：大小写、连字符与下划线都不敏感。
  ///
  /// 注意：**这不是语言匹配**，只用于同一份清单内部的键对齐。
  /// 语言匹配仍走 [matchLocale]，本文件不参与、也不得改动它。
  static String canonical(String identifier) =>
      identifier.trim().replaceAll('-', '_').toLowerCase();

  /// 决定每一条预留该放还是该留。
  ///
  /// 判据必须同时满足才会释放：
  /// 1. 不是本次要用的（[keeping]）
  /// 2. 没有任务在用（[inUse] 里为 0 或缺失）
  /// 3. 不在保护清单（[protectedIds]）
  /// 4. 有证据表明由本功能产生（在 [ledger] 里）
  static List<ReservationPlanItem> plan({
    required List<String> reservedIds,
    required Map<String, int> inUse,
    required Set<String> ledger,
    Set<String> keeping = const {},
    Set<String> protectedIds = const {},
  }) {
    final items = <ReservationPlanItem>[];

    for (final raw in reservedIds) {
      final key = canonical(raw);

      if (keeping.contains(key)) {
        items.add(ReservationPlanItem(
          locale: raw,
          decision: ReleaseDecision.keepForSession,
          reason: '本次会话要用',
        ));
        continue;
      }

      final users = inUse[key] ?? 0;
      if (users > 0) {
        items.add(ReservationPlanItem(
          locale: raw,
          decision: ReleaseDecision.keepInUse,
          reason: '仍有 $users 个任务在用',
        ));
        continue;
      }

      if (protectedIds.contains(key)) {
        items.add(ReservationPlanItem(
          locale: raw,
          decision: ReleaseDecision.keepProtected,
          reason: '在保护清单里',
        ));
        continue;
      }

      if (!ledger.contains(key)) {
        items.add(ReservationPlanItem(
          locale: raw,
          decision: ReleaseDecision.keepNoEvidence,
          reason: '无证据表明由本功能产生',
        ));
        continue;
      }

      items.add(ReservationPlanItem(
        locale: raw,
        decision: ReleaseDecision.release,
        reason: '本功能产生的历史残留，且已无任务使用',
      ));
    }

    return items;
  }

  /// 首次运行时的「历史预留认领」。
  ///
  /// 老版本没有记账，遗留的预留无法逐条溯源。本工程里能触发预留的入口只有
  /// `assetInstallationRequest` 一处（`reserve()` 从未被调用），所以这些预留
  /// 只能由本功能产生 —— 一次性纳入待释放清单，并在日志里写明这条依据。
  static Set<String> claimLegacy({
    required List<String> reservedIds,
    required Set<String> ledger,
    Set<String> keeping = const {},
  }) {
    final next = Set<String>.from(ledger);
    for (final raw in reservedIds) {
      final key = canonical(raw);
      if (keeping.contains(key)) continue;
      next.add(key);
    }
    return next;
  }
}
