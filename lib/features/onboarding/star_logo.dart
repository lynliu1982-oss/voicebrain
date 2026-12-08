/// 双四角星 Logo（设计稿给的 viewBox 48 路径），用 flutter_svg 画。
///
/// 路径来自交接文档：
///   大星 M17 5 L20.4 13.6 L29 17 L20.4 20.4 L17 29 L13.6 20.4 L5 17 L13.6 13.6 Z
///   小星 M33 25 L35.3 30.7 L41 33 L35.3 35.3 L33 41 L30.7 35.3 L25 33 L30.7 30.7 Z
library;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_svg/flutter_svg.dart';

class StarLogo extends StatelessWidget {
  const StarLogo({
    super.key,
    required this.size,
    required this.color,
    this.strokeWidth = 2.6,
  });

  final double size;
  final Color color;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final hex =
        '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';
    final svg =
        '<svg viewBox="0 0 48 48" xmlns="http://www.w3.org/2000/svg">'
        '<path d="M17 5 L20.4 13.6 L29 17 L20.4 20.4 L17 29 L13.6 20.4 '
        'L5 17 L13.6 13.6 Z" fill="none" stroke="$hex" '
        'stroke-width="$strokeWidth" stroke-linejoin="miter" '
        'stroke-linecap="round"/>'
        '<path d="M33 25 L35.3 30.7 L41 33 L35.3 35.3 L33 41 L30.7 35.3 '
        'L25 33 L30.7 30.7 Z" fill="none" stroke="$hex" '
        'stroke-width="${strokeWidth * 0.9}" stroke-linejoin="miter" '
        'stroke-linecap="round"/>'
        '</svg>';
    return SizedBox(
      width: size,
      height: size,
      child: SvgPicture.string(svg, width: size, height: size),
    );
  }
}
