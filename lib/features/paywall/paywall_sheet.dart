/// 付费墙（底部弹层版，供首页 / 详情页 / 设置页复用）。
///
/// 价格同样只用 `ProductDetails.price`，不写死美元；年订折算价 = 年价 / 52。
/// 视觉与全屏 [PaywallPage] 保持一致：沙白面板 + 灰色中细套餐名 +
/// 单选圈 + 金色主按钮（高 56、双层阴影），套餐与价格说明之间一条浅灰分割线。
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../ai/ai_config.dart';
import '../../data/iap_service.dart';
import '../legal/legal_pages.dart';

class PaywallSheet extends StatefulWidget {
  const PaywallSheet({super.key, this.title, this.subtitle});

  /// 试用结束 / 额度用尽时，由 [ensureAiAccess] 传入不同标题与说明
  final String? title;
  final String? subtitle;

  @override
  State<PaywallSheet> createState() => _PaywallSheetState();
}

class _PaywallSheetState extends State<PaywallSheet> {
  final IapService _iap = IapService.instance;
  PlanId _selected = PlanId.annual;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _iap.addListener(_onIap);
    if (!_iap.loaded) _iap.loadProducts();
  }

  @override
  void dispose() {
    _iap.removeListener(_onIap);
    super.dispose();
  }

  void _onIap() {
    if (mounted) setState(() {});
  }

  Future<void> _buy() async {
    if (_busy) return;
    if (_iap.product(_selected) == null) {
      await _iap.loadProducts();
      if (!mounted) return;
      if (_iap.product(_selected) == null) {
        _snack('Price is still loading. Please try again in a moment.');
        return;
      }
    }
    setState(() => _busy = true);
    final err = await _iap.buy(_selected);
    if (!mounted) return;
    if (err != null) {
      setState(() => _busy = false);
      _snack(err);
      return;
    }
    final done = await (_iap.outcome ?? Future<bool>.value(false));
    if (!mounted) return;
    setState(() => _busy = false);
    if (done) {
      Navigator.of(context).pop();
    } else if ((_iap.error ?? '').isNotEmpty) {
      _snack(_iap.error!);
    }
  }

  Future<void> _restore() async {
    if (_busy) return;
    setState(() => _busy = true);
    final err = await _iap.restore();
    if (!mounted) return;
    final done = await (_iap.outcome ?? Future<bool>.value(false));
    if (!mounted) return;
    setState(() => _busy = false);
    if (done) {
      Navigator.of(context).pop();
    } else {
      _snack(err ?? 'No active subscription found for this Apple ID.');
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFFFDFBF6),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFD9D3C4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                widget.title ?? 'Free for 7 days',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 28,
                  height: 1.12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: Color(0xFF16241F),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.subtitle ??
                    'Then every answer, every key point and every diary — '
                    'up to ${AiConfig.aiWeeklyLimit} AI actions a week. '
                    'Recording and transcription stay unlimited.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: Color(0xFF807A6E)),
              ),
              // 只在默认的"免费试用"语境下写这句；试用结束/额度用完的弹层不写
              if (widget.title == null) ...[
                const SizedBox(height: 8),
                const Text(
                  'Free trial is for new users only. If you have had a trial '
                  'or a subscription before, your plan starts and bills '
                  'right away.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.4,
                    color: Color(0xFF8B8579),
                  ),
                ),
              ],
              const SizedBox(height: 18),
              _planCard(PlanId.annual),
              const SizedBox(height: 2),
              _planCard(PlanId.weekly),
              const SizedBox(height: 10),
              Container(
                height: 1,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: const Color(0xFFE6E1D5),
              ),
              const SizedBox(height: 12),
              _cta(),
              const SizedBox(height: 10),
              Text(
                _legal(),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 10,
                  height: 1.55,
                  color: Color(0xFF8B8579),
                ),
              ),
              const SizedBox(height: 2),
              // 取消订阅的路径写在条款里；这里不再做外链（不引入额外插件）
              Text(
                (!kIsWeb && Platform.isIOS)
                    ? 'Manage or cancel in Settings → Apple ID → Subscriptions.'
                    : 'Manage or cancel in Google Play → Subscriptions.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 10,
                  height: 1.55,
                  color: Color(0xFF8B8579),
                ),
              ),
              const SizedBox(height: 2),
              // 苹果 3.1.2 要求：订阅类 App 必须能点开隐私政策与服务条款
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const PrivacyPolicyPage(),
                        ),
                      );
                    },
                    child: const Text(
                      'Privacy Policy',
                      style: TextStyle(fontSize: 11, color: Color(0xFF6B7A6F)),
                    ),
                  ),
                  const Text('·',
                      style: TextStyle(fontSize: 11, color: Color(0xFF9C968A))),
                  TextButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const TermsPage(),
                        ),
                      );
                    },
                    child: const Text(
                      'Terms of Use',
                      style: TextStyle(fontSize: 11, color: Color(0xFF6B7A6F)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: _restore,
                    child: const Text(
                      'Restore purchase',
                      style: TextStyle(fontSize: 12, color: Color(0xFF6B7A6F)),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text(
                      'Maybe later',
                      style: TextStyle(fontSize: 12, color: Color(0xFF9C968A)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _legal() {
    if (_selected == PlanId.annual) {
      final p = _iap.price(PlanId.annual);
      if (p == null) {
        return 'Price is loading from the App Store. '
            'Tap the price to retry.';
      }
      return 'Subscription: $p per year. Auto-renews yearly unless '
          'cancelled at least 24 hours before it ends. Cancel or change '
          'your plan in Settings → Apple Account → Subscriptions; '
          'refunds are handled by Apple.';
    }
    final p = _iap.price(PlanId.weekly);
    if (p == null) {
      return 'Price is loading from the App Store. '
          'Tap the price to retry.';
    }
    return 'Subscription: $p per week. Auto-renews weekly unless '
        'cancelled at least 24 hours before it ends. The 7-day free '
        'trial is a one-time period on first install and is not a '
        'charge-free period after purchase. Cancel or change your plan '
        'in Settings → Apple Account → Subscriptions; refunds are '
        'handled by Apple.';
  }

  void _retryPrices() {
    _iap.loadProducts();
    _snack('Checking the App Store for prices…');
  }

  /// 套餐行：和全屏付费墙完全一致 —— 左侧单选圈 + 灰色中细套餐名 +
  /// 两个小标签（纯灰文字，不带任何色块），右侧价格块。
  Widget _planCard(PlanId id) {
    final sel = _selected == id;
    final price = _iap.price(id);
    final subLine = price == null
        ? (id == PlanId.annual ? 'per year' : 'per week')
        : (id == PlanId.annual ? '$price / year' : '$price / week');

    return GestureDetector(
      onTap: () => setState(() => _selected = id),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
        child: Row(
          children: [
            _radio(sel),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: id.label,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            letterSpacing: -0.2,
                            color: Color(0xFF7C837E),
                          ),
                        ),
                        const TextSpan(
                          text: '   ',
                          style: TextStyle(fontSize: 15),
                        ),
                        const TextSpan(
                          text: '7 days free',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF9AA09C),
                          ),
                        ),
                        const TextSpan(
                          text: '  ',
                          style: TextStyle(fontSize: 9),
                        ),
                        const TextSpan(
                          text: 'Cancel anytime',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF9AA09C),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subLine,
                    style: const TextStyle(
                      fontSize: 10,
                      color: Color(0xFF807A6E),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _priceBlock(id),
          ],
        ),
      ),
    );
  }

  /// 单选圈：选中时中间填一实心点，没选中只有一圈灰线
  Widget _radio(bool selected) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? const Color(0xFF5F6A64) : const Color(0xFFC6CBC7),
          width: 1.4,
        ),
      ),
      child: selected
          ? Center(
              child: Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFF5F6A64),
                ),
              ),
            )
          : const SizedBox.shrink(),
    );
  }

  /// 价格区：没价时显示 Loading price… 并可点重试，绝不把价格整块藏掉
  Widget _priceBlock(PlanId id) {
    final price = _iap.price(id);
    final rightPrice =
        id == PlanId.annual ? (_iap.annualPerWeek() ?? price) : price;
    if (price == null) {
      return GestureDetector(
        onTap: _retryPrices,
        behavior: HitTestBehavior.opaque,
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Loading price…',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFF807A6E),
              ),
            ),
            Text(
              'tap to retry',
              style: TextStyle(fontSize: 9, color: Color(0xFF9C968A)),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          rightPrice ?? price,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            color: Color(0xFF16241F),
          ),
        ),
        const Text(
          'per week',
          style: TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w600,
            color: Color(0xFF807A6E),
          ),
        ),
      ],
    );
  }

  /// 主按钮：和双四角星同色系的金色渐变，高 56、圆角 26、双层阴影
  Widget _cta() {
    final label = _busy
        ? 'Connecting…'
        : (_iap.product(_selected) == null
            ? 'Loading price…'
            : 'Subscribe');
    return GestureDetector(
      onTap: _busy ? null : _buy,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 56,
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment(-1, 0),
            end: Alignment(1, 0),
            colors: [Color(0xFFF3CF7D), Color(0xFFE0A83C), Color(0xFFC2821A)],
            stops: [0.0, 0.45, 1.0],
          ),
          borderRadius: BorderRadius.circular(26),
          boxShadow: const [
            BoxShadow(
              color: Color(0x590E1F17),
              blurRadius: 18,
              offset: Offset(0, 6),
            ),
            BoxShadow(
              color: Color(0x66B07612),
              blurRadius: 30,
              offset: Offset(0, 12),
            ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.1,
                  color: Color(0xFF2A2318),
                ),
              ),
            ),
            const Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: EdgeInsets.only(right: 17),
                child: Icon(
                  Icons.arrow_forward_rounded,
                  size: 21,
                  color: Color(0xFF2A2318),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
