# PUA

简体中文 · [English](README.en.md)

PUA 让手机、电脑和服务器以对等主机协作。每台主机独立管理会话、工作区和 Agent，创建任务时选择主代理。

在主机选择器添加 SSH 主机后，应用会直接连接正在运行的 PUA Host，必要时自动部署并启动。Linux 桌面可以直接选用 OpenSSH 别名。服务安装在用户目录，支持断线重连、tmux 和后台任务。详见[远程主机与命令行](runtime/agent-host/README.md)。

**你可以选择谁来处理新对话，也可以决定每个 Agent 能使用哪些工具。** 例如，先用 Codex 修改项目，再把会话摘要交给 Claude Agent 审查。两者可以使用同一个工作区和同一套搜索工具，只有获得授权的一方能通过应用调用你的飞书账号。

## 如何使用

[PUA 使用指南](docs/guide/zh/19-pua.md) 分 TUI、桌面 GUI 和手机三篇，介绍启动、远程连接和跨端继续同一条对话。

1. 在「Agent」页安装需要的引擎，按提示登录或配置模型渠道。Android 版随包提供 DSH，默认用它开始新对话。Linux 版会先扫描本机 Agent。可将 Codex、Claude Agent、Antigravity、Kimi Code、ZCode 等设为新对话的默认主代理，也可以接入自定义 ACP Agent。
2. 打开「连接器与 MCP → 添加 MCP」，选择官方连接器、第三方常用连接器、MCP Registry 或 npm 中的服务，也可以手动填写配置。小红书需要连接已部署并登录的 `xiaohongshu-mcp` 服务，微信公众号搜索在保存后安装 `weixin-search-mcp`。两者均未预装。
3. 回到「管理」，按 Agent 分配访问权限。官方连接器需要先登录，再按账号授权。新增授权在新会话生效，撤销后应用会立即拒绝后续调用。

在「Agent」中打开引擎详情，可卸载由 PUA 管理的安装，保留会话、登录信息和设置。Android 还会保留 DSH 的离线安装包。对系统中已有的命令行工具，可选择「在 PUA 中停用」，在同一位置重新启用。卸载或停用前请先关闭该 Agent 的运行中会话。

## 管理会话

在左侧长按会话，可以重命名、置顶、Fork、迁移至其他 Agent、归档或删除。再次长按可取消置顶或从归档恢复。右侧信息面板只展示标题。支持原生改名的已打开会话会同步修改，其余使用 PUA 别名。删除会清除 PUA 中的记录和缓存。DSH 同时调用原生删除接口，其他 CLI 仍可能保留自己的历史。

- **Fork** 会在同一个 Agent 下创建独立对话。点击任意已发送消息或已完成回复下的分支图标，分支只带入截至该条的对话文字。首次发送时，AgentHub 会把这些文字交给新会话。原对话不变，两个会话共享工作区文件。
- **迁移** 可以预览并选择摘要或对话记录，交给另一个 Agent 继续处理。原会话保留。
- **叫别的 Agent 看看** 在回复下的「…」菜单里。选择一个或多个 Agent，按需填写审查重点。AgentHub 按顺序把截至该条的对话文字发给所选 Agent，并把署名意见带回原会话。发起方需要「跨 Agent 委托」权限，接收方使用自己的账号和工具授权。

## Android 本机架构

```mermaid
flowchart TD
    UI["Flutter 界面与 Dart 客户端"] --> Host["本机服务 · Android 或 Linux"]
    Host --> Hub["AgentHub · 生命周期、会话与工作区"]
    Hub --> DSH["Android 原生 DSH 适配器"]
    Hub --> Native["Codex / Claude 原生适配器"]
    Hub --> ACP["ACP 适配器 · Linux DSH / AGY / Kimi Code / ZCode 等"]
    Host --> MCP["应用级 MCP 管理与授权"]
    Hub --> MCP
    MCP --> Connectors["官方连接器与账号"]
    MCP --> Servers["本机工具包与远程 MCP 服务"]
```

**所有本机对话都由 AgentHub 管理。** [注册表](runtime/bridge/dsh-go-bridge/lib/agents/harness-registry.js) 负责装配原生适配器和 ACP 命令，管理各引擎的检测、登录与安装差异。[会话库](runtime/bridge/dsh-go-bridge/lib/agents/session-library.js) 按主机、Agent 和会话标识保存标题、置顶、归档、分支与审查结果。[DSH 适配器](runtime/bridge/dsh-go-bridge/lib/mobile/dsh-backend.js) 只负责 DSH 的启动和协议转换，按需提供模型渠道和插件设置。其他 Agent 和官方连接器可以独立运行。

点击会话侧栏的「工作区」即可浏览文件。AgentHub 根据后端和会话 ID 定位目录，DSH 也走这条路径。不同引擎可以共享同一目录，各自保留对话历史。

**接入新 harness。** 支持 ACP 的命令行工具可以直接注册为自定义 Agent。需要原生协议时，在 [harnesses.js](runtime/bridge/dsh-go-bridge/lib/mobile/harnesses.js) 注册适配器，提供标识、描述、检测和打开会话的方法，再按引擎能力接入历史和设置。AgentHub 提供会话通道和已授权的 MCP 工具。

