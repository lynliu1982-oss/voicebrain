import 'package:flutter/widgets.dart';

import 'lang.dart';

/// 把当前语言放进 widget 树里。
///
/// 为什么需要它：界面里很多 `const Text('...')`，const 组件不会因子树重建而重建，
/// 语言一换，那些字就停在旧语言上（英文界面里冒出中文就是这个原因）。
/// 让每个 Text 在 build 时依赖这个 InheritedWidget，语言一变它们才会跟着重画。
class AppLangScope extends InheritedWidget {
  const AppLangScope({
    required this.lang,
    required super.child,
    super.key,
  });

  final AppLang lang;

  static AppLang? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppLangScope>()?.lang;

  @override
  bool updateShouldNotify(AppLangScope oldWidget) => oldWidget.lang != lang;
}
