/// 付费墙（引导页之后的全屏页）。
///
/// 视觉按 `D:\app订阅项目\_引导页预览\付费墙-cue风格.html`：
/// 深绿→沙金纵向渐变 + 两处光斑，底部白色面板放两档套餐。
///
/// 价格规则（硬性）：
/// - 显示价只用 `ProductDetails.price`（商店返回的本地化价），不写死美元
/// - 年订"每周折算价" = 年价 rawPrice / 52，保留 2 位小数，货币符号取商店返回
/// - 7 天免费试用由商店后台的 Introductory Offer 配置，文案里只写 7 天
/// - Restore purchase 走 `restorePurchases()`
/// - 合规小字随平台切换（iOS: Apple ID → Subscriptions；Android: Google Play）
library;

import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import '../../i18n/strings.dart';
import '../../../i18n/ttext.dart';

import '../../data/iap_service.dart';
import '../legal/legal_pages.dart';
import 'star_logo.dart';

class PaywallPage extends StatefulWidget {
  const PaywallPage({
    super.key,
    required this.onDone,
    this.headline,
    this.subline,
  });

  /// 订阅成功 或 关掉付费墙
  final VoidCallback onDone;

  /// 顶部大字（默认 FREE）；试用结束等场景传自己的说法
  final String? headline;

  /// 大字下面那行小字（默认 for 7 days）
  final String? subline;

  @override
  State<PaywallPage> createState() => _PaywallPageState();
}

class _PaywallPageState extends State<PaywallPage> {
  final IapService _iap = IapService.instance;

  PlanId _selected = PlanId.annual;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _iap.addListener(_onIap);
    if (!_iap.loaded) {
      _iap.loadProducts();
    } else {
      unawaited(_iap.loadIntroOffers());
    }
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
    // 价格没拿到之前不允许下单：先重拉商品，避免"无价格直接扣费"的界面
    if (_iap.product(_selected) == null) {
      await _iap.loadProducts();
      if (!mounted) return;
      if (_iap.product(_selected) == null) {
        _snack(tr('Price is still loading. Please try again in a moment.'));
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
      widget.onDone();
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
      widget.onDone();
    } else {
      _snack(err ?? tr('No active subscription found for this Apple ID.'));
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
    );
  }

