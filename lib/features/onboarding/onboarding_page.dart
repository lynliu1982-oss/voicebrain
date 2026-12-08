/// 五页引导页（原生动画，无 WebView / Lottie）。
///
/// 像素与时间轴按 `D:\app订阅项目\_引导页预览\` 的 HTML 稿实现：
///  1. 录音转文字 —— 声波 icon、ripple、逐词副标（薄荷绿）
///  2. AI 要点 —— 转写卡 → Summarize → Key points（蓝）
///  3. 待办 —— 笔记卡 → Extract to-dos → 待办卡（紫）
///  4. 日记本 —— 按钮与笔记小卡同出，点按后卡片与正文一起出现（粉）
///  5. Ask AI —— 打字、回答卡展开把 4 张纪要卡推下去（金）
///
/// 画布按 390×844 设计（左右 28 / slide 内 32），用 PageView + 底部五点。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import '../../i18n/strings.dart';
import '../../../i18n/ttext.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'star_logo.dart';

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final PageController _pc = PageController();
  int _index = 0;

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  void _next() {
    if (_index < 4) {
      _pc.nextPage(
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    } else {
      widget.onFinished();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F3EA),
      body: PageView(
        controller: _pc,
        onPageChanged: (i) => setState(() => _index = i),
        children: [
          _SlideOne(onNext: _next),
          _SlideTwo(onNext: _next),
          _SlideTodo(onNext: _next),
          _SlideDiary(onNext: _next),
          _SlideThree(onNext: _next),
        ],
      ),
    );
  }
}

// ───────────────────────────── 公共件 ─────────────────────────────

/// 底部圆点 + 主按钮。pDots / pBtn 是该页时间轴算出的 0→1 进度。
class _Footer extends StatelessWidget {
  const _Footer({
    required this.index,
    required this.onTap,
    required this.idleDot,
    required this.activeDot,
    required this.btnBg,
    required this.btnFg,
    required this.pDots,
    required this.pBtn,
    this.btnHeight = 56,
  });

  final int index;
  final VoidCallback onTap;
  final Color idleDot;
  final Color activeDot;
  final Color btnBg;
  final Color btnFg;
  final double pDots;
  final double pBtn;
  final double btnHeight;

