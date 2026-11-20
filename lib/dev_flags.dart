/// 编译期开关：测试/调试功能是否编进包里。
///
/// - 上架/正式包：直接 `flutter build ios --release`，不带这个开关 → 测试功能
///   在代码里被裁掉，设置页连点版本号也进不去。
/// - 你自己用的测试包：加 `--dart-define=DEV_TOOLS=true` 打包 → 连点版本号 7 下
///   可以进 Developer tools（AI pipeline test / LLM call history）。
library;

const bool kDevTools = bool.fromEnvironment('DEV_TOOLS');