[会话适配层](app/lib/state/session_hub.dart) 统一处理普通消息发送、排队、停止和轨迹读取。点击回复下方的统计可查看该轮步骤，点击工作区图片链接可预览当前版本。待办条只显示本轮正在执行的清单，「进度」保留 Agent 最后上报的状态。扩展、后台任务和上下文信息取决于引擎实际提供的能力。

| 模块 | 职责 |
| --- | --- |
| [Flutter 应用](app/lib) 和 [Dart 客户端](packages/dsh_client) | 管理会话、模型渠道与主代理选择。交接任务时，可将摘要或对话记录带到另一个 Agent 的新会话。 |
| [本机应用服务](runtime/bridge/dsh-go-bridge/lib/mobile/host.js) | 在 Android 的 PRoot 环境中启动 AgentHub 和 MCP 管理服务。 |
| [AgentHub](runtime/bridge/dsh-go-bridge/lib/agents/hub.js) | 通过原生适配器或 Agent Client Protocol（ACP）接入不同引擎，管理各自的会话。跨 Agent 委托和手机操控分别授权。 |
| [MCP 管理服务](runtime/bridge/dsh-go-bridge/lib/mobile/mcp-manager.js) | 统一处理界面和会话中的工具安装请求，按包名和版本复用安装文件，按 Agent 和账号检查调用权限。 |
| [远程主机](runtime/agent-host) | 可选。电脑端单独运行 AgentHub，手机通过 [SSH 连接模块](app/lib/remote/ssh/agent_host_link.dart) 接入。 |

### 工具共享与权限边界

- **在对话中安装**。Agent 通过 `dsh_go_mcp` 安装的工具会出现在「管理」中，默认仅安装者可用。安装者可以更新或卸载自己的私有工具包。共享授权和账号登录由用户在应用里完成。
- **迁入已有配置**。对于应用能识别的 CLI 配置，可以先查看「发现的 MCP」，再确认迁入。应用会备份原文件并移除迁入的条目，避免重复加载。
- **共享工作区**。MCP 授权只约束经应用转发的调用。各 Agent 可访问同一工作区及有权限读取的 CLI 文件，方便迁移会话。文件系统没有按 Agent 隔离，请只安装可信的引擎和工具，并在设置中输入密钥。

更多实现细节见[架构与源码索引](docs/architecture.md)。[iOS](app/ios/README.md) 和[原生鸿蒙](app/ohos/README.md) 使用各自的运行时，以上架构描述的是 Android APK 的常规启动路径。

## Linux 桌面版

面向 x86_64 的 Ubuntu 22.04 及更新版本、Debian 13、Mint 22、Arch Linux 和 Manjaro，支持 Wayland 和 X11。两个包都带有 Node.js 和本机 AgentHub。首次打开时可选择已有 Agent，也可按引导安装。手机配对可以跳过。

在下载目录选择一种方式启动。优先使用 AppImage，系统需要允许 FUSE 挂载。

```sh
chmod +x PUA-2.1.0-linux-x86_64.AppImage
./PUA-2.1.0-linux-x86_64.AppImage
```

无需 FUSE 时使用压缩包，保留解压后的整个目录。

```sh
tar -xzf PUA-2.1.0-linux-x86_64.tar.gz
./PUA/pua
```

从源码构建请参考[桌面版构建环境](docs/design/desktop.md)，在仓库根目录执行 `bash tooling/build-linux.sh`。两种包及 SHA-256 校验文件位于 `dist/`。

## 构建 Android APK

在 Linux x86_64 上准备好[构建依赖](CONTRIBUTING.md)，从仓库根目录运行以下命令。

```bash
bash tooling/setup-toolchain.sh
source tooling/env.sh
bash runtime/build-runtime.sh arm64-v8a
bash tooling/build-apk.sh --release -f arm64
```

ARM64 安装包位于 `app/build/app/outputs/flutter-apk/app-arm64-release.apk`。未配置 `app/android/key.properties` 时，本地构建使用调试签名。为 x86_64 模拟器构建时，将后两条命令中的 `arm64-v8a` 和 `arm64` 分别换成 `x86_64` 和 `x64`。

## 授权与致谢

感谢 [DSH-Go](https://github.com/ccch1mneyyy/dsh-Go)、[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)、[DSH-TUI](https://github.com/ccch1mneyyy/dsh-TUI) 和 [ds-harness-remote](https://github.com/liguobao/ds-harness-remote) 的贡献者。PUA 是独立维护的社区项目，与 DeepSeek 无隶属关系。

核心代码采用 [AGPL-3.0](LICENSE)，`sdk/` 和 `examples/` 采用 MIT。第三方依赖见[第三方声明](THIRD_PARTY_NOTICES.md)。DSH Go 名称、标识和吉祥物另有[素材授权说明](ASSETS.md)。发布衍生版本时请使用自己的名称和素材，注明上游来源，并按原作者的请求提前[联系上游](https://github.com/ccch1mneyyy/dsh-Go/issues)。
