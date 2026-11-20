/// 语言资源预留「释放规则」的单元测试。
///
/// 目的：证明三件事
/// 1. 连续录音 10 次，预留数量不会持续增长（这是本次要修的病根）
/// 2. 正常停止 / 初始化失败 / 取消 三条路径都归还了名额
/// 3. 不误放：还有任务在用的、不在保护范围外的、无证据的，一律不动
///
/// 说明：这里用一台"假设备"复刻原生侧的记账与申请/释放行为，
/// 规则本身来自 `ReservationPolicy`。原生 Swift 无法在本机单测，
/// 所以规则必须在这里被锁死；两边判据不一致就是 bug。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:memory_voice/features/recorder/reservation_policy.dart';

/// 假的 AssetInventory：复刻"每个 App 最多 5 个预留名额"这条硬限制。
class FakeAssetInventory {
  FakeAssetInventory({this.maximum = 5});

  final int maximum;
  final List<String> reserved = [];

  /// 模拟 `release` 返回 false 的情况（例如系统拒绝）
  bool Function(String canonicalId)? releaseShouldFail;

  bool has(String locale) {
    final key = ReservationPolicy.canonical(locale);
    return reserved.any((e) => ReservationPolicy.canonical(e) == key);
  }

  int get count => reserved.length;

  /// 模拟 assetInstallationRequest：名额满就申请失败。
  bool reserve(String locale) {
    if (has(locale)) return true; // 已预留同一语言，不会重复占名额
    if (reserved.length >= maximum) return false;
    reserved.add(locale);
    return true;
  }

  /// 模拟 AssetInventory.release(reservedLocale:) -> Bool
  bool release(String locale) {
    final key = ReservationPolicy.canonical(locale);
    final fail = releaseShouldFail;
    if (fail != null && fail(key)) return false;
    if (!has(locale)) return false;
    reserved.removeWhere((e) => ReservationPolicy.canonical(e) == key);
    return true;
  }
}

/// 复刻原生侧 SpeechAnalyzerBridge 的预留记账与四条退出路径。
class FakeSpeechEngine {
  FakeSpeechEngine(this.inventory, {this.protectedIds = const {}});

  final FakeAssetInventory inventory;
  final Set<String> protectedIds;

  /// = 原生 localeInUse
  final Map<String, int> inUse = {};

  /// = 原生 reservationLedger
  Set<String> ledger = {};

  /// = 原生 ledgerClaimed 标记
  bool ledgerClaimed = false;

  /// = 原生 rlog
  final List<String> log = [];

  void _log(String message) => log.add(message);

  /// 对应 reconcileHistoricalReservations
  void _reconcile({required Set<String> keeping}) {
    _log('清理前 已预留 ${inventory.count}/${inventory.maximum}');

    if (!ledgerClaimed) {
      final before = ledger.length;
      ledger = ReservationPolicy.claimLegacy(
        reservedIds: inventory.reserved,
        ledger: ledger,
        keeping: keeping,
      );
      final claimed = ledger.length - before;
      if (claimed > 0) {
        _log('首次认领 $claimed 项历史预留');
      }
      ledgerClaimed = true;
    }

    final plan = ReservationPolicy.plan(
      reservedIds: List<String>.from(inventory.reserved),
      inUse: inUse,
      ledger: ledger,
      keeping: keeping,
      protectedIds: protectedIds,
    );

    for (final item in plan) {
      if (!item.shouldRelease) {
        _log('保留 ${item.locale}：${item.reason}');
        continue;
      }
      final ok = inventory.release(item.locale);
      if (ok) {
        ledger.remove(ReservationPolicy.canonical(item.locale));
        _log('清理 ${item.locale}：释放成功 ✅');
      } else {
        _log('清理 ${item.locale}：释放失败 ❌，留待下次重试');
      }
    }
    _log('清理后 已预留 ${inventory.count}/${inventory.maximum}');
  }

  /// 开始一次识别（= prepareAnalyzer + startCapture）
  bool begin(String locale, {bool failAfterReserve = false}) {
    final key = ReservationPolicy.canonical(locale);
    _reconcile(keeping: {key});

    if (!inventory.reserve(locale)) {
      _log('申请 $locale 失败：名额已满（Too many allocated locales）');
      // 原生侧申请失败走 catch → 初始化失败路径
      end(locale, reason: '初始化失败');
      return false;
    }

    inUse[key] = (inUse[key] ?? 0) + 1;
    ledger.add(key);
    _log('登记 $key：在用=${inUse[key]}');

    if (failAfterReserve) {
      end(locale, reason: '初始化失败');
      return false;
    }
    return true;
  }