  static const int _dotCount = 5;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Opacity(
            opacity: pDots,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (int i = 0; i < _dotCount; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 260),
                      width: i == index ? 22 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: i == index ? activeDot : idleDot,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Opacity(
            opacity: pBtn,
            child: Transform.translate(
              offset: Offset(0, 10 * (1 - pBtn)),
              child: GestureDetector(
                onTap: onTap,
                behavior: HitTestBehavior.opaque,
                child: Container(
                  width: double.infinity,
                  height: btnHeight,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: btnBg,
                    borderRadius: BorderRadius.circular(btnHeight / 2),
                  ),
                  child: Text(
                    'Continue',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: btnFg,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

double _p(double t, double start, double dur) =>
    ((t - start) / dur).clamp(0.0, 1.0);

/// 时间轴 controller：按毫秒算进度。
///
/// [loop] = false 时只播一次，停在最后一帧（引导页第 1 页要求）。
class _Timeline extends StatefulWidget {
  const _Timeline({
    required this.periodMs,
    required this.builder,
    this.loop = true,
  });

  final double periodMs;
  final Widget Function(BuildContext, double t) builder;
  final bool loop;

  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline>
    with SingleTickerProviderStateMixin {
  AnimationController? _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: widget.periodMs.round()),
    );
    if (widget.loop) {
      _c!.repeat();
    } else {
      _c!.forward();
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c!,
      builder: (context, _) => widget.builder(
        context,
        _c!.value * widget.periodMs,
      ),
    );
  }
}

// ───────────────────────────── 页 1 ─────────────────────────────

// ───────────────────────────── 页 1 ─────────────────────────────

class _SlideOne extends StatelessWidget {
  const _SlideOne({required this.onNext});
  final VoidCallback onNext;

  static const _accent = Color(0xFF2E6B5E);
  static const _body = Color(0xFF1B1B1B);
  static const _msg =
      "Say it and it's written down — every word saved as a note.";

  /// 时间轴（毫秒）：和效果片一致
  static const _downAt = 3550.0; // 按下，一直按住
  static const _upAt = 5350.0; // 文字全部打完才放开
  static const _typeAt = 3900.0;
  static const _typeDur = 1400.0;

  static const _titleStyle = TextStyle(
    fontSize: 40.7,
    height: 1.07,
    fontWeight: FontWeight.w800,
    letterSpacing: -1.8,
    color: _body,
  );

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(-0.13, -1),
          end: Alignment(0.13, 1),
          colors: [Color(0xFFDEEFE6), Color(0xFFF1F3EA), Color(0xFFFAEEDA)],
          stops: [0.0, 0.42, 1.0],
        ),
      ),
      child: SafeArea(
        child: _Timeline(
          periodMs: 6000,
          loop: false,
          builder: (context, t) {
            final pressed = t >= _downAt && t < _upAt;
            final hold = (_p(t, _downAt, 120) - _p(t, _upAt, 160))
                .clamp(0.0, 1.0);
            final typed = (_msg.length *
                    _p(t, _typeAt, _typeDur))
                .round();

            return Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(28, 36, 28, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _LogoMark(appear: _p(t, 0, 420)),
                        const SizedBox(height: 13),
                        ClipRect(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _riseText(
                                p: _p(t, 1500, 420),
                                child: const Text('Say it.',
                                    style: _titleStyle),
                              ),
                              _riseText(
                                p: _p(t, 1900, 420),
                                child: const Text("It's written down.",
                                    style: _titleStyle),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        _TranscriptCard(
                          appear: _p(t, 2500, 420),
                          pressed: pressed,
                          text: _msg.substring(0, typed),
                        ),
                        const SizedBox(height: 32),
                        _MicArea(
                          appear: _p(t, 3000, 380),
                          hold: hold,
                          pressed: pressed,
                          t: t,
                          downAt: _downAt,
                        ),
                      ],
                    ),
                  ),
                ),
                _Footer(
                  index: 0,
                  onTap: onNext,
                  idleDot: const Color(0xFFCAC4D0),
                  activeDot: _accent,
                  btnBg: _accent,
                  btnFg: Colors.white,
                  pDots: 1,
                  pBtn: 1,
                  btnHeight: 50,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 大号 logo：外圈 500 / 内圈 416 / 圆角砖 340（按 1170 画布折算成 pt）
class _LogoMark extends StatelessWidget {
  const _LogoMark({required this.appear});

  final double appear;

  static const _accent = Color(0xFF2E6B5E);

  // (left, top, height)，宽度 3。左右两组以砖块中心 83.35 对称，垂直居中于砖块（中心 83.35），
  // 左侧收在砖块内沿之前、右侧从麦克风右缘之外起，避免压住麦克风与圆角边。
  static const _bars = [
    (32.7, 73.9, 19.0),
    (40.3, 68.4, 30.0),
    (47.9, 72.2, 22.3),
    (115.8, 72.2, 22.3),
    (123.4, 66.2, 34.3),
    (131.0, 72.9, 21.0),
  ];

  @override
  Widget build(BuildContext context) {
    final e = Curves.easeOut.transform(appear.clamp(0.0, 1.0));
    return Opacity(
      opacity: e,
      child: Transform.scale(
        scale: 0.86 + 0.14 * e,
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 166.7,
          height: 166.7,
          child: Stack(
            children: [
              _ring(166.7, 0, _accent.withValues(alpha: 0.14)),
              _ring(138.7, 14, _accent.withValues(alpha: 0.22)),
              Positioned(
                left: 26.7,
                top: 26.7,
                child: Container(
                  width: 113.3,
                  height: 113.3,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(32),
                  ),
                  child: SvgPicture.string(
                    _micLineSvg,
                    width: 54.3,
                    height: 54.3,
                    colorFilter:
                        const ColorFilter.mode(_accent, BlendMode.srcIn),
                  ),
                ),
              ),
              for (final b in _bars)
                Positioned(
                  left: b.$1,
                  top: b.$2,
                  child: Container(
                    width: 3,
                    height: b.$3,
                    decoration: BoxDecoration(
                      color: const Color(0xFF93A09A).withValues(alpha: 0.62),
                      borderRadius: BorderRadius.circular(1.7),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _ring(double size, double offset, Color color) {
    return Positioned(
      left: offset,
      top: offset,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: color, width: 1),
        ),
      ),
    );
  }
}

/// 转写卡：按住 mic 时在这里逐字出字
class _TranscriptCard extends StatelessWidget {
  const _TranscriptCard({
    required this.appear,
    required this.pressed,
    required this.text,
  });

  final double appear;
  final bool pressed;
  final String text;

  @override
  Widget build(BuildContext context) {
    final e = Curves.easeOut.transform(appear.clamp(0.0, 1.0));
    return Opacity(
      opacity: e,
      child: Transform.translate(
        offset: Offset(0, 11 * (1 - e)),
        child: Container(
          width: double.infinity,
          height: 130.7,
          padding: const EdgeInsets.fromLTRB(16, 16.7, 16, 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14.7),
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xF2FFFFFF), Color(0xEBFFFDF6)],
            ),
            border: Border.all(
              color: const Color(0xFF2E6B5E).withValues(alpha: 0.12),
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1A2E6B5E),
                blurRadius: 21,
                offset: Offset(0, 8.7),
              ),
            ],
          ),
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 6.7,
                        height: 6.7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: pressed
                              ? const Color(0xFF2E6B5E)
                              : const Color(0xFFC9C2B2),
                        ),
                      ),
                      const SizedBox(width: 5.3),
                      const Text(
                        'LIVE TRANSCRIPT',
                        style: TextStyle(
                          fontSize: 7.3,
                          height: 1.2,
                          letterSpacing: 0.87,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFB3AC9C),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: Text(
                      text,
                      style: TextStyle(
                        fontSize: 15.3,
                        height: 1.42,
                        color: pressed
                            ? const Color(0xFF1F2A25)
                            : const Color(0xFFB5AE9E),
                      ),
                    ),
                  ),
                ],
              ),
              const Positioned(
                left: 0,
                bottom: 0,
                child: Text(
                  'Saved automatically as a note',
                  style: TextStyle(fontSize: 8.7, color: Color(0xFFC6BFAF)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 底部麦克风：按住不放，四周出声波，标签随状态切换
class _MicArea extends StatelessWidget {
  const _MicArea({
    required this.appear,
    required this.hold,
    required this.pressed,
    required this.t,
    required this.downAt,
  });

  final double appear;
  final double hold;
  final bool pressed;
  final double t;
  final double downAt;

  static const _accent = Color(0xFF2E6B5E);
  static const _size = 65.3;
  static const _cycle = 1100.0;

  @override
  Widget build(BuildContext context) {
    final e = Curves.easeOut.transform(appear.clamp(0.0, 1.0));
    return Opacity(
      opacity: e,
      child: Transform.translate(
        offset: Offset(0, 8 * (1 - e)),
        child: SizedBox(
          width: double.infinity,
          height: 113.3,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: 12,
                child: Center(
                  child: SizedBox(
                    width: _size,
                    height: _size,
                    child: Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        for (int i = 0; i < 3; i++) _wave(i),
                        _button(),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 87.3,
                child: Text(
                  pressed
                      ? 'Listening — release to stop'
                      : 'Press and hold to speak',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 9,
                    letterSpacing: 0.2,
                    color: Color(0xFF7C8A80),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 从麦克风向外扩散的声波，三圈错开
  Widget _wave(int i) {
    final phase = (((t - downAt) / _cycle) + i * 0.34) % 1.0;
    final p = phase < 0 ? phase + 1 : phase;
    final vis = hold * (1 - p);
    final scale = 1 + 0.95 * math.pow(p, 0.8);
    return Transform.scale(
      scale: scale,
      child: Container(
        width: _size,
        height: _size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: _accent.withValues(
              alpha: (0.62 * vis * math.pow(1 - p, 0.6)).clamp(0.0, 1.0),
            ),
            width: 1.3,
          ),
        ),
      ),
    );
  }

  Widget _button() {
    return Transform.scale(
      scale: 1 - 0.05 * hold,
      child: Container(
        width: _size,
        height: _size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: pressed
                ? const [Color(0xFF24594B), Color(0xFF1B4034)]
                : const [Color(0xFF35786A), Color(0xFF245B4F)],
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x4D245B4F),
              blurRadius: 15,
              offset: Offset(0, 6.7),
            ),
          ],
        ),
        child: SvgPicture.string(
          _micLineSvg,
          width: 28.7,
          height: 28.7,
          colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
        ),
      ),
    );
  }
}

/// 设计稿那个线描麦克风
const _micLineSvg = '<svg viewBox="0 0 46 46" xmlns="http://www.w3.org/2000/svg" '
    'fill="none" stroke="#2E6B5E" stroke-width="3" stroke-linecap="round">'
    '<rect x="16" y="5" width="14" height="25" rx="7"/>'
    '<path d="M9 22v3a14 14 0 0 0 28 0v-3"/>'
    '<line x1="23" y1="39" x2="23" y2="44"/>'
    '<line x1="15" y1="44" x2="31" y2="44"/>'
    '</svg>';

Widget _riseText({required double p, required Widget child}) {
  final e = Curves.easeOut.transform(p);
  return Opacity(
    opacity: e,
    child: Transform.translate(offset: Offset(0, 16 * (1 - e)), child: child),
  );
}

// ───────────────────────────── 页 2 ─────────────────────────────

class _SlideTwo extends StatelessWidget {
  const _SlideTwo({required this.onNext});
  final VoidCallback onNext;

  static const _accent = Color(0xFF2B6BD1);

  @override
  Widget build(BuildContext context) {
    const lines = [
      'Launch is moved to the 28th.',
      'Design still needs two more screens.',
      'Sarah takes the QA pass on Friday.',
      'Budget is approved as it is.',
    ];
    const points = [
      'Launch moves to Nov 28',
      'Design needs 2 more screens',
      'Sarah runs QA on Friday',
    ];

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(-0.32, -1),
          end: Alignment(0.32, 1),
          // 比稿子略加一点对比，否则这一页看起来像纯色底
          colors: [Color(0xFFC4DEF6), Color(0xFFEDF3FC), Color(0xFFCEE0F8)],
          stops: [0.0, 0.45, 1.0],
        ),
      ),
      child: SafeArea(
        child: _Timeline(
          periodMs: 4100,
          loop: false,
          builder: (context, t) {
            final pTitle = _p(t, 180, 360);
            final pCard = _p(t, 520, 380);
            final pAi = _p(t, 1350, 320);
            final pressed = t >= 2000 && t < 2130;
            final pPoints = _p(t, 2200, 380);

            return Column(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _riseText(
                          p: pTitle,
                          child: Text.rich(
                            TextSpan(children: [
                              TextSpan(text: tr('Say it once.\n')),
                              TextSpan(text: tr('Get the points.')),
                            ]),
                            style: TextStyle(
                              fontSize: 36,
                              height: 1.12,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.7,
                              color: Color(0xFF1B1B1B),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        _riseText(
                          p: pTitle,
                          child: const SizedBox(
                            width: 300,
                            child: Text(
                              'AI reads the whole transcript and keeps '
                              'only what matters.',
                              style: TextStyle(
                                fontSize: 15,
                                height: 1.45,
                                color: Color(0xFF4B4B4F),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 26),

                        // 转写卡
                        Opacity(
                          opacity: pCard,
                          child: Transform.translate(
                            offset: Offset(0, 18 * (1 - pCard)),
                            child: Transform.scale(
                              scale: 0.98 + 0.02 * Curves.easeOutBack
                                  .transform(pCard.clamp(0.0, 1.0)),
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(
                                  18,
                                  18,
                                  18,
                                  64,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(20),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x1A264037),
                                      blurRadius: 24,
                                      offset: Offset(0, 8),
                                    ),
                                  ],
                                ),
                                child: Stack(
                                  children: [
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'WEEKLY SYNC · TUE 10:12',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.6,
                                            color: Color(0xFF9A968E),
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        for (int i = 0; i < lines.length; i++)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              bottom: 2,
                                            ),
                                            child: _riseText(
                                              p: _p(t, 800 + i * 120, 260),
                                              child: Text(
                                                lines[i],
                                                style: const TextStyle(
                                                  fontSize: 13.5,
                                                  height: 1.62,
                                                  color: Color(0xFF5A5650),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    Positioned(
                                      right: -4,
                                      bottom: -50,
                                      child: Opacity(
                                        opacity: pAi,
                                        child: Transform.translate(
                                          offset: Offset(0, 8 * (1 - pAi)),
                                          child: Transform.scale(
                                            scale: pressed ? 0.94 : 1,
                                            child: _AiPill(
                                              pressed: pressed,
                                              breathing: t >= 2100,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 16),

                        // 要点卡
                        Opacity(
                          opacity: pPoints,
                          child: Transform.translate(
                            offset: Offset(0, 16 * (1 - pPoints)),
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(
                                18,
                                16,
                                18,
                                18,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(20),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x1A264037),
                                    blurRadius: 24,
                                    offset: Offset(0, 8),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: const [
                                      Icon(Icons.check,
                                          size: 14, color: Color(0xFF2B6BD1)),
                                      SizedBox(width: 7),
                                      Text(
                                        'KEY POINTS',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.6,
                                          color: Color(0xFF1E5BBB),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  for (int i = 0; i < points.length; i++)
                                    _riseText(
                                      p: _p(t, 2360 + i * 140, 320),
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 10,
                                        ),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: 7,
                                              ),
                                              child: Container(
                                                width: 6,
                                                height: 6,
                                                decoration: BoxDecoration(
                                                  color: const Color(
                                                      0xFF2B6BD1),
                                                  borderRadius:
                                                      BorderRadius.circular(3),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Text(
                                                points[i],
                                                style: const TextStyle(
                                                  fontSize: 13.5,
                                                  height: 1.45,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFF1F2937),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                _Footer(
                  index: 1,
                  onTap: onNext,
                  idleDot: const Color(0xFFCAC4D0),
                  activeDot: _accent,
                  btnBg: _accent,
                  btnFg: Colors.white,
                  pDots: _p(t, 3300, 300),
                  pBtn: _p(t, 3480, 340),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Summarize 胶囊，带 aiPulse 呼吸光圈；按下时变实心蓝
class _AiPill extends StatefulWidget {
  const _AiPill({required this.pressed, required this.breathing});
  final bool pressed;
  final bool breathing;

  @override
  State<_AiPill> createState() => _AiPillState();
}

class _AiPillState extends State<_AiPill>
    with SingleTickerProviderStateMixin {
  AnimationController? _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = widget.pressed ? const Color(0xFF2B6BD1) : const Color(0xFFEDF5FE);
    final fg = widget.pressed ? Colors.white : const Color(0xFF1E5BBB);
    return AnimatedBuilder(
      animation: _c!,
      builder: (context, child) {
        final breath = widget.breathing && !widget.pressed
            ? 0.16 * (0.5 - 0.5 * (1 - (2 * _c!.value - 1).abs()))
            : 0.0;
        return Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(19),
            border: Border.all(
              color: widget.pressed
                  ? const Color(0xFF2B6BD1)
                  : const Color(0xFFBCD6F3),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF22A378).withValues(alpha: breath),
                blurRadius: 0,
                spreadRadius: 7 * breath,
              ),
            ],
          ),
          child: child,
        );
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.auto_awesome, size: 16, color: fg),
          const SizedBox(width: 7),
          Text(
            'Summarize',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── 页 3 ─────────────────────────────

class _SlideThree extends StatelessWidget {
  const _SlideThree({required this.onNext});
  final VoidCallback onNext;

  static const _gold = Color(0xFFB4880F);
  static const _cta = Color(0xFFE8B530);
  static const _question = 'When is the launch?';

  @override
  Widget build(BuildContext context) {
    final cards = const [
      ('PRODUCT SYNC', 'Launch moved to Nov 28, QA Friday.'),
      ('CLIENT CALL', 'Pricing agreed at 12k, invoice Monday.'),
      ('LECTURE', 'Chapter 3 — memory and attention.'),
      ('INTERVIEW', 'Candidate strong on data, next round.'),
    ];

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(-0.32, -1),
          end: Alignment(0.32, 1),
          colors: [Color(0xFFFCF3DA), Color(0xFFFFFDF7), Color(0xFFF8EBC8)],
          stops: [0.0, 0.5, 1.0],
        ),
      ),
      child: SafeArea(
        child: _Timeline(
          periodMs: 5200,
          loop: false,
          builder: (context, t) {
            final pLogo = _p(t, 160, 550);
            final pHalo = t >= 300;
            final pLn1 = _p(t, 540, 420);
            final pLn2 = _p(t, 780, 420);
            final pSub = _p(t, 980, 380);
            final pAsk = _p(t, 1200, 380);
            final pWall = _p(t, 1460, 400);
            final typedChars =
                ((t - 2000) / 34).clamp(0, _question.length).toInt();
            final sendPressed = t >= 2900 && t < 3050;
            final pAnswer = _p(t, 3150, 620);
            final pAnswerIn = _p(t, 3360, 500);
            final pDots = _p(t, 4400, 350);
            final pBtn = _p(t, 4580, 400);

            return Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(28, 34, 28, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Opacity(
                          opacity: pLogo,
                          child: Transform.scale(
                            scale: 0.85 + 0.15 *
                                Curves.easeOutBack
                                    .transform(pLogo.clamp(0.0, 1.0)),
                            child: _HaloLogo(active: pHalo),
                          ),
                        ),
                        const SizedBox(height: 18),
                        _riseText(
                          p: pLn1,
                          child: const Text(
                            'Ask across all notes.',
                            style: TextStyle(
                              fontSize: 27,
                              height: 1.16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                              color: Color(0xFF16191F),
                            ),
                          ),
                        ),
                        _riseText(
                          p: pLn2,
                          child: const Text(
                            'AI analyzes, sums up.',
                            style: TextStyle(
                              fontSize: 27,
                              height: 1.16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                              color: Color(0xFF16191F),
                            ),
                          ),
                        ),
                        const SizedBox(height: 9),
                        _riseText(
                          p: pSub,
                          child: const SizedBox(
                            width: 310,
                            child: Text(
                              'Summaries, analysis and conclusions drawn from '
                              'every note you saved.',
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.45,
                                color: Color(0xFF41474F),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),

                        // Ask 输入框
                        Opacity(
                          opacity: pAsk,
                          child: Transform.translate(
                            offset: Offset(0, 12 * (1 - pAsk)),
                            child: Container(
                              height: 50,
                              padding:
                                  const EdgeInsets.fromLTRB(15, 0, 7, 0),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(25),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x29785A14),
                                    blurRadius: 26,
                                    offset: Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.auto_awesome,
                                      size: 16, color: _gold),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: typedChars == 0
                                        ? Row(
                                            children: const [
                                              Text(
                                                'Ask your notes…',
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  color: Color(0xFFA3ABB6),
                                                ),
                                              ),
                                              _Caret(),
                                            ],
                                          )
                                        : Row(
                                            children: [
                                              Text(
                                                _question.substring(
                                                    0, typedChars),
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  color: Color(0xFF1C222B),
                                                ),
                                              ),
                                              const _Caret(),
                                            ],
                                          ),
                                  ),
                                  Transform.scale(
                                    scale: sendPressed ? 0.9 : 1,
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: sendPressed
                                            ? const Color(0xFF7E5C08)
                                            : _gold,
                                        borderRadius:
                                            BorderRadius.circular(18),
                                      ),
                                      child: const Icon(
                                        Icons.arrow_forward,
                                        size: 16,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                        // 回答卡：高度增长把下面 4 张卡推下去（不遮挡）
                        _AnswerCard(pExpand: pAnswer, pIn: pAnswerIn),

                        const SizedBox(height: 14),

                        // 4 张纪要卡 2×2
                        Opacity(
                          opacity: pWall,
                          child: Transform.translate(
                            offset: Offset(0, 12 * (1 - pWall)),
                            child: GridView.count(
                              crossAxisCount: 2,
                              mainAxisSpacing: 10,
                              crossAxisSpacing: 10,
                              childAspectRatio: 1.62,
                              physics: const NeverScrollableScrollPhysics(),
                              shrinkWrap: true,
                              children: [
                                for (final c in cards)
                                  Container(
                                    padding: const EdgeInsets.fromLTRB(
                                        12, 11, 12, 13),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: _gold.withValues(alpha: 0.13),
                                      ),
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Color(0x20785A14),
                                          blurRadius: 20,
                                          offset: Offset(0, 8),
                                        ),
                                      ],
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          c.$1,
                                          style: const TextStyle(
                                            fontSize: 8.5,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.4,
                                            color: Color(0xFF8C94A0),
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          c.$2,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            height: 1.38,
                                            color: Color(0xFF3C424B),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                _Footer(
                  index: 4,
                  onTap: onNext,
                  idleDot: const Color(0xFFE3D5AF),
                  activeDot: _gold,
                  btnBg: _cta,
                  btnFg: const Color(0xFF3D2C00),
                  pDots: pDots,
                  pBtn: pBtn,
                  btnHeight: 52,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Caret extends StatefulWidget {
  const _Caret();

  @override
  State<_Caret> createState() => _CaretState();
}

class _CaretState extends State<_Caret> with SingleTickerProviderStateMixin {
  AnimationController? _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c!,
      builder: (context, _) => Opacity(
        opacity: _c!.value < 0.5 ? 1 : 0,
        child: Container(
          width: 1.5,
          height: 14,
          margin: const EdgeInsets.only(left: 1),
          color: const Color(0xFFB4880F),
        ),
      ),
    );
  }
}

class _HaloLogo extends StatefulWidget {
  const _HaloLogo({required this.active});
  final bool active;

  @override
  State<_HaloLogo> createState() => _HaloLogoState();
}

class _HaloLogoState extends State<_HaloLogo>
    with SingleTickerProviderStateMixin {
  AnimationController? _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    )..repeat();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c!,
      builder: (context, child) {
        final p = _c!.value;
        final scale = 0.9 + 0.32 * Curves.easeOut.transform(p);
        final opacity = widget.active ? 0.5 * (1 - p) : 0.0;
        return SizedBox(
          width: 72,
          height: 72,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: Transform.scale(
                  scale: scale,
                  child: Opacity(
                    opacity: opacity,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(
                          color: const Color(0xFFC99327).withValues(alpha: 0.26),
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: const Color(0xFFC99327).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(22),
                ),
                alignment: Alignment.center,
                child: const StarLogo(
                  size: 40,
                  color: Color(0xFFB4880F),
                  strokeWidth: 2.2,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// AI 回答卡：max-height 0 → 124 的增长（把下方内容整体推下去）
class _AnswerCard extends StatelessWidget {
  const _AnswerCard({required this.pExpand, required this.pIn});
  final double pExpand;
  final double pIn;

  @override
  Widget build(BuildContext context) {
    const gold = Color(0xFFB4880F);
    final curve =
        const Cubic(0.22, 0.61, 0.36, 1).transform(pExpand.clamp(0.0, 1.0));
    return ClipRect(
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: curve,
        child: Padding(
          padding: EdgeInsets.only(top: 14 * curve),
          child: Opacity(
            opacity: curve > 0 ? 1 : 0,
            child: Stack(
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(17, 12, 15, 13),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x29785A14),
                        blurRadius: 34,
                        offset: Offset(0, 14),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Opacity(
                        opacity: pIn,
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 2),
                              decoration: BoxDecoration(
                                color: gold,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: const Text(
                                'AI',
                                style: TextStyle(
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.7,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              'from 3 notes · Nov 12',
                              style: TextStyle(
                                fontSize: 10,
                                color: Color(0xFF8C94A0),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 7),
                      Opacity(
                        opacity: pIn,
                        child: Text.rich(
                          TextSpan(children: [
                            TextSpan(text: tr('The launch moved to ')),
                            TextSpan(
                              text: 'Nov 28',
                              style: TextStyle(color: Color(0xFF7E5C08)),
                            ),
                            TextSpan(
                                text: '. Design still owes two screens, '
                                    'and Sarah runs QA on '),
                            TextSpan(
                              text: 'Friday',
                              style: TextStyle(color: Color(0xFF7E5C08)),
                            ),
                            TextSpan(text: tr('.')),
                          ]),
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.5,
                            color: Color(0xFF252B35),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // 左侧金色竖条
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: Container(
                    width: 4,
                    decoration: const BoxDecoration(
                      borderRadius: BorderRadius.horizontal(
                        left: Radius.circular(16),
                      ),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xFFEBC163), Color(0xFFB4880F)],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ───────────────────────────── 页 3 · 待办（紫） ─────────────────────────────

const _kPurple = Color(0xFF6B45B0);
const _kPurpleDeep = Color(0xFF4E2F87);
const _kPurpleSoft = Color(0xFFF2ECFB);
const _kPurpleLine = Color(0xFFCFBEEA);
const _kPurpleBar = Color(0xFF7A54C4);

class _SlideTodo extends StatelessWidget {
  const _SlideTodo({required this.onNext});
  final VoidCallback onNext;

  static const _lines = [
    'Sarah takes the QA pass on Friday.',
    'Invoice has to go out by Monday.',
    'Launch date got moved again.',
  ];

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(-0.32, -1),
          end: Alignment(0.32, 1),
          colors: [Color(0xFFE3D7F7), Color(0xFFF4EFFB), Color(0xFFE6DAF6)],
          stops: [0.0, 0.46, 1.0],
        ),
      ),
      child: SafeArea(
        child: _Timeline(
          periodMs: 6600,
          loop: false,
          builder: (context, t) {
            final pBadge = _p(t, 0, 550);
            final pLn1 = _p(t, 200, 420);
            final pLn2 = _p(t, 420, 420);
            final pSub = _p(t, 720, 380);
            final pNote = _p(t, 1150, 420);
            final pPill = _p(t, 2350, 320);
            final pressed = t >= 3020 && t < 3220;
            final pTodos = _p(t, 3400, 420);

            return Column(
              children: [
                Expanded(
                  child: _centerScroll(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Opacity(
                          opacity: pBadge,
                          child: Transform.scale(
                            scale: 0.85 +
                                0.15 *
                                    Curves.easeOutBack
                                        .transform(pBadge.clamp(0.0, 1.0)),
                            child: Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: _kPurple.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(22),
                              ),
                              child: const Icon(
                                Icons.checklist_rounded,
                                size: 34,
                                color: _kPurple,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        ClipRect(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _riseText(
                                p: pLn1,
                                child: const Text(
                                  'From your notes.',
                                  style: TextStyle(
                                    fontSize: 30,
                                    height: 1.16,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.6,
                                    color: Color(0xFF1A1723),
                                  ),
                                ),
                              ),
                              _riseText(
                                p: pLn2,
                                child: const Text(
                                  'To-dos, extracted.',
                                  style: TextStyle(
                                    fontSize: 30,
                                    height: 1.16,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.6,
                                    color: Color(0xFF1A1723),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        _riseText(
                          p: pSub,
                          child: const SizedBox(
                            width: 310,
                            child: Text(
                              'AI reads every note and pulls out anything you '
                              'still have to do — automatically, so nothing '
                              'spoken gets forgotten.',
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.5,
                                color: Color(0xFF4B4757),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),

                        // 笔记卡
                        Opacity(
                          opacity: pNote,
                          child: Transform.translate(
                            offset: Offset(0, 18 * (1 - pNote)),
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(
                                  16, 14, 16, 14),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(18),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x1C4E2F87),
                                    blurRadius: 22,
                                    offset: Offset(0, 8),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'WEEKLY SYNC · TUE 10:12',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.6,
                                      color: Color(0xFF8B84A0),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  for (int i = 0; i < _lines.length; i++)
                                    _riseText(
                                      p: _p(t, 1500 + i * 220, 320),
                                      child: Padding(
                                        padding:
                                            const EdgeInsets.only(bottom: 2),
                                        child: Text(
                                          _lines[i],
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            height: 1.55,
                                            color: i == _lines.length - 1
                                                ? const Color(0xFFA8A3B4)
                                                : const Color(0xFF4A4653),
                                          ),
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 8),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      Opacity(
                                        opacity: pPill,
                                        child: Transform.scale(
                                          scale: pressed ? 0.9 : 1,
                                          child: Container(
                                            height: 32,
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 12),
                                            decoration: BoxDecoration(
                                              color: pressed
                                                  ? const Color(0xFFE4D9F8)
                                                  : _kPurpleSoft,
                                              borderRadius:
                                                  BorderRadius.circular(16),
                                              border: Border.all(
                                                color: _kPurpleLine,
                                                width: 1.5,
                                              ),
                                            ),
                                            child: const Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(Icons.auto_awesome,
                                                    size: 13,
                                                    color: _kPurpleDeep),
                                                SizedBox(width: 6),
                                                Text(
                                                  'Extract to-dos',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                    color: _kPurpleDeep,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 14),

                        // 待办卡
                        Opacity(
                          opacity: pTodos,
                          child: Transform.translate(
                            offset: Offset(0, 16 * (1 - pTodos)),
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(18),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x214E2F87),
                                    blurRadius: 26,
                                    offset: Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        16, 13, 16, 9),
                                    child: Row(
                                      children: const [
                                        Icon(Icons.check,
                                            size: 14, color: _kPurple),
                                        SizedBox(width: 7),
                                        Text(
                                          'TO DO',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.6,
                                            color: _kPurpleDeep,
                                          ),
                                        ),
                                        Spacer(),
                                        Text(
                                          '2 open',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF9C95AE),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  _TodoRow(
                                    p: _p(t, 3700, 380),
                                    title: 'Sarah runs QA on Friday',
                                    chips: const [
                                      _TodoChip(
                                          icon: Icons.schedule,
                                          label: 'Fri 16:00'),
                                      _TodoChip(
                                          icon: Icons.place_outlined,
                                          label: 'Office'),
                                    ],
                                  ),
                                  _TodoRow(
                                    p: _p(t, 3960, 380),
                                    title: 'Send the invoice to the client',
                                    chips: const [
                                      _TodoChip(
                                          icon: Icons.schedule,
                                          label: 'Mon 10:00'),
                                      _TodoChip(
                                        icon: Icons.place_outlined,
                                        label: 'No place',
                                        faint: true,
                                      ),
                                    ],
                                    last: true,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                _Footer(
                  index: 2,
                  onTap: onNext,
                  idleDot: const Color(0xFFCFC8DE),
                  activeDot: _kPurple,
                  btnBg: _kPurple,
                  btnFg: Colors.white,
                  pDots: _p(t, 4550, 350),
                  pBtn: _p(t, 4720, 400),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _TodoChip extends StatelessWidget {
  const _TodoChip({
    required this.icon,
    required this.label,
    this.faint = false,
  });

  final IconData icon;
  final String label;
  final bool faint;

  @override
  Widget build(BuildContext context) {
    final bg = faint ? const Color(0xFFF3F1EC) : const Color(0xFFF4F0FC);
    final fg = faint ? const Color(0xFFA6A19B) : _kPurpleDeep;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 9, color: fg),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: faint ? FontWeight.w400 : FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _TodoRow extends StatelessWidget {
  const _TodoRow({
    required this.p,
    required this.title,
    required this.chips,
    this.last = false,
  });

  final double p;
  final String title;
  final List<Widget> chips;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: p,
      child: Transform.translate(
        offset: Offset(0, 12 * (1 - p)),
        child: Container(
          decoration: BoxDecoration(
            border: last
                ? null
                : const Border(
                    top: BorderSide(color: Color(0xFFF1EDF8)),
                  ),
          ),
          padding: const EdgeInsets.fromLTRB(13, 9, 16, 11),
          child: Stack(
            children: [
              Positioned(
                left: -13,
                top: 1,
                bottom: 1,
                child: Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: _kPurpleBar,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 17,
                    height: 17,
                    margin: const EdgeInsets.only(top: 2),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: const Color(0xFFCFCAD9),
                        width: 1.6,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 13,
                            height: 1.35,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF241F2E),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Wrap(spacing: 6, runSpacing: 4, children: chips),
                      ],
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
}

// ───────────────────────────── 页 4 · 日记本（粉） ─────────────────────────────

const _kPink = Color(0xFFC4497E);
const _kPinkDeep = Color(0xFFA3305A);
const _kPinkLabel = Color(0xFFC08CA3);

class _SlideDiary extends StatelessWidget {
  const _SlideDiary({required this.onNext});
  final VoidCallback onNext;

  static const _notes = [
    ('10:12', 'Weekly sync'),
    ('14:30', 'Invoice out'),
    ('19:05', 'Walk at dusk'),
  ];

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(-0.32, -1),
          end: Alignment(0.32, 1),
          colors: [Color(0xFFFBE1EC), Color(0xFFFFF6FA), Color(0xFFF7DAE7)],
          stops: [0.0, 0.46, 1.0],
        ),
      ),
      child: SafeArea(
        child: _Timeline(
          periodMs: 5300,
          loop: false,
          builder: (context, t) {
            final pBadge = _p(t, 0, 550);
            final pTitle = _p(t, 250, 420);
            final pSub = _p(t, 480, 380);
            final pHead = _p(t, 1350, 300);
            final pCards = _p(t, 1550, 380);
            final pressed = t >= 1950 && t < 2270;
            final pPlate = _p(t, 2200, 400);
            final pContent = _p(t, 2260, 380);

            return Column(
              children: [
                Expanded(
                  child: _centerScroll(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Opacity(
                          opacity: pBadge,
                          child: Transform.scale(
                            scale: 0.85 +
                                0.15 *
                                    Curves.easeOutBack
                                        .transform(pBadge.clamp(0.0, 1.0)),
                            child: Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: _kPink.withValues(alpha: 0.13),
                                borderRadius: BorderRadius.circular(22),
                              ),
                              child: const Icon(
                                Icons.menu_book_rounded,
                                size: 34,
                                color: _kPink,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        _riseText(
                          p: pTitle,
                          child: const Text(
                            'Your diary book.',
                            style: TextStyle(
                              fontSize: 30,
                              height: 1.16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                              color: Color(0xFF2B1A21),
                            ),
                          ),
                        ),
                        const SizedBox(height: 9),
                        _riseText(
                          p: pSub,
                          child: const SizedBox(
                            width: 316,
                            child: Text(
                              'Every day, AI sums up your notes and writes '
                              'one diary entry for you.',
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.5,
                                color: Color(0xFF5B4351),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),

                        Stack(
                          children: [
                            Positioned.fill(
                              child: Opacity(
                                opacity: pPlate,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: _kPink.withValues(alpha: 0.10),
                                    ),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x29A3305A),
                                        blurRadius: 28,
                                        offset: Offset(0, 12),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(17, 15, 17, 16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Opacity(
                                    opacity: pContent,
                                    child: Row(
                                      children: [
                                        const Icon(Icons.auto_awesome,
                                            size: 12, color: _kPink),
                                        const SizedBox(width: 6),
                                        const Text(
                                          'DIARY',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.7,
                                            color: _kPink,
                                          ),
                                        ),
                                        const Spacer(),
                                        const Text(
                                          '3 NOTES',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: 0.4,
                                            color: _kPinkLabel,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 11),
                                  Opacity(
                                    opacity: pContent,
                                    child: const Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.baseline,
                                      textBaseline: TextBaseline.alphabetic,
                                      children: [
                                        Text(
                                          'November 18',
                                          style: TextStyle(
                                            fontSize: 26,
                                            height: 1.0,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: -0.8,
                                            color: Color(0xFF291A20),
                                          ),
                                        ),
                                        SizedBox(width: 8),
                                        Text(
                                          'TUE',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.6,
                                            color: Color(0xFFC79BB0),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 11),
                                  _riseText(
                                    p: _p(t, 2550, 380),
                                    child: const Text(
                                      'Morning went into the launch deck — the '
                                      'two missing screens finally got agreed '
                                      'on.',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        height: 1.65,
                                        color: Color(0xFF574350),
                                      ),
                                    ),
                                  ),
                                  _riseText(
                                    p: _p(t, 2800, 380),
                                    child: const Text(
                                      'The invoice went out after lunch, then '
                                      'a slow walk at dusk.',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        height: 1.65,
                                        color: Color(0xFF574350),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 13),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      Opacity(
                                        opacity: pCards,
                                        child: Transform.translate(
                                          offset: Offset(0, 8 * (1 - pCards)),
                                          child: Transform.scale(
                                            scale: pressed ? 0.88 : 1,
                                            child: Container(
                                              height: 32,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 13),
                                              decoration: BoxDecoration(
                                                color: pressed
                                                    ? _kPinkDeep
                                                    : _kPink,
                                                borderRadius:
                                                    BorderRadius.circular(16),
                                                boxShadow: [
                                                  const BoxShadow(
                                                    color: Color(0x42A3305A),
                                                    blurRadius: 12,
                                                    offset: Offset(0, 5),
                                                  ),
                                                  if (pressed)
                                                    BoxShadow(
                                                      color: _kPink.withValues(
                                                          alpha: 0.17),
                                                      spreadRadius: 6,
                                                    ),
                                                ],
                                              ),
                                              child: const Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(Icons.edit_outlined,
                                                      size: 12,
                                                      color:
                                                          Color(0xFFFFF7FB)),
                                                  SizedBox(width: 5),
                                                  Text(
                                                    'AI write diary',
                                                    style: TextStyle(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Color(0xFFFFF7FB),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 16),
                        Opacity(
                          opacity: pHead,
                          child: const Text(
                            'SUMMARIZED FROM THESE NOTES',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.7,
                              color: _kPinkLabel,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Opacity(
                          opacity: pCards,
                          child: Transform.translate(
                            offset: Offset(0, 12 * (1 - pCards)),
                            child: Row(
                              children: [
                                for (int i = 0; i < _notes.length; i++) ...[
                                  if (i > 0) const SizedBox(width: 7),
                                  Expanded(
                                    child: Container(
                                      padding: const EdgeInsets.fromLTRB(
                                          8, 8, 8, 9),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius:
                                            BorderRadius.circular(12),
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Color(0x1AA3305A),
                                            blurRadius: 14,
                                            offset: Offset(0, 5),
                                          ),
                                        ],
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              const Icon(Icons.mic_none,
                                                  size: 9, color: _kPink),
                                              const SizedBox(width: 3),
                                              Text(
                                                _notes[i].$1,
                                                style: const TextStyle(
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w700,
                                                  letterSpacing: 0.4,
                                                  color: _kPinkLabel,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 5),
                                          Text(
                                            _notes[i].$2,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 10.5,
                                              height: 1.4,
                                              fontWeight: FontWeight.w500,
                                              color: Color(0xFF4C3A45),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                _Footer(
                  index: 3,
                  onTap: onNext,
                  idleDot: const Color(0xFFEFD2E0),
                  activeDot: _kPink,
                  btnBg: _kPink,
                  btnFg: const Color(0xFFFFF7FB),
                  pDots: _p(t, 3500, 350),
                  pBtn: _p(t, 3660, 400),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 内容在可用高度内垂直居中；超出时可滚动，避免小屏溢出。
Widget _centerScroll({required Widget child}) {
  return LayoutBuilder(
    builder: (context, c) => SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 8),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: c.maxHeight - 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [child],
        ),
      ),
    ),
  );
}
