/// 订阅内购（App Store / Google Play）。
///
/// 商品 ID（需在 App Store Connect / Play Console 里创建）：
///   annual —— 年订（设计价 $29.90 / 年）
///   weekly —— 周订（设计价 $1.99 / 周）
/// 7 天免费试用由商店的后台（Introductory Offer）配置，代码里不写死天数。
///
/// 价格一律用 `ProductDetails.price`（已本地化、含货币符号），
/// 只有「按周折算」用 `rawPrice / 52` 自己算，符号取商店返回的那一个。
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:in_app_purchase/in_app_purchase.dart';

import 'subscription_service.dart';
import 'relay_service.dart';

/// 两个套餐
enum PlanId { annual, weekly }

extension PlanIdX on PlanId {
  String get productId => this == PlanId.annual ? 'annual' : 'weekly';

  String get label => this == PlanId.annual ? 'Annual' : 'Weekly';

  String get perLabel => this == PlanId.annual ? '/ year' : '/ week';
}

class IapService extends ChangeNotifier {
  IapService._();

  static final IapService instance = IapService._();

  final InAppPurchase _iap = InAppPurchase.instance;

  StreamSubscription<List<PurchaseDetails>>? _sub;

  /// 商店是否可用（模拟器 / 未登录商店会是 false）
  bool storeAvailable = false;

  /// 和苹果 StoreKit 2 通话的通道（见 ios/Runner/AppDelegate.swift）
  static const MethodChannel _storeChannel =
      MethodChannel('voicebrain/storekit');

  /// 向苹果核实"当前到底有没有有效订阅"。
  ///
  /// 返回 true / false = 苹果给了明确答复（已订阅 / 没订阅）；
  /// 返回 null = 这次问不到（离线、非 iOS、通道异常），调用方沿用本地记录。
  ///
  /// 这一步不弹苹果登录框，只读 Transaction.currentEntitlements。
  Future<bool?> refreshEntitlement() async {
    if (kIsWeb || !Platform.isIOS) return null;
    try {
      final ids =
          await _storeChannel.invokeListMethod<String>('activeSubscriptions');
      if (ids == null) return null;
      final active = ids.any(
        (id) => PlanId.values.any((p) => p.productId == id),
      );
      await SubscriptionService.instance.setPro(active);
      if (active) {
        // 有订阅就把签名交易交给中继验一次，让它那边也记成付费用户
        unawaited(_verifyWithRelay());
      }
      return active;
    } catch (e) {
      debugPrint('Entitlement check failed: $e');
      return null;
    }
  }

  /// 首次查询商品是否已完成
  bool loaded = false;

  /// 查询失败的原文（给页面显示，不猜原因）
  String? error;

  /// 正在购买 / 恢复中
  bool busy = false;

  /// 一次购买 / 恢复的最终结果（true=已订阅）
  Completer<bool>? _outcome;

  Future<bool>? get outcome => _outcome?.future;

  final Map<PlanId, ProductDetails> _products = {};

  ProductDetails? product(PlanId id) => _products[id];

  /// 商店返回的本地化价格。没拿到商品时返回 null（页面显示占位，不写死美元）
  String? price(PlanId id) => _products[id]?.price;

  /// 两档价格是否都已经从商店取到（取不到时不允许下单）
  bool get pricesReady =>
      PlanId.values.every((id) => _products[id]?.price != null);

  /// 界面上显示价格用：取不到时明确写"加载中"，绝不把价格整块藏掉
  String priceLabel(PlanId id) => _products[id]?.price ?? 'Loading price…';

  /// 年订折成每周的显示价，例如 "$0.57"
  ///
  /// 用商店返回的符号 + rawPrice / 52，保留 2 位小数。
  String? annualPerWeek() {
    final p = _products[PlanId.annual];
    if (p == null) return null;
    final symbol = _currencySymbol(p.price);
    final perWeek = p.rawPrice / 52;
    return '$symbol${perWeek.toStringAsFixed(2)}';
  }

  /// 从 "$29.90" / "¥198.00" / "29,90 €" 里取出货币符号部分
  String _currencySymbol(String price) {
    final digits = RegExp(r'[0-9]');
    final first = price.indexOf(digits);
    if (first < 0) return '';
    final before = price.substring(0, first).trim();
    final after = price
        .substring(first)
        .replaceAll(RegExp(r'[0-9.,\s]'), '')
        .trim();
    return before.isNotEmpty ? before : after;
  }