  /// 结束一次识别（正常停止 / 取消 / 初始化失败共用同一套归还逻辑）
  bool end(String locale, {String reason = '正常停止'}) {
    final key = ReservationPolicy.canonical(locale);
    final users = inUse[key] ?? 0;

    if (users > 1) {
      inUse[key] = users - 1;
      _log('$reason：$key 仍被 ${users - 1} 个任务使用，本次不释放');
      return false;
    }

    if (users == 0 && !ledger.contains(key)) {
      _log('$reason：$key 不在本功能占用记录里，跳过释放');
      return false;
    }

    inUse.remove(key);

    if (!inventory.has(locale)) {
      ledger.remove(key);
      _log('$reason：$key 已不在预留列表里，无需释放');
      return false;
    }

    final ok = inventory.release(locale);
    if (ok) {
      ledger.remove(key);
      _log('$reason：已释放 $locale ✅');
    } else {
      ledger.add(key);
      _log('$reason：释放 $locale 失败 ❌，已留在待释放清单');
    }
    return ok;
  }
}

void main() {
  group('连续录音不增长（本次修复的核心目标）', () {
    test('连续录音 10 次，预留数量始终不超过 1，且每次都归零', () {
      final inventory = FakeAssetInventory();
      final engine = FakeSpeechEngine(inventory);

      final peak = <int>[];
      for (var i = 0; i < 10; i++) {
        final ok = engine.begin('zh_CN');
        expect(ok, isTrue, reason: '第 ${i + 1} 次录音应当能申请到名额');
        peak.add(inventory.count);

        final released = engine.end('zh_CN');
        expect(released, isTrue, reason: '第 ${i + 1} 次结束应当释放');
        expect(inventory.count, 0, reason: '第 ${i + 1} 次结束后名额应归零');
      }

      expect(peak.every((c) => c <= 1), isTrue,
          reason: '任何时刻最多只该占 1 个名额，实际峰值序列：$peak');
      expect(engine.log.any((l) => l.contains('Too many')), isFalse,
          reason: '10 次录音都不该撞上限');
    });

    test('第 10 次结束时，状态是：无预留、无占用、清单为空', () {
      final inventory = FakeAssetInventory();
      final engine = FakeSpeechEngine(inventory);
      for (var i = 0; i < 10; i++) {
        engine.begin('zh_CN');
        engine.end('zh_CN');
      }
      expect(inventory.reserved, isEmpty);
      expect(engine.inUse, isEmpty);
      expect(engine.ledger, isEmpty);
    });
  });

  group('设备当前已被占满时的自救', () {
    test('5 个历史残留占满名额，首次录音能认领并腾出名额', () {
      final inventory = FakeAssetInventory();
      for (final locale in ['ml_IN', 'te_IN', 'es_ES', 'it_CH', 'ko_KR']) {
        inventory.reserved.add(locale);
      }

      final engine = FakeSpeechEngine(inventory);
      final ok = engine.begin('zh_CN');

      expect(ok, isTrue, reason: '清理历史残留后应当能申请到中文名额');
      expect(inventory.has('zh_CN'), isTrue);
      expect(inventory.count, 1, reason: '清理后只应剩本次要用的这一个');
      expect(
        engine.log.any((l) => l.contains('首次认领')),
        isTrue,
        reason: '认领历史预留时必须留下依据记录',
      );
    });

    test('认领后若系统拒绝释放，名额保持原样并记录失败', () {
      final inventory = FakeAssetInventory()
        ..releaseShouldFail = (key) => key == 'ml_in';
      inventory.reserved.add('ml_IN');

      final engine = FakeSpeechEngine(inventory);
      engine.begin('zh_CN');

      // ml_IN 释放失败 → 仍占着；但 zh_CN 也申请成功了（名额没满）
      expect(inventory.has('ml_IN'), isTrue);
      expect(
        engine.log.any((l) => l.contains('清理 ml_IN：释放失败')),
        isTrue,
        reason: '失败必须记录具体语言',
      );
      // 释放失败的项要留在待释放清单里，下次重试
      expect(engine.ledger.contains('ml_in'), isTrue);
    });
  });

  group('不误放：三条保护规则', () {
    test('同一语言被两个任务共用时，先结束的不释放', () {
      final inventory = FakeAssetInventory();
      final engine = FakeSpeechEngine(inventory);

      engine.begin('zh_CN');
      engine.begin('zh_CN');
      expect(inventory.count, 1, reason: '同一语言只占一个名额');
      expect(engine.inUse['zh_cn'], 2);

      final first = engine.end('zh_CN');
      expect(first, isFalse, reason: '还有任务在用，不能放');
      expect(inventory.count, 1);

      final second = engine.end('zh_CN');
      expect(second, isTrue);
      expect(inventory.count, 0);
    });

    test('不在待释放清单里的预留不会被释放（无证据不动）', () {
      final inventory = FakeAssetInventory();
      inventory.reserved.add('xx_XX');

      final engine = FakeSpeechEngine(inventory)..ledgerClaimed = true;

      engine.begin('zh_CN');
      expect(inventory.has('xx_XX'), isTrue,
          reason: '没有证据表明这条预留是本功能产生的，不能动');

      engine.end('zh_CN');
      expect(inventory.has('xx_XX'), isTrue);
      expect(inventory.count, 1);
    });

    test('保护清单里的语言不会被清理', () {
      final inventory = FakeAssetInventory();
      inventory.reserved.add('en_US');

      final engine = FakeSpeechEngine(
        inventory,
        protectedIds: {'en_us'},
      )..ledgerClaimed = true;
      engine.ledger = {'en_us'};

      engine.begin('zh_CN');
      expect(inventory.has('en_US'), isTrue,
          reason: '在保护清单里，即使有证据也不清理');
    });
  });

  group('四个退出路径都归还', () {
    test('正常停止归还', () {
      final inventory = FakeAssetInventory();
      final engine = FakeSpeechEngine(inventory);
      engine.begin('zh_CN');
      expect(inventory.count, 1);
      engine.end('zh_CN');
      expect(inventory.count, 0);
    });

    test('初始化失败归还（申请成功但后续步骤失败）', () {
      final inventory = FakeAssetInventory();
      final engine = FakeSpeechEngine(inventory);
      final ok = engine.begin('zh_CN', failAfterReserve: true);
      expect(ok, isFalse);
      expect(inventory.count, 0, reason: '申请占上的名额必须还回去');
      expect(engine.inUse, isEmpty);
      expect(engine.ledger, isEmpty);
    });

    test('取消录音归还', () {
      final inventory = FakeAssetInventory();
      final engine = FakeSpeechEngine(inventory);
      engine.begin('zh_CN');
      engine.end('zh_CN', reason: '用户取消录音');
      expect(inventory.count, 0);
    });

    test('暂停后继续：每次暂停归还、继续再申请，名额不累积', () {
      final inventory = FakeAssetInventory();
      final engine = FakeSpeechEngine(inventory);

      engine.begin('zh_CN'); // 开始
      engine.end('zh_CN', reason: '用户取消录音'); // 暂停 = 原生 cancel
      expect(inventory.count, 0);

      engine.begin('zh_CN'); // 继续
      expect(inventory.count, 1);
      engine.end('zh_CN');
      expect(inventory.count, 0);
    });
  });

  group('规则函数本身', () {
    test('canonical 对齐大小写与分隔符', () {
      expect(ReservationPolicy.canonical('zh-Hans-CN'), 'zh_hans_cn');
      expect(ReservationPolicy.canonical('ZH_CN'), 'zh_cn');
    });

    test('四条判据的优先级：本次要用 > 在用 > 保护 > 无证据', () {
      final plan = ReservationPolicy.plan(
        reservedIds: ['zh_CN', 'ku_MM', 'en_US', 'xx_XX'],
        inUse: const {'ku_mm': 2},
        ledger: const {'zh_cn', 'ku_mm', 'en_us'},
        keeping: const {'zh_cn'},
        protectedIds: const {'en_us'},
      );

      expect(plan[0].decision, ReleaseDecision.keepForSession);
      expect(plan[1].decision, ReleaseDecision.keepInUse);
      expect(plan[2].decision, ReleaseDecision.keepProtected);
      expect(plan[3].decision, ReleaseDecision.keepNoEvidence);
    });

    test('只有四条都满足才释放', () {
      final plan = ReservationPolicy.plan(
        reservedIds: ['ml_IN'],
        inUse: const {},
        ledger: const {'ml_in'},
      );
      expect(plan.single.decision, ReleaseDecision.release);
      expect(plan.single.shouldRelease, isTrue);
    });
  });
}
