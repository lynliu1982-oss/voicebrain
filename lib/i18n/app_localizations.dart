/// 系统控件文案的本地化：不引第三方/官方语言包，直接用我们自己的译文表翻译。
///
/// 覆盖范围：文本框长按弹出的复制/剪切/粘贴/全选、弹窗的确定/取消/关闭、
/// 搜索框提示、返回提示等 Flutter 自带文案。
/// 译文查不到时回落到 Flutter 自带的英文。
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'strings.dart';

class AppMaterialLocalizations extends DefaultMaterialLocalizations {
  const AppMaterialLocalizations();

  @override
  String get okButtonLabel => tr('OK');
  @override
  String get cancelButtonLabel => tr('Cancel');
  @override
  String get closeButtonLabel => tr('Close');
  @override
  String get copyButtonLabel => tr('Copy');
  @override
  String get cutButtonLabel => tr('Cut');
  @override
  String get pasteButtonLabel => tr('Paste');
  @override
  String get selectAllButtonLabel => tr('Select all');
  @override
  String get deleteButtonTooltip => tr('Delete');
  @override
  String get backButtonTooltip => tr('Back');
  @override
  String get searchFieldLabel => tr('Search');
  @override
  String get moreButtonTooltip => tr('More');

  static const LocalizationsDelegate<MaterialLocalizations> delegate =
      _AppMaterialDelegate();
}

class _AppMaterialDelegate extends LocalizationsDelegate<MaterialLocalizations> {
  const _AppMaterialDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      SynchronousFuture<MaterialLocalizations>(const AppMaterialLocalizations());

  @override
  bool shouldReload(covariant LocalizationsDelegate<MaterialLocalizations> old) =>
      true;
}

class AppCupertinoLocalizations extends DefaultCupertinoLocalizations {
  const AppCupertinoLocalizations();

  @override
  String get cutButtonLabel => tr('Cut');
  @override
  String get copyButtonLabel => tr('Copy');
  @override
  String get pasteButtonLabel => tr('Paste');
  @override
  String get clearButtonLabel => tr('Clear');
  @override
  String get selectAllButtonLabel => tr('Select all');
  @override
  String get lookUpButtonLabel => tr('Look Up');
  @override
  String get searchWebButtonLabel => tr('Search Web');
  @override
  String get shareButtonLabel => tr('Share');
  @override
  String get searchTextFieldPlaceholderLabel => tr('Search');
  @override
  String get modalBarrierDismissLabel => tr('Dismiss');
  @override
  String get cancelButtonLabel => tr('Cancel');
  @override
  String get backButtonLabel => tr('Back');

  static const LocalizationsDelegate<CupertinoLocalizations> delegate =
      _AppCupertinoDelegate();
}

class _AppCupertinoDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _AppCupertinoDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      SynchronousFuture<CupertinoLocalizations>(
          const AppCupertinoLocalizations());

  @override
  bool shouldReload(
          covariant LocalizationsDelegate<CupertinoLocalizations> old) =>
      true;
}