  /// App 启动时调用：订阅购买结果流 + 拉商品
  Future<void> init() async {
    _sub ??= _iap.purchaseStream.listen(
      _onPurchase,
      onDone: () {},
      onError: (Object e) {
        error = e.toString();
        notifyListeners();
      },
    );
    await loadProducts();
  }

  Future<void> loadProducts() async {
    try {
      storeAvailable = await _iap.isAvailable();
      loaded = true;
      notifyListeners();
      if (!storeAvailable) {
        error = 'In-app purchase is not available on this device.';
        notifyListeners();
        return;
      }
      final ids = {for (final p in PlanId.values) p.productId};
      final resp = await _iap.queryProductDetails(ids);
      _products.clear();
      for (final p in resp.productDetails) {
        for (final id in PlanId.values) {
          if (p.id == id.productId) _products[id] = p;
        }
      }
      error = resp.error == null
          ? null
          : '${resp.error!.code}: ${resp.error!.message}';
      notifyListeners();
    } catch (e) {
      loaded = true;
      error = e.toString();
      notifyListeners();
    }
  }

  /// 购买某套餐。返回 null 表示流程已发起（成功与否由购买流回调），
  /// 返回字符串表示这一步就失败了，页面直接显示这句。
  Future<String?> buy(PlanId id) async {
    final p = _products[id];
    if (!storeAvailable) return 'The store is not available.';
    if (p == null) {
      await loadProducts();
      final retry = _products[id];
      if (retry == null) {
        return 'This plan is not available in the store yet '
            '(product id: ${id.productId}).';
      }
    }
    busy = true;
    _outcome = Completer<bool>();
    notifyListeners();
    try {
      await _iap.buyNonConsumable(
        purchaseParam: PurchaseParam(productDetails: _products[id]!),
      );
      return null;
    } catch (e) {
      busy = false;
      _finish(false);
      notifyListeners();
      return e.toString();
    }
  }

  /// 恢复购买（App Store 审核要求有这个入口）
  ///
  /// 恢复完直接向苹果查"当前到底有没有有效订阅"，不再干等 purchaseStream 事件：
  /// 账号里没有可恢复的订阅时，StoreKit 不会发事件，旧写法会一直卡在 Connecting。
  Future<String?> restore() async {
    if (!storeAvailable) return 'The store is not available.';
    busy = true;
    _outcome = Completer<bool>();
    notifyListeners();

    try {
      await _iap.restorePurchases();
    } catch (e) {
      busy = false;
      _finish(false);
      notifyListeners();
      return e.toString();
    }

    // 给 StoreKit 一点时间补上历史交易，再连问几次苹果（最多约 5 秒）
    for (var i = 0; i < 6; i++) {
      final active = await refreshEntitlement();
      if (active == true) {
        busy = false;
        _finish(true);
        notifyListeners();
        return null;
      }
      if (i < 5) {
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }
    }

    busy = false;
    _finish(false);
    notifyListeners();
    return null;
  }

  /// 取当前有效订阅的签名交易，交给中继验签——服务器据此认"这个人是付费用户"
  Future<void> _verifyWithRelay() async {
    if (kIsWeb || !Platform.isIOS) return;
    try {
      final jws = await _storeChannel.invokeMethod<String>('entitlementJWS');
      if (jws == null || jws.isEmpty) return;
      final err = await RelayService.instance.verifyApple(jws);
      if (err != null) debugPrint('Apple verify failed: $err');
    } catch (e) {
      debugPrint('Apple verify error: $e');
    }
  }

  void _finish(bool v) {
    final c = _outcome;
    if (c != null && !c.isCompleted) c.complete(v);
  }

  Future<void> _onPurchase(List<PurchaseDetails> purchases) async {
    for (final pd in purchases) {
      if (pd.pendingCompletePurchase) {
        await _iap.completePurchase(pd);
      }
      switch (pd.status) {
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          await SubscriptionService.instance.setPro(true);
          unawaited(_verifyWithRelay());
          busy = false;
          _finish(true);
          notifyListeners();
        case PurchaseStatus.error:
          busy = false;
          error = pd.error?.message ?? 'Purchase failed.';
          _finish(false);
          notifyListeners();
        case PurchaseStatus.canceled:
          busy = false;
          _finish(false);
          notifyListeners();
        case PurchaseStatus.pending:
          break;
      }
    }
  }

  /// 当前是否激活（本地记录的购买状态；没有服务器校验）
  Future<bool> isPro() async {
    final s = await SubscriptionService.instance.status();
    return s == PlanStatus.pro;
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
