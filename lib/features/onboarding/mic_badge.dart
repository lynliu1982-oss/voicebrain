/// 会动的麦克风徽标（引导页 1 与付费墙共用）。
///
/// 组成：圆角方形底 + 设计稿原 svg 麦克风 + 两圈扩散 ripple + 两侧 6 根声柱。
/// [color] 决定描边、声柱与底色的色相；[appear] 是 0→1 的出现进度（弹入 + 淡入）。
library;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_svg/flutter_svg.dart';

class MicBadge extends StatefulWidget {
  const MicBadge({
    super.key,
    required this.color,
    this.appear = 1.0,
  });

  final Color color;
  final double appear;

  @override
  State<MicBadge> createState() => _MicBadgeState();
}

class _MicBadgeState extends State<MicBadge> with TickerProviderStateMixin {
  AnimationController? _ripple;
  AnimationController? _pulse;

  @override
  void initState() {
    super.initState();
    _ripple = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    )..repeat();
  }

  @override
  void dispose() {
    _ripple?.dispose();
    _pulse?.dispose();
    super.dispose();
  }

  static final List<(double left, double height, double delay)> _bars = [
    (9, 20, 0),
    (17, 32, 0.18),
    (25, 24, 0.36),
    (92, 24, 0.09),
    (100, 36, 0.27),
    (108, 22, 0.45),
  ];

  @override
  Widget build(BuildContext context) {
    final accent = widget.color;
    final pop = widget.appear.clamp(0.0, 1.0);
    final eased = Curves.easeOutBack.transform(pop);

    return SizedBox(
      width: 120,
      height: 120,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // ripple ×2
          AnimatedBuilder(
            animation: _ripple!,
            builder: (context, _) {
              final children = <Widget>[];
              for (final delay in [0.0, 1200.0]) {
                final p = (((_ripple!.value * 2400 - delay) % 2400) / 2400)
                    .clamp(0.0, 1.0);
                final scale = 0.62 + (2.05 - 0.62) * Curves.easeOut.transform(p);
                final opacity = 0.55 * (1 - p);
                children.add(
                  Positioned.fill(
                    child: Transform.scale(
                      scale: scale,
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: accent.withValues(alpha: opacity * 0.58),
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }
              return Stack(children: children);
            },
          ),

          // icon box
          Opacity(
            opacity: pop,
            child: Transform.scale(
              scale: (0.86 + 0.14 * eased).clamp(0.86, 1.02),
              child: Container(
                width: 120,
                height: 120,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(32),
                ),
                child: SvgPicture.string(
                  _micSvg,
                  width: 58,
                  height: 58,
                  colorFilter: ColorFilter.mode(accent, BlendMode.srcIn),
                ),
              ),
            ),
          ),

          // 声柱
          AnimatedBuilder(
            animation: _pulse!,
            builder: (context, _) {
              return Stack(
                children: [
                  for (final b in _bars)
                    Positioned(
                      left: b.$1,
                      top: 60 - b.$2 / 2,
                      child: _bar(accent, b.$2, b.$3),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _bar(Color color, double height, double delaySec) {
    final raw = ((_pulse!.value - delaySec / 1.15) % 1.0 + 1) % 1.0;
    // 0 → 1 → 0，两端 scaleY .42 / opacity .30，峰值 1.25 / .80
    final bell = 1 - (2 * raw - 1).abs();
    final sy = 0.42 + (1.25 - 0.42) * bell;
    final op = 0.30 + (0.80 - 0.30) * bell;
    return Opacity(
      opacity: op,
      child: Transform.scale(
        scaleY: sy,
        child: Container(
          width: 3.5,
          height: height,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}

/// 设计稿原文的麦克风（引导页 1 的 icon-box 里那张）
const _micSvg = '<svg viewBox="0 0 46 46" xmlns="http://www.w3.org/2000/svg" '
    'fill="none" stroke="#2E6B5E" stroke-width="3" stroke-linecap="round">'
    '<rect x="16" y="5" width="14" height="25" rx="7"/>'
    '<path d="M9 22v3a14 14 0 0 0 28 0v-3"/>'
    '<line x1="23" y1="39" x2="23" y2="44"/>'
    '<line x1="15" y1="44" x2="31" y2="44"/>'
    '</svg>';

/// App 图标那个「麦克风 + 金色双星」的透明版 Logo：只画图形，没有底色块。
class AppIconLogo extends StatelessWidget {
  const AppIconLogo({super.key, this.size = 44});

  final double size;

  @override
  Widget build(BuildContext context) {
    final accent = const Color(0xFF2E6B5E);
    const gold = Color(0xFFE8B53C);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 麦克风本体（与引导页同一个图形）
          Align(
            alignment: const Alignment(-0.18, 0.14),
            child: SvgPicture.string(
              _micSvg,
              width: size * 0.72,
              height: size * 0.72,
              colorFilter: ColorFilter.mode(accent, BlendMode.srcIn),
            ),
          ),
          // 右上大星
          Positioned(
            right: 0,
            top: size * 0.03,
            child: Icon(Icons.star_rounded, size: size * 0.3, color: gold),
          ),
          // 星星右侧的小星
          Positioned(
            right: size * 0.02,
            top: size * 0.34,
            child: Icon(Icons.star_rounded, size: size * 0.17, color: gold),
          ),
        ],
      ),
    );
  }
}

/// 引导页那个麦克风图标的小号版（只有圆角底 + 图标）。
class MicLogo extends StatelessWidget {
  const MicLogo({
    super.key,
    this.color = const Color(0xFF2E6B5E),
    this.size = 40,
  });

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(size * 0.27),
        border: Border.all(color: color.withValues(alpha: 0.22), width: 1),
      ),
      child: SvgPicture.string(
        _micSvg,
        width: size * 0.54,
        height: size * 0.54,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      ),
    );
  }
}

/// 三根会跳的声柱（首页 logo 右侧）。
class SoundWaveBars extends StatefulWidget {
  const SoundWaveBars({
    super.key,
    this.color = const Color(0xFF2E6B5E),
    this.height = 22,
    this.barWidth = 3.0,
    this.gap = 3.0,
  });

  final Color color;
  final double height;
  final double barWidth;
  final double gap;

  @override
  State<SoundWaveBars> createState() => _SoundWaveBarsState();
}

class _SoundWaveBarsState extends State<SoundWaveBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1150),
  )..repeat();

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  /// (相对高度, 相位延迟)
  static const _bars = [(0.55, 0.0), (1.0, 0.28), (0.7, 0.52)];

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        return SizedBox(
          height: widget.height,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (final b in _bars) ...[
                _bar(b.$1, b.$2),
                if (b != _bars.last) SizedBox(width: widget.gap),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _bar(double maxScale, double delay) {
    final raw = ((_pulse.value - delay) % 1.0 + 1) % 1.0;
    final bell = 1 - (2 * raw - 1).abs();
    final sy = 0.35 + (maxScale - 0.35) * bell;
    final op = 0.35 + 0.55 * bell;
    return Opacity(
      opacity: op,
      child: Transform.scale(
        scaleY: sy,
        child: Container(
          width: widget.barWidth,
          height: widget.height,
          decoration: BoxDecoration(
            color: widget.color,
            borderRadius: BorderRadius.circular(widget.barWidth / 2),
          ),
        ),
      ),
    );
  }
}
