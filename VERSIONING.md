# 版本存档与回滚

每次发版都留一份存档，代码崩溃时回到上一版。

## 存档内容

1. **git commit + tag**：`v<build>`（如 `v70`），包含当时全部源码。
2. **源码 zip**：`D:\app订阅项目\_存档\voicebrain-v<build>-<buildNumber>.zip`。

## 发版时怎么存档

在工程根目录执行：

```powershell
powershell -ExecutionPolicy Bypass -File tools/archive_version.ps1
```

脚本会：读 `lib/app_version.dart` 的 build → 提交当前改动 → 打 `v<build>` 标签 → 导出 zip。
（build 号每次 +1，所以每个版本一定有独立标签和 zip。）

## 回滚

- 只看某个版本的代码：`git checkout v70`
- 把工程整体退回到某个版本：`git reset --hard v70`
- 从 zip 恢复：解压 `voicebrain-v70-3629.zip` 覆盖工程目录（不含 build / Pods 等产物，需要 `flutter pub get` 后重新编译）

## GitHub

仓库为**私有**（Private），只给自己看，不对外公开。
