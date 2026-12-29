# DSH 运行时补丁

Android 引擎补丁按 `runtime/patches/series` 中的顺序应用。每行对应一个包的 `.diff` 文件。`pins.json` 的 `targetSets` 由补丁工具生成。

`pins.json` 只保存 `0.3.0-rc.2` 的 before/after SHA256。每个补丁头部用 `#` 说明功能、上游仍缺什么及对应测试。补丁器保留严格唯一上下文匹配和精确字节摘要，支持无末尾换行的标准 unified diff。已知链中间状态可以继续，完整状态可重复运行。JSONL 包的删除接缝与 `runtime/session-deletion/core.mjs` 一起安装，模块内容进入构建指纹。

在未打补丁的完整 npm 前缀上，用 `python3 -I runtime/lib/rtbuild.py patch-dsh --prefix <prefix> --dsh-version 0.3.0-rc.2 --target android --record` 记录公共链；用独立原始前缀和 `--target ohos` 记录完整平台链。正常应用省略 `--record`。两者都必须显式指定目标；`--out` 输出已应用名字，`--target-report` 输出选择结果和输入指纹。三线合并后需在完整应用顺序上重新记录，单片的原像摘要不能替代合并后的链。
