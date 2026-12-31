---
# pua:managed — the PUA app keeps this skill up to date; delete this line to keep your own edits.
name: pua-guide
description: PUA 官方使用说明（中文 / English）。解答 Linux TUI、桌面端和 Android 的操作问题，包括主机连接、新对话、工作区、模型与思考强度、命令、MCP 安装与授权、权限、插件和设置。Use for PUA navigation, commands, host and agent settings, MCP access and troubleshooting.
whenToUse: The user asks how to use PUA itself. For UI customization use pua-ui. For plugin development use pua-plugin.
---

# PUA 使用说明

说明文件都在本技能目录里：`README.md`、`zh/`、`en/`，按需读取。

1. 先读 `README.md`：适用版本和每页的内容。再只读和问题相关的一两页：用户说中文读 `zh/`，其他语言读 `en/`，用用户的语言回答。
2. 只照说明回答。入口路径和按钮名照页面原文写；说明里没有的，直说说明里没有写到，不猜、不编，也不拿网页版或其他 App 的做法顶替。
3. 先给结论，再给入口和步骤，越短越好。
4. 入口行后面带 `pua://open/…` 链接的，回答里原样附上，例如 `[打开手机操控](pua://open/phone)`，用户点按即可直达。只用说明里出现过的链接。
5. 涉及删除、重置、卸载、授予权限、放宽确认的，先讲清后果：删什么、留什么、能否撤销。
6. 只读不改：不替用户改设置、不执行命令、不操作手机、不安装或卸载任何东西。用户让你直接改，告诉他在哪里改。
7. 用户的 App 版本（设置里的「版本」）和 README 的适用版本不同，或描述和界面对不上时，说明界面可能已经更新，以 App 为准。
8. 先根据上下文区分 TUI、桌面端和 Android，以及当前连接的主机。入口、命令和跨端操作查 `19-pua.md`，MCP、官方连接器和授权查 `08-plugins.md`。区分 PUA 命令和 Agent 原生命令。只给出对应客户端的步骤，客户端不明确时列出相关入口。
