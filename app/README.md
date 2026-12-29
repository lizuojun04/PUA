# app

PUA 的 Flutter 应用：共享 Dart 界面与 Riverpod 状态（`lib/`），以及 Android（`android/` Kotlin）、iOS（`ios/` Swift/WidgetKit）、HarmonyOS（`ohos/` ArkTS）三端原生宿主。

- 全局架构与按功能找文件矩阵：[docs/architecture.md](../docs/architecture.md)
- 构建、验证与贡献契约：[README.md](../README.md)、[CONTRIBUTING.md](../CONTRIBUTING.md)
- iOS / HarmonyOS 工程说明：[ios/README.md](ios/README.md)、[ohos/README.md](ohos/README.md)

## 常用检查

```sh
(cd app && flutter pub get && flutter analyze && flutter test)
python3 app/tool/l10n_merge.py --check
python3 app/tool/guide_sync.py --check
```