  /// 价格区：**任何时候都显示价格**。
  /// 商店还没返回商品时显示"Loading price…"并给出重试，绝不整块隐藏
  /// （苹果 3.1.2 要求订阅价格在购买前清晰可见）。
  Widget _priceBlock(PlanId id) {
    final price = _iap.product(id)?.price;
    if (price == null) {
      return GestureDetector(
        onTap: _retryPrices,
        behavior: HitTestBehavior.opaque,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              tr('Loading price…'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFF807A6E),
              ),
            ),
            Text(
              tr('tap to retry'),
              style: TextStyle(fontSize: 9, color: Color(0xFF9C968A)),
            ),
          ],
        ),
      );
    }
    final rightPrice =
        id == PlanId.annual ? (_iap.annualPerWeek() ?? price) : price;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          rightPrice,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            color: Color(0xFF16241F),
          ),
        ),
        Text(
          tr('per week'),
          style: TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w600,
            color: Color(0xFF807A6E),
          ),
        ),
      ],
    );
  }

  void _retryPrices() {
    _iap.loadProducts();
    _snack(tr('Checking the App Store for prices…'));
  }

  String _legalLine() {
    final price = _selected == PlanId.annual
        ? _iap.price(PlanId.annual)
        : _iap.price(PlanId.weekly);
    if (price == null) {
      return tr('Price is loading from the App Store. Tap the price above to retry.');
    }
    final trial = _iap.trialDays(_selected);
    final per = _selected == PlanId.annual ? 'year' : 'week';
    final renew = _selected == PlanId.annual ? 'yearly' : 'weekly';
    final head = trial == null
        ? trArgs('Subscription: {0} per {1}.', [price, tr(per)])
        : trArgs('Free trial, then {0} per {1}.', [price, tr(per)]);
    final trialNote = trial == null
        ? ''
        : tr('The free trial is a one-time offer for new subscribers. ');
    return trArgs(
      tr('{0} Auto-renews {1} unless cancelled at least 24 hours before it ends. {2}Cancel or change your plan in Settings → Apple Account → Subscriptions; refunds are handled by Apple.'),
      [head, tr(renew), trialNote],
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Scaffold(
      backgroundColor: const Color(0xFF0E2A24),
      body: Stack(
        children: [
          // 底：纵向渐变 + 右上 / 左下两个光斑
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: const Alignment(0.0, -1.0),
                  end: const Alignment(0.04, 1.0),
                  colors: const [
                    Color(0xFF0E2A24),
                    Color(0xFF1B443A),
                    Color(0xFF2B5E4F),
                    Color(0xFF4F7A69),
                    Color(0xFF9AA88F),
                    Color(0xFFD3BC96),
                    Color(0xFFF0E2C8),
                    Color(0xFFFBF1DE),
                  ],
                  // 均匀铺开各色标，避免中间出现明显的一道分界
                  stops: const [0.0, 0.15, 0.30, 0.45, 0.59, 0.73, 0.87, 1.0],
                ),
              ),
            ),
          ),
          // 两处光斑都铺满整屏再按中心定位：
          // 以前光斑被自己的容器裁掉，渐变没淡到 0 就切断，屏幕上就多出一道横线
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.64, -0.92),
                  radius: 0.90,
                  colors: [
                    const Color(0xFFC6E0CB).withValues(alpha: 0.40),
                    const Color(0xFFC6E0CB).withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.84, 1.0),
                  radius: 1.05,
                  colors: [
                    const Color(0xFFECC48E).withValues(alpha: 0.55),
                    const Color(0xFFECC48E).withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ),

          // 只用顶部安全区：底部留给白色面板自己垫，避免屏幕最下面露一条渐变
          SafeArea(
            bottom: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints:
                        BoxConstraints(minHeight: constraints.maxHeight),
                    child: Column(
                      // 面板贴着屏幕底边，内容不足一屏时也不会在下面留空
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _hero(),
                        _sheet(context),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          // 右上关闭（用图标画叉，别再用两条旋转细条——细条会自己偏到一边）
          Positioned(
            top: 8 + media.padding.top,
            right: 18,
            child: GestureDetector(
              onTap: widget.onDone,
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.20),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.close_rounded,
                  size: 20,
                  color: Color(0xFFF5F1E6),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 商店后台给这一档配的免费试用天数；没配就是 null
  int? get _trialDays => _iap.trialDays(_selected);

  /// 顶部：品牌 → FREE → for N days → 标语 → 主按钮
  /// 尺寸按 `付费墙-FREE版.html`（1170×2532，1pt = 3px）折算
  Widget _hero() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 84, 28, 0),
      child: Column(
        children: [
          // 品牌名和正文同一套无衬线字，首字母大写
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: const [
              Text(
                'Voicebrain',
                style: TextStyle(
                  fontSize: 29,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  color: Color(0xFFF7F3E6),
                ),
              ),
              SizedBox(width: 6),
              Padding(
                padding: EdgeInsets.only(top: 2),
                child: StarLogo(size: 21, color: Color(0xFFEBC163)),
              ),
            ],
          ),
          const SizedBox(height: 17),
          Text(
            widget.headline ?? (_trialDays != null ? 'FREE' : tr('Voicebrain Pro')),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: widget.headline == null ? 75 : 34,
              height: 0.98,
              fontWeight: FontWeight.w800,
              letterSpacing: widget.headline == null ? -3 : -0.6,
              color: const Color(0xFFFBF7EA),
              shadows: const [
                Shadow(
                  color: Color(0x29000000),
                  blurRadius: 16,
                  offset: Offset(0, 3),
                ),
              ],
            ),
          ),
          const SizedBox(height: 7),
          if (widget.subline != null || _trialDays != null)
          Text(
            widget.subline ?? tr('free trial'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              height: 1.2,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
              color: Color(0xADF6F2E8),
            ),
          ),
          const SizedBox(height: 10),
          // 苹果 3.1.2：免费试用要写清楚谁有资格，否则回头客以为还能白拿 7 天
          // 试用已结束的语境不写这句
          if (widget.headline == null && _trialDays != null)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 18),
              child: Text(
                tr('This free trial is for new users only. If you have had a trial or a subscription before, your plan starts and bills right away.'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.35,
                  color: Color(0xB3F6F2E8),
                ),
              ),
            ),
          const SizedBox(height: 20),
          Text(
            tr('Turn on your\nSecond brain.'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 31,
              height: 1.16,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
              color: Color(0xFFFBF7EA),
              shadows: [
                Shadow(
                  color: Color(0x29000000),
                  blurRadius: 16,
                  offset: Offset(0, 3),
                ),
              ],
            ),
          ),
          const SizedBox(height: 35),
          _cta(),
        ],
      ),
    );
  }

  Widget _sheet(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 13),
      decoration: const BoxDecoration(
        color: Color(0xFFFDFBF6),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        boxShadow: [
          // 阴影压淡一点，免得在青色渐变上压出一条深色横带
          BoxShadow(
            color: Color(0x1F0E221C),
            blurRadius: 48,
            offset: Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _planCard(PlanId.annual),
            const SizedBox(height: 8),
            _planCard(PlanId.weekly),
            const SizedBox(height: 10),
            Container(
              height: 1,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              color: const Color(0xFFE6E1D5),
            ),
            const SizedBox(height: 9),
            Text(
              _legalLine(),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 9,
                height: 1.6,
                color: Color(0xFF8B8579),
              ),
            ),
            const SizedBox(height: 5),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _link(tr('Restore purchase'), _restore),
                  _link('Privacy', _openPrivacy),
                  _link('Terms', _openTerms),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _planCard(PlanId id) {
    final sel = _selected == id;
    final price = _iap.product(id)?.price;
    final subLine = price == null
        ? (id == PlanId.annual
            ? tr('per year')
            : tr('per week'))
        : trArgs('{0} / {1}', [price, tr(id == PlanId.annual ? 'year' : 'week')]);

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
                        TextSpan(
                          text: '   ',
                          style: TextStyle(fontSize: 15),
                        ),
                        TextSpan(
                          text: _iap.trialDays(id) != null ? tr('free trial') : '',
                          style: const TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF9AA09C),
                          ),
                        ),
                        TextSpan(
                          text: '  ',
                          style: TextStyle(fontSize: 9),
                        ),
                        TextSpan(
                          text: tr('Cancel anytime'),
                          style: const TextStyle(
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


  Widget _cta() {
    // 按钮里用 StackFit.expand，箭头才能贴到最右边；
    // 以前 Stack 只跟文字一样宽，箭头被摆到文字上，看起来像两个字叠一起
    final trial = _iap.trialDays(_selected);
    final label = _busy
        ? tr('Connecting…')
        : (_iap.product(_selected) == null
            ? tr('Loading price…')
            : (trial != null
                ? tr('Start free trial')
                : tr('Continue')));
    return GestureDetector(
      onTap: _buy,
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

  Widget _link(String text, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Text(
          text,
          style: const TextStyle(fontSize: 10, color: Color(0xFF9C968A)),
        ),
      ),
    );
  }

  void _openPrivacy() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const PrivacyPolicyPage()),
    );
  }

  void _openTerms() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const TermsPage()),
    );
  }
}
