/// 付费墙（底部弹层版，供首页 / 详情页 / 设置页复用）。
///
/// 价格同样只用 `ProductDetails.price`，不写死美元；年订折算价 = 年价 / 52。
/// 视觉与全屏 [PaywallPage] 保持一致：沙白面板 + 深绿主按钮。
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
              _plan(PlanId.annual),
              const SizedBox(height: 9),
              _plan(PlanId.weekly),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton(
                  onPressed: _busy ? null : _buy,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF1B4A3E),
                    foregroundColor: const Color(0xFFF6F2E6),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(28),
                    ),
                  ),
                  child: Text(
                    _busy ? 'Connecting…' : 'Start free trial',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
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
      return '7 days free, then $p per year. '
          'Auto-renews yearly until cancelled.';
    }
    final p = _iap.price(PlanId.weekly);
    if (p == null) {
      return 'Price is loading from the App Store. '
          'Tap the price to retry.';
    }
    return '7 days free, then $p per week. '
        'Auto-renews weekly until cancelled.';
  }

  void _retryPrices() {
    _iap.loadProducts();
    _snack('Checking the App Store for prices…');
  }

  Widget _plan(PlanId id) {
    final sel = _selected == id;
    final price = _iap.price(id);
    final sub = price == null
        ? (id == PlanId.annual ? 'per year' : 'per week')
        : (id == PlanId.annual ? '$price / year' : '$price / week');
    final right = price == null
        ? 'Loading price…'
        : (id == PlanId.annual ? (_iap.annualPerWeek() ?? price) : price);

    return GestureDetector(
      onTap: () => setState(() => _selected = id),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: sel ? const Color(0xFFF1F8F2) : const Color(0xFFF6F2E9),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: sel ? const Color(0xFF3E8F5E) : const Color(0xFFE7E0D0),
            width: sel ? 2 : 1.5,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    id.label,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF16241F),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    sub,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF807A6E),
                    ),
                  ),
                ],
              ),
            ),
            GestureDetector(
              onTap: price == null ? _retryPrices : null,
              behavior: HitTestBehavior.opaque,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    right,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: price == null ? 13 : 20,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF16241F),
                    ),
                  ),
                  const Text(
                    'per week',
                    style: TextStyle(fontSize: 10.5, color: Color(0xFF807A6E)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
