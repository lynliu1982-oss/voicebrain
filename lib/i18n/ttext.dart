import 'package:flutter/widgets.dart' as f;

import 'lang_scope.dart';
import 'strings.dart';

/// 和 Flutter 的 Text 一模一样，只是显示前先过一遍翻译。
///
/// 用法：把界面文件里的 `package:flutter/material.dart` 改成
/// `hide Text`，再 import 这个文件即可，所有 `Text('...')` 不用改。
class Text extends f.Text {
  const Text(
    super.data, {
    super.key,
    super.style,
    super.strutStyle,
    super.textAlign,
    super.textDirection,
    super.locale,
    super.softWrap,
    super.overflow,
    super.textScaler,
    super.maxLines,
    super.semanticsLabel,
    super.textWidthBasis,
    super.textHeightBehavior,
    super.selectionColor,
  });

  const Text.rich(
    f.InlineSpan span, {
    super.key,
    super.style,
    super.strutStyle,
    super.textAlign,
    super.textDirection,
    super.locale,
    super.softWrap,
    super.overflow,
    super.textScaler,
    super.maxLines,
    super.semanticsLabel,
    super.textWidthBasis,
    super.textHeightBehavior,
    super.selectionColor,
  }) : super.rich(span);

  @override
  f.Widget build(f.BuildContext context) {
    final span = textSpan;
    if (data == null && span != null) {
      return f.Text.rich(
        span,
        key: key,
        style: style,
        strutStyle: strutStyle,
        textAlign: textAlign,
        textDirection: textDirection,
        locale: locale,
        softWrap: softWrap,
        overflow: overflow,
        textScaler: textScaler,
        maxLines: maxLines,
        semanticsLabel: semanticsLabel,
        textWidthBasis: textWidthBasis,
        textHeightBehavior: textHeightBehavior,
        selectionColor: selectionColor,
      );
    }
    // 依赖语言作用域：语言一换，连 const Text 也会重画
    final lang = AppLangScope.of(context);
    return f.Text(
      lang == null ? tr(data ?? '') : trIn(lang, data ?? ''),
      key: key,
      style: style,
      strutStyle: strutStyle,
      textAlign: textAlign,
      textDirection: textDirection,
      locale: locale,
      softWrap: softWrap,
      overflow: overflow,
      textScaler: textScaler,
      maxLines: maxLines,
      semanticsLabel: semanticsLabel,
      textWidthBasis: textWidthBasis,
      textHeightBehavior: textHeightBehavior,
      selectionColor: selectionColor,
    );
  }
}
