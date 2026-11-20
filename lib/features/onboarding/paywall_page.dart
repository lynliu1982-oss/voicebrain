/// 付费墙（引导页之后的全屏页）。
///
/// 视觉按 `D:\app订阅项目\_引导页预览\付费墙-cue风格.html`：
/// 深绿→沙金纵向渐变 + 两处光斑，底部白色面板放两档套餐。
///
/// 价格规则（硬性）：
/// - 显示价只用 `ProductDetails.price`（商店返回的本地化价），不写死美元
/// - 年订"每周折算价" = 年价 rawPrice / 52，保留 2 位小数，货币符号取商店返回
/// - 3 天免费试用由商店后台的 Introductory Offer 配置，文案里只写 3 天
/// - Restore purchase 走 `restorePurchases()`
/// - 合规小字随平台切换（iOS: Apple ID → Subscriptions；Android: Google Play）
library;

import 'package:flutter/material.dart';

import '../../data/iap_service.dart';
import 'mic_badge.dart';
import 'star_logo.dart';

/// 合规链接目标（还没配置正式域名时用户会看到提示，不会跳到无效地址）
const String kPrivacyUrl = '';
const String kTermsUrl = '';

class PaywallPage extends StatefulWidget {
  const PaywallPage({super.key, required this.onDone});

  /// 订阅成功 或 关掉付费墙
  final VoidCallback onDone;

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
      _snack(err ?? 'No active subscription found for this Apple ID.');
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
    );
  }

  /// 商店还没建商品时不要显示「—」占位，宁可不显示价钱
  Widget _priceBlock(PlanId id) {
    final price = _iap.product(id)?.price;
    if (price == null) return const SizedBox.shrink();
    final rightPrice =
        id == PlanId.annual ? (_iap.annualPerWeek() ?? price) : price;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          rightPrice,
          style: const TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
            color: Color(0xFF16241F),
          ),
        ),
        const Text(
          'per week',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: Color(0xFF807A6E),
          ),
        ),
      ],
    );
  }

  String _legalLine() {
    final annualPrice = _iap.price(PlanId.annual);
    if (_selected == PlanId.annual) {
      final p = annualPrice ?? 'the listed price';
      return '3 days free, then $p per year. '
          'Auto-renews yearly unless cancelled 24h before it ends.';
    }
    final weekly = _iap.price(PlanId.weekly) ?? 'the listed price';
    return '3 days free, then $weekly per week. '
        'Auto-renews weekly unless cancelled 24h before it ends.';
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

  Widget _hero() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 58, 26, 0),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: const [
              Text(
                'second brain',
                style: TextStyle(
                  fontFamily: 'Georgia',
                  fontStyle: FontStyle.italic,
                  fontSize: 26,
                  letterSpacing: -0.4,
                  color: Color(0xFFF6F2E6),
                ),
              ),
              SizedBox(width: 7),
              Padding(
                padding: EdgeInsets.only(top: 2),
                child: StarLogo(size: 24, color: Color(0xFFEBC163)),
              ),
            ],
          ),
          const SizedBox(height: 22),
          const Text(
            'Free for 3 days',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 40,
              height: 1.12,
              fontWeight: FontWeight.w800,
              letterSpacing: -1.1,
              color: Color(0xFFF8F4EA),
              shadows: [
                Shadow(
                  color: Color(0x29000000),
                  blurRadius: 16,
                  offset: Offset(0, 2),
                ),
              ],
            ),
          ),
          const Text(
            'Turn on your\nsecond brain.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 30,
              height: 1.24,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              color: Color(0xFFF8F4EA),
              shadows: [
                Shadow(
                  color: Color(0x29000000),
                  blurRadius: 16,
                  offset: Offset(0, 2),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // 原来这里是 "Every recording…" 那行小字，改成引导页 1 会动的麦克风
          SizedBox(
            width: 108,
            height: 108,
            child: FittedBox(
              fit: BoxFit.contain,
              child: MicBadge(color: Color(0xFFE7F1E5)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sheet(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 14),
      decoration: const BoxDecoration(
        color: Color(0xFFFDFBF6),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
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
            const SizedBox(height: 9),
            _planCard(PlanId.weekly),
            const SizedBox(height: 6),
            _cta(),
            const SizedBox(height: 12),
            Text(
              _legalLine(),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 10,
                height: 1.55,
                color: Color(0xFF8B8579),
              ),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _link('Restore purchase', _restore),
                  _link('Privacy', () => _openLegal('Privacy', kPrivacyUrl)),
                  _link('Terms', () => _openLegal('Terms', kTermsUrl)),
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
            ? 'per year'
            : 'per week')
        : (id == PlanId.annual ? '$price / year' : '$price / week');

    return GestureDetector(
      onTap: () => setState(() => _selected = id),
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: sel
            ? const EdgeInsets.fromLTRB(14, 12, 14, 12)
            : const EdgeInsets.fromLTRB(15, 13, 15, 13),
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
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        id.label,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                          color: Color(0xFF16241F),
                        ),
                      ),
                      _badge('3 days free'),
                      _badge('Cancel anytime', ghost: true),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    subLine,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF807A6E),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            _priceBlock(id),
          ],
        ),
      ),
    );
  }

  Widget _badge(String text, {bool ghost = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: ghost ? const Color(0xFFFBE9B8) : const Color(0xFFCFE9D4),
        borderRadius: BorderRadius.circular(20),
        border: ghost
            ? Border.all(color: const Color(0xFFEED8A0))
            : null,
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: ghost ? FontWeight.w700 : FontWeight.w800,
          color: ghost ? const Color(0xFF87631A) : const Color(0xFF1E5B36),
        ),
      ),
    );
  }

  Widget _cta() {
    // 按钮里用 StackFit.expand，箭头才能贴到最右边；
    // 以前 Stack 只跟文字一样宽，箭头被摆到文字上，看起来像两个字叠一起
    final label = _busy ? 'Connecting…' : 'Start free trial';
    return GestureDetector(
      onTap: _buy,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 66,
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment(-1, 0),
            end: Alignment(1, 0),
            colors: [Color(0xFF1B4A3E), Color(0xFF123029), Color(0xFF0A1B17)],
            stops: [0.0, 0.45, 1.0],
          ),
          borderRadius: BorderRadius.circular(33),
          boxShadow: const [
            BoxShadow(
              color: Color(0x6B081A16),
              blurRadius: 26,
              offset: Offset(0, 10),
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
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.1,
                  color: Color(0xFFF6F2E6),
                ),
              ),
            ),
            const Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: EdgeInsets.only(right: 26),
                child: Icon(
                  Icons.arrow_forward_rounded,
                  size: 24,
                  color: Color(0xFFEBF3EC),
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
          style: const TextStyle(fontSize: 12, color: Color(0xFF9C968A)),
        ),
      ),
    );
  }

  void _openLegal(String name, String url) {
    if (url.isEmpty) {
      _snack('$name link is not set up yet.');
      return;
    }
    _snack('$name: $url');
  }
}
