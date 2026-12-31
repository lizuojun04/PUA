# PUA 架构与代码地图

> 源码与测试是唯一事实源；本文与源码冲突时以源码为准。本文仅记录跨端通用结构，不写易过期的数量统计或私有环境假设。

## 给 AI Agent 的读图与改码导航协议

1. **10 秒定位垂线**：改任何功能先查 **§3 功能垂线矩阵**，直接命中 `UI 入口 → State/逻辑 → Client/Bridge/原生/云端 → 契约/生成脚本 → 最小验证命令`，只读目标垂线的真实源码与单测，不翻无关历史文档。
2. **源码优先、写短写直**：确定边界与状态归属看 **§2**；遇跨端差异看 **§0 平台对照**；需细节契约再按 **§5** 读对应活文档。不要假设某通道各端均已注册，也不要把 `app/lib/ui_config/` 解析过的字段当成已接线。**写码拒绝把已有大文件继续塞肥（新职责按模块自然拆小），拒绝过度防御性编程与脑补需求外的严苛条件/范围校验**。
3. **跨层联动必查清单**：
   - **新页面 / 设置项**：页面放 `app/lib/ui/` 对应域目录并用 `AppPage`（`app/lib/ui/shell/page_frame.dart`）；跨页状态放 `app/lib/state/`；入口至少接一处：`app/lib/ui/shell/home_shell.dart`（抽屉 `_openDestination`）/ `app/lib/ui/settings/index/spots.dart` + `app/lib/ui/settings/index/settings_pages.dart` / `app/lib/ui/features/feature_catalog.dart`；可深链则补 `app/lib/links/page_links.dart`（必要时在 `app/lib/main.dart` 注册）。
   - **平台通道**：核对 Android 的 `DshFlutterEngine.kt` 与 Linux 桌面通道实现。
   - **改协议 / Bridge / 补丁 / 文案 / 指南**：按 **§4** 执行双端对齐与对应生成链；绝不手改生成物。
4. **完工反哺与护栏**：跑通 §3 对应最小验证；若改动顶层目录、核心入口、通道归属或新增/合并 `docs/design/` 文档，同步更新本文对应行，并运行 `python3 tooling/check_docs_hygiene.py`。

## 实现原则

- **Host Daemon + Thin Client**。Host 拥有会话、原生操作、历史游标、授权与事件。客户端渲染同一份投影，负责输入与导航。断开客户端不改变原生任务。
- **Harness-Agnostic**。所有 Harness 对等，客户端根据当前会话协商出的操作、配置项和事件呈现交互。未报告、明确不支持、已查询且为空是三种不同状态。
- **Protocol Independence（协议独立）**。插件 ID 标识 Harness，不随协议或启动方式变化。每个适配器选择主会话接口，可以按需组合原生管理接口、CLI 或同一实例的扩展。客户端只消费 Host 发布的能力和事件。
- **Single Source of Truth（单一状态来源）**。同一 Host、Harness 和原生会话 ID 对应唯一的运行会话。Host 串行协调打开和写入，提交后以原生回执与事件为准。辅助接口不能另开同一会话、抢答审批或在结果不明确时重发请求。
- **Native Fidelity**。保留原生默认值、提示词、命令拼写、消息身份与执行结果。原生命令优先，同名客户端操作用 `/pua:` 显式访问。上游未开放的动作不伪造成功，不用附加提示词或模型循环模拟。用户启用的 `pua_mcp` 与客户端排队等 PUA 功能单独标识。
- **插件化**。专有接口、身份验证和事件语义由对应插件接入。公共层负责协议、生命周期和错误隔离。交互必须由实际操作能力驱动，审阅结果以原生回执为准。
- **Open–Closed Principle（开闭原则）**。主模块对扩展开放，对修改关闭。新增或升级 Harness 功能时优先通过对应插件实现。只有缺少通用基础能力时，才扩展公共契约。

## 0. 一页全景

```mermaid
flowchart TB
    subgraph Shared["Flutter 共享层 (app/lib + packages/)"]
        Entry["启动与首页: main.dart -> app.dart -> RootGate -> ModeHome (原生 / Web)"]
        UI["界面层: app/lib/ui/ (按功能域分目录) · app/lib/ui/fx/ 着色器动效 · app/lib/ui/theme/ 设计系统"]
        Domain["状态与领域层: state/ · pets/ · plugins/ · speech/ · ui_config/"]
        Pkgs["纯 Dart 包: dsh_client (RPC/Mux/Transcript) · dsh_remote (SSH/Relay/WebRTC/Noise) · dsh_tavern · dartssh2"]
        Entry --> UI --> Domain --> Pkgs
    end

    subgraph Channels["平台通道边界 (dsh/* MethodChannel / EventChannel，按平台能力降级)"]
        Ch["runtime · phone · speech/voice · speech_voice · files/media · notify · pet_overlay · islands · links/share · update"]
    end

    subgraph Hosts["原生宿主"]
        Android["Android (Kotlin, app/android/): DshFlutterEngine + MainActivity · PRoot/direct/tawcroot · 无障碍/Shizuku/ADB · APK 自更新"]
        Linux["Linux GUI · desktop channels"]
    end

    subgraph Runtime["DSH 引擎运行时 (本机 127.0.0.1 或远程 Host)"]
        DSH["上游 DSH 引擎 (runtime/locks) + runtime/patches/ (series + pins.json targetSets)"]
        Bridge["pua-bridge (/pua/v1/*): 插件协议 · 配置 · 安全删会话 · 语音 · 用量"]
        DSH --- Bridge
    end

    subgraph Cloud["云端与外部生态"]
        Worker["Cloudflare Worker (services/share-worker/): 托管分享 · 下载/Beta · 市场/工坊 · 伴侣盲信箱/海洋脉冲 · 鲸屿认领 · 统计"]
        Eco["Remote Relay/TURN · 插件市场 (market/) · 官网 (site/) · Discourse 论坛 (infra/forum/)"]
    end

    Domain <--> Ch
    Ch <--> Android
    Ch <--> Linux
    Android -->|启动独立进程| Runtime
    Pkgs <-->|"HTTP+WS /api/* & /pua/v1/* (直连 / SSH / Noise 隧道)"| Runtime
    Domain <-->|HTTPS| Worker
    Pkgs <-->|信令与中继| Eco
```

### 平台对照

| 维度 | Android（Kotlin） | Linux（Flutter 桌面 / Rust TUI） |
|---|---|---|
| **宿主入口** | `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/DshFlutterEngine.kt`（单例引擎与插件注册）+ `MainActivity.kt` | `app/linux/`、`runtime/pua-tui/` |
| **本机引擎** | PRoot / direct / tawcroot 运行 Ubuntu rootfs + Node（`runtime/build-runtime.sh`） | `runtime/agent-host/` 独立守护进程，两种界面均可附着与分离 |
| **手机操控** | `PhoneGuest.kt` 注入 MCP → `PhoneCore`/`SafetyGate` → `a11y/`（无障碍+OCR）/ `background/`（Shizuku/ADB）/ `shell/` | 通过远程连接使用手机能力 |
| **系统外设与更新** | 悬浮桌宠、APK 自更新（`dsh/update`） | AppImage 与独立 CLI |
| **权威参考** | `app/android/app/build.gradle.kts` | `tooling/build-linux.sh` |

> 工具链版本以事实源为准：Flutter/Node/Gradle 见 `.github/workflows/ci.yml`，Dart SDK 见 `app/pubspec.yaml`，Riverpod 全手写 `Notifier`/`AsyncNotifier`（无 codegen），上游 DSH 版本见 `runtime/build-runtime.sh` 与 `runtime/locks/`。

## 1. 仓库顶层地图

| 路径 | 职责 | 关键入口 |
|---|---|---|
| `app/lib/` | Flutter 共享界面、状态与业务领域（Dart） | `app/lib/main.dart`、`app/lib/app.dart`、`app/lib/ui/`、`app/lib/state/` |
| `app/android/` | Android Kotlin 原生宿主、PRoot/引擎管理、手机操控、自更新 | `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/DshFlutterEngine.kt`、`app/android/app/build.gradle.kts` |
| `packages/dsh_client/` | 纯 Dart DSH Web API 客户端（连接/RPC/mux/事件/各域 API/Transcript） | `packages/dsh_client/lib/dsh_client.dart` |
| `packages/dsh_remote/` | 远程传输栈（账号、Relay WS、WebRTC、Noise IK、`RemoteTunnelCarrier`、备份、远程 WebUI） | `packages/dsh_remote/lib/dsh_remote.dart` |
| `packages/dsh_tavern/` | 独立的 SillyTavern 兼容纯 Dart 酒馆引擎，移动客户端不依赖此包（角色卡/世界书/宏/正则；AGPL 上游见 `THIRD_PARTY_NOTICES.md`） | `packages/dsh_tavern/lib/dsh_tavern.dart` |
| `packages/dartssh2/` | vendored SSH 客户端与压缩补丁 | `packages/dartssh2/VENDORED.md` |
| `runtime/` | DSH 运行时构建、锁定依赖、直启/引导、tawcroot、补丁测试 | `runtime/build-runtime.sh`、`runtime/lib/rtbuild.py`、`runtime/locks/`、`runtime/tawcroot/` |
| `runtime/patches/` | 上游 DSH 补丁链（唯一应用顺序 + 双哈希锁 + 平台集合） | `runtime/patches/series`、`runtime/patches/pins.json` |
| `runtime/bridge/pua-bridge/` | App ↔ 引擎 HTTP/WS 桥（`/pua/v1/*`）与预设注入 | `runtime/bridge/pua-bridge/lib/index.js`、`runtime/bridge/pua-bridge/cordis.patch.yml` |
| `runtime/agent-host/` | 独立 AgentHub 进程，使用独立端口、鉴权和 `~/.pua/agents`。Linux 包由 `lib/managed/` 提供应用级工具，与手机 `lib/mobile/` 的实现用测试校验一致。两端经 `agents/shared-mcp.js` 按需连接外部 MCP，会话握手使用当前配置已发现的工具清单，未发现时只公布发现和调用入口，实际请求仍校验授权与版本。桌面 DSH 的 ACP 历史由 `agents/dsh-history.js` 补充时间并过滤已确认的空会话 | `runtime/agent-host/bin/pua.js`、`runtime/agent-host/lib/server.js`、`runtime/agent-host/lib/service/`（安装、守护、自启）、`runtime/agent-host/lib/agents/` |
| `sdk/plugin-kit/` | 原生插件作者 SDK（schema、校验器、视图解析 JS 孪生、测试宿主、技能真源） | `sdk/plugin-kit/bin/check.mjs`、`sdk/plugin-kit/schema/` |
| `examples/plugins/` | 原生插件示例包与 `e2e/` 宿主端到端测试 | `examples/plugins/e2e/host-e2e.mjs` |
| `services/share-worker/` | Cloudflare Worker：托管分享、下载/Beta、市场/工坊、伴侣盲信箱/海洋脉冲、鲸屿认领、统计 | `services/share-worker/src/index.ts`、`services/share-worker/README.md` |
| `market/` | 官方插件市场目录源码、Schema 审核与索引构建 | `market/scripts/check.mjs`、`market/schema/plugin.schema.json` |
| `site/` | 官网与托管分享页静态站 | `site/home/`、`site/share/` |
| `infra/forum/` | Discourse 社区部署配置与主题 | `infra/forum/containers/app.yml` |
| `tooling/` | 跨端打包、热重载、发布、平台门禁、鲸屿 3D 构建、文档检查与手机评测工具 | `tooling/build-apk.sh`、`tooling/dev-run.sh`、`tooling/build-linux.sh`、`tooling/whale-island/` |
| `docs/` | 架构地图（本文）、设计规范、用户指南、插件/宠物 指南、发版说明 | `docs/architecture.md`、`docs/release.md`（详见 §5） |
| `.github/workflows/` | 通用 CI、平台构建、发布与门禁工作流 | `.github/workflows/ci.yml`、`.github/workflows/pr-gate.yml` |
| `.agents/skills/` | 内部流程技能（`pr` / `review` / `audit` / `bug` / `vuln-check` / `flutter-motion`） | `.agents/skills/review/SKILL.md` |

## 2. 六条核心数据流与事实源

### PUA 对等主机和任务

- SSH 主机由 `app/lib/remote/ssh/ssh_link.dart` 连接。Linux 新增主机页通过 `open_ssh_config.dart` 读取 `~/.ssh/config` 和 Include 里的明确别名。`open_ssh_transport.dart` 在连接时交由系统 OpenSSH 解析地址、账号、密钥和跳板机，移动端用 dartssh2。`agent_host_link.dart` 读取 `~/.pua/agents/host.json`，Linux 的 OpenSSH 连接通过本机 Host 的 SSH 中继验证远端服务并跟踪断线，移动端经 SSH 回环转发验证远端服务。服务未运行时在用户目录按需部署并启动。SSH、本机电脑和配对电脑都通过 AgentHub 使用可选的 DSH、Codex 等 Agent。
- `runtime/agent-host/bin/pua.js` 为命令行入口。`lib/service/install.js` 管理 `~/.pua/host/versions/<hash>`，`~/.pua/bin/pua` 跟随当前版本。`lib/server.js` 为同一个 AgentHub 提供 GUI 通道和限所有者使用的 `/pua/cli`。断开订阅保留运行中的会话。
- `host.json` 的 `build` 标识完整包，`hostBuild` 排除 `lib/cli.js` 和 `lib/tui/`。安装器仅在服务代码变化时请求 `restart-idle`。主机在没有跨主机连接且 `AgentHub.canRestart` 确认对话无人订阅、无进行中的操作后切换。未提供 `hostBuild` 的主机下次正常启动时加载更新。
- `lib/agents/network.js` 在每台 Host 的数据目录保存 `network.json`。桌面、手机的 `host_network.dart` 和 TUI 的 `tui/network.js` 通过 `network` 请求读取、应用或检测当前主机的连接。Host 将网络状态加入快照，统一设置 HTTP 请求、Harness 和 MCP 子进程环境。仅在空闲时应用配置并恢复会话，代理不可达时只重探连接，不重发用户消息。Codex 共享进程的代理环境无法核实或不匹配时使用独立 app-server。
- Host 以当前会话声明的能力为准。图片按原生限制检查，ACP 的图片、音频、嵌入资源和附加工作目录分别协商。未声明的能力不展示，绕过客户端直接请求也会被拒绝。文件上传和按路径引用是独立的工作区操作。
- `lib/agents/host-state.js` 通过 `host-watch` 发送启动标识、修订号、活动会话、会话库变更、Hive 设备和维护进度。Flutter 的 `app/lib/state/host_projection.dart` 与 TUI 的 `lib/tui/link.js` 按连接订阅，重连时以新快照为准。Host 串行处理 `preferences` 的字段更新并在创建会话时应用默认模型、思考强度和权限。窗口只保存当前视图、草稿和显示缓存。
- Linux 桌面与 TUI 通过本机 Host 的 `lib/service/host-directory.js` 共享已保存的 SSH 主机。桌面 `app/lib/desktop/ssh_directory.dart` 用所有者接口 `/pua/cli` 订阅目录，密码和私钥只存入设备安全存储。SSH 配置中的候选别名与已保存主机分开显示。
- 主机探活、状态、重启和自启动统一走 `/pua/v1/agent-host`，Agent 接口、网关、手机桥和插件也统一使用 `/pua/v1/`。客户端与主机须同步升级。HTTP 404 直接返回给调用方，不重放管理操作。
- 主机和手机桥按各自数据根目录划分凭据范围。渠道、智能体密钥和 Pi 登录备份使用带范围标识的 `CHANNEL_PUA_` 引用。新版本不搬移旧目录，也不读取旧明文登录备份。
- 新会话的权限由 Host 的 `lib/agents/session-modes.js` 统一处理。八个内置插件声明 `policy.fullAccess`，默认选择 `full-access`。恢复已有会话不套用新会话默认值。客户端通过 `features.defaultMode`、`features.defaultModes` 和会话的 `modes.current/options` 显示当前档位。选项的 `reload` 表示切换需要重启该会话的进程。Host 等待会话空闲后才允许切换，重连并核对权限，失败时尝试恢复原档位。该选择仅作用于当前会话，不修改全局启动参数。
- Harness 探测由 Host 统一管理。已定位的 CLI 探测暂时超时，`list` 保留 `installed: true` 并返回 `status: degraded`，保留历史订阅，Host 仅重试受影响的 Harness。客户端连接超时后重新读取该项。
- 原生行为由 Harness 决定。Host 按会话选项、用户保存的默认值和插件声明的顺序选择权限，独立处理渠道与工具授权。普通对话不追加指令、不发起额外模型请求，保留 `pua_mcp` 的工具说明。客户端按原生选项 ID 回传审批，切换权限模式不代答未决请求。Android 启动和安全模式均不写入 `AGENTS.md`，安装界面技能需要用户确认。可选的手机技能插件源码位于 `sdk/phone-skills/skills.mjs`。
- 会话的主协议和辅助接口由 `lib/agents/harnesses/<id>/` 选择。Codex 用 App Server，Claude 用 Agent SDK，Pi 用 RPC 和随安装包提供的 SessionManager。AGY、Kimi、OpenCode、ZCode 与 Linux DSH 使用 ACP。OpenCode 复用同一进程的 HTTP 和事件流，DSH 通过同进程 Cordis 服务操作会话，Android 内置 DSH 使用原生驱动。Kimi 在对应版本的 ACP 进程内调用目标、媒体和后台任务服务，仅改名与分叉在空闲时交接给临时 KAP 服务，结束后恢复原会话。
- Codex 的旁路问答使用原生临时分叉。面板只订阅子线程，关闭时中断子回合并退订。AGY 成果从当前会话的原生目录按公开元数据读取。Host 的 MCP 资源面板按会话复用已有的授权和连接，每次列举、读取时再次检查授权。
- `session-library.js` 将保存的标识和原生标识解析到同一会话。`hub.js` 为并发恢复复用一次打开操作。Host 统一处理会话状态与事件，各插件只发布当前连接能执行的操作。新增协议及验证方法见[插件开发说明](plugins/pua.md#新增会话能力)。
- `runtime/lib/vendor-agent-backends.mjs` 在临时副本应用 `runtime/lib/native-backends.patch`，由同一份上游源码生成两端 Adapter。原生 CLI 插件管理由 Adapter 的 `policy.nativePlugins` 声明，`lib/agents/native-plugins.js` 在会话所属 Host 直接执行 CLI，客户端按 Host 返回的 `features.nativePlugins` 顺序显示操作，通过 `backend-plugin` 传递所选操作 ID 和目标。TUI 按原始换行展示 CLI 文本。声明 `nativePlugins.catalog` 的适配器通过 `backend-plugin` 的 `catalog` 参数提供结构化列表，Host 合并同一后端和范围的并发查询。TUI 在 `lib/tui/plugin-catalog.js` 请求完整目录，慢连接下先展示已声明的本地目录，`runtime/pua-tui/src/plugin_catalog.rs` 负责过滤与展示。Linux 工具包复用 Android 的 pnpm 锁文件，DSH 适配器只在执行插件管理命令时通过 `extraBin` 将随包提供的 pnpm 目录追加到 PATH 末尾。
- [PUA 插件](plugins/pua.md) 使用 `plugin.json` 声明版本、能力和依赖。`runtime/agent-host/lib/agents/` 是 Linux 和 Android 的公共源码。`plugin-manifests.js` 检查清单和依赖，`harness-plugins.js` 从 `harnesses/*/` 及 Host 数据目录 `plugins/` 加载插件。`harness-registry.js` 注册后端，`harness-policy.js` 组合策略。安装、认证、凭据、渠道、MCP 原生配置和会话差异由各包的 `driver.js` 与 `adapter.js` 提供。平台入口负责传入本地引擎和进程环境。
- `host-extensions.js` 按 Host 管理扩展的启动、错误与释放。`gateway-translate.js` 以中间表示连接 `protocol-*.js`，按协议和上游地址选择提供方。`directory-plugins.js` 加载 `directories/*/`，`mcp-directory-sources` 公布目录，`mcp-directory` 按来源与游标查询。`interaction-panels.js` 校验 `panel` 请求，`lib/tui/interaction-panel.js` 与 `app/lib/ui/chat/agent/interaction_panel.dart` 渲染同一份表单。
- ACP 会话按握手声明提供认证、退出和新建选项。`acp-details.js` 保存当前会话的公开字段，`session-setup.js` 将选择转为原生配置。共享连接按会话分发委托和取消，账号状态通知发给同一连接上的会话。`acp-delegates.js` 在执行 Host 上逐次请求读写文件和启动终端的许可，终端句柄随会话销毁。
- `session-panels.js` 向插件提供分页历史与提交入口。`interaction-panels.js` 为各窗口分别保存面板状态。语音由客户端在用户确认后采集，TUI 的 `lib/tui/panel-voice.js` 与 Flutter 的 `panel_voice.dart` 经 `panel` 往返音频帧。Host 插件持有原生会话，关闭或超时释放。详见[面板契约](plugins/pua.md#交互面板)。
- Android 内嵌桥在源码树内链接共享文件。`runtime/lib/bridge_dependencies.py` 构建时展开为普通文件，`runtime/lib/android_recipe.py` 将目标内容计入运行时版本。Flutter 分发 Host 时，`runtime/agent-host/pubspec.yaml` 需列出每个内置包目录。
- 登录分流由执行主机的 AgentHub 处理。桌面和服务器上，`lib/agents/codex-runtime.js` 通过 `codex-socket.js` 直连官方 Daemon 的 Unix 控制套接字，校验代理、提供方与 SQLite 目录，沙盒参数交给线程。恢复会话时可重新订阅仍由 Daemon 保留的空闲线程，正在运行或等待审批的线程保持占用。渠道、独立凭据或不兼容的启动参数沿用独立 App Server。`shared-acp.js` 按 sessionId 分发官方 AGY 和 OpenCode 的事件及审批，OpenCode 自定义渠道由 `acp-env.js` 隔离 XDG 数据。`native-agent.js` 为本机 `pua native` 接入原生终端，OpenCode 仅监听回环地址，通过私有目录中的 Unix socket 向本机客户端交付临时密码。AGY 的原生交互服务与 ACP 各自运行。
- `lib/agents/session-activity.js` 按会话汇总压缩、工具进度、推理、回复、计划、子代理和待处理请求。Host 在附着快照、实时帧及 `host.state` 中同步 `activity`，结束时清除。Codex 压缩和并行工具执行期间暂停模型等待告警。ACP 仅对已公布的 `/compact`、`/compress` 按调用生命周期标记手动压缩。TUI 的 `/images` 按会话和结果引用读取图片。
- 独立 Host 和手机桥的 `lib/agents/harness-registry.js` 管理适配器注册与进程复用。`channel-adapters.js` 统一声明渠道协议、端点要求与存储方式。`harness-policy.js` 在适配器边界处理环境、历史、分叉锚点、诊断、用量与渠道模型标识。会话列表、聊天、搜索和恢复使用相同的 Agent 接口，内嵌引擎通过 `lib/mobile/child.js` 的进程内分发器注册。系统入口由 `sessionSource` 指定会话归属，MCP 原生授权按 `nativeAccess` 展示。客户端仅用 `backends[].features` 决定安装、密钥、预览与默认模式，用渠道的 `modelOptions` 读取可直接提交的模型 ID。SSH 与配对设备变更共用 `directoryRevision`。
- 删除会话时，客户端只发送 `organize`。Host 校验空闲状态，已加载会话优先调用当前会话的删除方法，未加载会话通过原生目录或适配器按 ID 删除。ACP 目录可以初始化临时连接并协商 `session/delete`，不调用 `session/load` 或 `session/resume`。原生删除成功后才移除列表项。 Linux DSH 在删除时加载官方工作区服务。Android 内置驱动与 Linux 共用 `runtime/agent-host/lib/agents/harnesses/dsh/deletion.js`，由 DSH 控制写锁、关联会话和实际删除。
- `lib/agents/command-registry.js` 为每个活动会话合并协议命令、适配器扩展和会话交互。协议优先。客户端读取 `capabilities.commands`，用 `commands.changed` 整体替换列表，或用 `commands` 主动刷新。PUA 面板及其别名标注 `source: pua`。TUI 将本地命令和这些面板标为 `pua`，其余协议命令与 Harness 扩展标为当前后端 ID。来源列独立于补全、搜索和提交内容。原生命令使用原名，同名本地操作通过 `/pua:` 前缀调用。Host 决定别名 `aliasOf`、参数提示 `argumentHint` 和可用状态 `enabled`。三端通过 `submit` 提交，Host 校验并解析别名。原生命令沿会话协议执行，`execution: host` 的操作单独广播 `command.started` 和 `command.result`，不占用主回合。TUI 仅在发起命令的窗口给增量结果加一次 `reveal` 标记，长结果从命令开头展示，已滚动的视口和历史快照不跳转。开关状态由 `active` 提供，TUI 通过 `head.commandStates` 更新状态栏和 F3 Info。`harness-usage` 返回 `weekly` 和 `contextUsage`。
- 带图的斜杠命令与普通输入共用 `submit`。Host 先校验会话图片能力，再由命令注册表解析名称和别名。原生命令可声明 `acceptsImages: false`，适配器也可用 `textOnlyCommands` 标记只接收文字的控制命令。交互面板须显式声明 `acceptsImages: true` 才能在首次打开时获取附件。原生目标接口通过适配器的 `goalImages` 处理图片。Codex 将文件保存在会话 Host 的附件目录。Kimi 插件通过原生 `promptWithSkills` 将技能和图片一起提交。OpenCode 的模板命令通过同一进程的原生接口传图，按消息 ID 等待 ACP 回传。
- 声明 `panel: review` 的命令用 `submit` 回执中的 `review` 打开发起端的全屏面板。TUI 的 `lib/tui/artifact-review.js` 和 Flutter 的 `app/lib/ui/chat/agent/artifact_review.dart` 通过 `review` 请求列出、读取或审阅当前会话的成果。Host 与手机桥的 `lib/agents/artifact-review.js` 校验会话实例和版本，根据提供方声明返回 `canDecide` 和 `canComment`。批准和拒绝要求原生决定回执。通过会话消息提供反馈时，界面按 `commentMessage` 明示发送方式。Host 保存已确认的决定与意见计数，广播 `review.changed`。成果文件和发布元数据由 Harness 管理，工具授权独立处理。
- `lib/agents/session-title.js` 监听 Harness 的标题事件。原生标题随会话同步，缺失时列表可以显示已有名称或首条输入摘要，不会请求模型生成标题或把摘要写回原生会话。
- Linux 与 Android 的 Host 默认数据目录为 `~/.pua/agents`。渠道凭据、API Key 和 Pi OAuth 备份使用该目录的 `credentials/.credentials.yaml`。可选 DSH 桥在 `~/.pua/ask.json` 发布 MCP 发现信息。各 Harness 的原生会话、登录与配置由各自的适配器访问。
- 适配器通过 `shared-acp.js` 按 Harness 和工作目录复用官方 ACP 进程。不同工作区各自初始化，OpenCode 的原生连接也按会话和工作区定位。渠道或认证环境不匹配时单独启动。
- TUI 的 `lib/tui/mcp.js`、Flutter 的 `state/mcp_registry.dart` 和 `mcp_discovery_card.dart` 通过所选 Host 的 `runtime` 请求获取 MCP 信息。Linux 的 `lib/managed/` 和 Android 的 `lib/mobile/` 共用 `mcp-sources.js` 与 `import-servers.js` 解析用户配置及当前工作区。迁移确认表根据 Host 返回的 `transport` 将 `target` 显示为启动程序名或 HTTP 主机名，列出配置路径、授权范围和可选的合并目标。用户确认后才复核配置、备份并迁移授权。`mcp-directory.js` 负责在线目录分页、包兼容性和启动配置，客户端不执行安装。
- MCP 访问控制由 `lib/agents/mcp-access.js` 根据来源给出的 `excludedAgents` 和 `shareable` 执行。DSH 配置解析留在 `runtime/bridge/pua-bridge/lib/agents/dsh-mcp-source.js`。已借出的连接逐次校验最新授权。`lib/managed/mcp-delegation.js` 处理 `mcp_grant` 与 `mcp_revoke`，`lib/agents/session-mcp.js` 将确认请求发到发起会话。Host 的 `mcp-policy-set` 独立于 Harness 权限。插件可通过 `refreshMcp` 更新空闲会话的原生工具，其余会话可由用户通过 `mcp-reload` 恢复原 ID 和设置。
- Harness 更新由两份桥共用的 `lib/agents/harness-updates.js` 判定来源和上游版本。首次 `install` 使用 npm 的 latest 标签或插件的官方最新清单。插件声明的固定版本通过 `verifiedVersion` 下发，Android 内置 DSH 随 APK 恢复。TUI、桌面和手机通过 `backend-updates` 自动检查，用户确认后才更新。`backend-versions` 列出可选版本，`backend-update` 按用户选择安装更新、已验证的整套依赖（`verified: true`）或指定版本（`exact: true`），`backend-reload` 重载，列表的 `maintenanceRevision` 用于跨端刷新。AgentHub 按后端串行维护和登录，`harness-maintenance.js` 保留空闲会话的订阅与消息记录，`codex-maintenance.js` 检查原生任务、同步 daemon 并重建 app-server。会话恢复和维护清理结束后，Host 先向每个请求发送 `install-progress` 的 `finished` 事件（`ok`、`durationMs`），再用同一结果通知桌面。客户端另行刷新列表和能力，不计入任务耗时。打包时 `runtime/lib/agent-launch-options.mjs` 导出 Codex 代理和进程 ID。
- Host 会话、历史回放和后台操作使用英文系统文本。探测语言仅在该次调用中生效。生成器通过 `runtime/lib/agent-locale.mjs` 为带翻译的通知提供 `text`（英文）和 `localizedText.zh`。终端读取 `text`，Flutter 按界面语言选择通知文本，用户、模型与工具内容保持原文。
- 会话恢复先渲染原生首屏。支持 `transcript.older` 的会话由 Host 的 `lib/agents/history-pages.js` 共享分页游标，TUI 在阅读到顶部时、Flutter 在点击加载更早记录时用 `history-older` 和会话实例 ID 读取旧页。旧页使用负序号和独立回合编号，实时事件保持原序号。Codex Adapter 通过 `lib/agents/codex-preview.js` 从原生目标记录还原 `goal.message`，实时 `goal.change` 仅更新对应目标状态。会话重命名优先采用协商的原生操作，仅提供交互式命令的 Adapter 可声明 `renameInCli`，由 Host 生成恢复命令，客户端提示原生操作步骤。
- `capabilities` 用 `goalActions` 和 `goalBudget` 声明原生目标操作与预算，用 `queueOwner` 区分 Host、适配器及 Harness 队列，用 `inventorySections` 限定可查询区域。插件通过 `policy.events` 将原生事件转换为公共事件，通过 `policy.panels` 发布仅适用于当前会话的操作。`lib/agents/session-panels.js` 复用声明式面板处理回退和排队撤回。注入事件保留来源，不算作用户输入。
- ACP 的主模式、模型和推理档位沿用对应控件。其余 `configuration` 选项通过 `configure` 提交，收到 `configuration.changed` 时重新读取能力。`lib/agents/acp-forms.js` 处理 `elicitation/create` 的表单与 URL 交互。`lib/agents/acp-updates.js` 区分主会话、子代理和会话间消息，按 ID 更新计划与压缩摘要。`policy.acpExtension` 负责单个插件的私有通知、原生动作和清理。
- Host 按前台回合、后台任务、子代理和待决请求决定何时可回收会话。根会话重置让旧历史分页失效。Linux DSH 在 ACP 只恢复上下文时用插件 `harnesses/dsh/history.js` 读取本机原生记录。
- `node runtime/lib/check-native-coverage.mjs` 检查内置插件与关键协议入口。版本升级时另用安装的 CLI、SDK 类型或协议文件检查声明变化，命令见[插件说明](plugins/pua.md)。
- 交互终端由 `runtime/agent-host/lib/tui/` 管理主机、会话订阅、审批和 tmux。`lib/tui/transcript.js` 用消息 ID 将本地回显与 Host 事件对齐，`lib/tui/metrics.js` 从历史和实时事件汇总统计，`runtime/pua-tui/src/details.rs` 负责状态行和 F3 详情。每个窗口通过私有文件描述符 3 用逐行 JSON 与 `runtime/pua-tui/src/` 的 Ratatui 渲染进程通信，`src/palette.rs` 集中管理青蓝绿语义色板、快捷键提示着色与仅选中行高亮底色。`lib/tui/ui.js` 在子菜单加载时保留当前页，按菜单 ID 接收选择与筛选词，回退时恢复上一级的筛选和选中行，退出菜单时才发送 `dismiss`。菜单通过 `menu.rows[].group` 标记分组，渲染器只在相邻可见项分属不同组时绘制横线，分隔线不占选择索引。`lib/tui/requests.js` 通过 `menu.detail` 传递待答问题正文，`menu.detailMarkdown` 让问题与回复共用 Markdown 排版，审批命令保留原文。`menu.detailDivider` 让 `src/render.rs` 在可滚动的正文与回答区之间绘制固定横线。多字段页面由 `lib/tui/form.js` 发出 `menu.form`，`src/form.rs` 与 `src/form_draw.rs` 负责草稿编辑、焦点和滚动位置。连续的 `check` 字段、菜单 `grid` 和 `grid` 详情共用 `src/grid.rs` 的分列规则，表单按单元格回传字段名。操作按页面 ID 返回，校验失败时保留草稿。安装期间 `lib/tui/link.js` 按 `requestId` 分发 `install-progress`，`lib/tui/installation.js` 按菜单 ID 更新 `src/progress.rs` 的进度页。下载进度可附带字节数 `received` 和 `total`，总量未知时按已完成阶段填充。安装和卸载共用进度页，其他耗时操作由 `pending` 驱动等待动画。Fork 命名后自动加载源会话，等待期间用 `label` 标明操作，创建成功后打开分支。`head.activity` 标明思考、运行工具或生成回复，`status` 保留会话状态。`thinking` 行使用 `since` 计时，后续 `edits` 通过 `append` 追加 Agent 的公开思考文本，结束时以带可选 `duration` 的完整行替换。`rich/thinking.rs` 按终端宽度展示最近三行，连续的已完成思考和工具调用共用一行摘要，Ctrl+T 按原顺序展开。任务计划由 `todo.write` 原位更新，`rich/todo.rs` 根据各项状态绘制进度，全部完成后折叠，Ctrl+T 展开。通过 Connect 切回主机时，当前窗口按主机恢复上次查看的会话。工具行传 `name`、可选的 `shell` 标记和 `summary`。工具结果的图片按 `callId` 归入对应行，`imageRefs` 传图片 ID，`imageLabel` 传文件名和预览提示。折叠摘要按连续活动组内的图片 ID 去重计数，Ctrl+T 展开时 `history.rs` 仅为可见缩略图请求 `historyImage`。助手直接返回的图片和缺少对应调用的结果保留独立入口，`/images` 仍可预览原图。客户端 `lib/tui/tool-summary.js` 提取命令、管道和文件名。`rich/tool_tree.rs` 在工作中为每组 Shell 命令绘制一行树状摘要，按可用列宽截断并在末尾加 `…`，不限制组数。其他工具的树状摘要最多三行。成功回合按事件时间显示用时和本地结束时间。工具展开时由 `rich/tool_layout.rs` 缓存行宽和换行位置，`rich.rs` 按可见范围高亮命令，连续调用在回复恢复或本轮结束后折叠。恢复会话时，`lib/tui/app.js` 发送 `resuming` 指定目标，收到会话快照或失败时清空。`runtime/pua-tui/src/sessions.rs` 按主机、Agent 和会话标识匹配侧栏与会话列表中的行，在本地绘制加载动画。`runtime/pua-tui/src/panels.rs` 管理会话栏、主对话和详情栏的键盘焦点，`panel_rows.rs` 统一计算分隔线、可见行和鼠标命中位置。`reading.rs` 处理 F1 阅读模式，`scrollback.rs` 按排版后的行索引定位用户消息和折叠工具。所有终端共用备用屏幕，手动选区由终端或 tmux 处理。F1 的 `c` 按视口顶部定位提问并发送 `copy` 事件，携带对话标识和提问行号。它和 `/copy` 共用 `lib/tui/transcript.js` 的回复选择逻辑，`lib/tui/clipboard.js` 在客户端写入原始 Markdown。SSH 下优先使用 tmux 缓冲区，否则渲染器通过 `terminalCopy` 发送 OSC 52。`attachments.rs` 维护草稿中的图片标记，`previews.rs` 负责附件缩略图，附件按标记 ID 随草稿删除或提交。提交时 `imageOffsets` 记录去除占位符后正文中的 UTF-8 字节偏移，TUI 将偏移和原编号作为 `images[].mark` 传给 Host。Host 通过 `user.message.imageMarks` 保留标记供实时显示和重新连接时回放，不向引擎发送标记。`lib/tui/images.js` 读取会话图片限制，按提交顺序保留附件，仅对超限图片调用 `pua-tui --fit-image`（`image_input.rs`），通过标准输入和输出传输图片字节。Codex 适配器在订阅登录会话打开时异步读取额度，后续 `rate-limit` 事件更新状态栏和 F3。`lib/tui/navigation.js` 提供 F2 的主机、Agent 与会话操作以及 F3 的执行轨迹，`lib/tui/session-options.js` 通过 Host 的 `organize` 和 `handoff` 管理选中会话。`release-idle` 按 key 和 instanceId 核对正在运行的实例，复用维护时的空闲检查，关闭实例并保留已保存的会话。GUI 和 TUI 通过 `backend-launch-args` 读写 Host 数据目录的 `launch-args.json`，`lib/agents/launch-args.js` 解析参数，`runtime/lib/vendor-agent-backends.mjs` 在生成时接入 Codex、Claude 和 ACP 的启动路径，`runtime/lib/agent-identity.mjs` 统一 PUA 客户端标识和恢复命令，保留上游来源信息。会话栏通过 `lib/tui/catalog.js` 订阅当前 Agent 的会话目录。会话选择器只在打开期间增加其他 Agent 的订阅。渠道接口返回可选的 `channelEffortLevels`，`channel-save` 以 `channelEfforts` 按模型保存所选档位，未提供时保留已有设置。`acp-env.js` 在 DSH 启动配置中声明这些档位。当前进程尚未加载所选档位时，`lib/tui/channel-effort.js` 通过已订阅的 Agent 通道请求 `session-reload`。Host 在启动队列内核对实例与渠道，仅允许声明渠道档位且独占、空闲的会话按原 ID 和原模型恢复。TUI 用 `effort` 设置档位并从 `capabilities` 读回实际值。Host 的清单缓存发现已安装的可执行文件被移除时，将该项标为未知，供 TUI 单独重查。草稿和阅读位置归窗口，工作区偏好、启动配置与布局存于 `~/.pua/config/tui/`。只有显式选择当前目录或传入相对路径时才使用启动目录。管道输入仍由 `lib/cli.js` 处理。
- `lib/tui/requests.js` 从当前会话的待处理事件提取请求 ID、类型和标题。渲染器 `runtime/pua-tui/src/panels/requests.rs` 根据 `head.requests` 在输入栏上方显示计数，紧接 F3 当前页的最后一行绘制分隔线和待处理问题与审批列表。`answer` 事件携带当前会话标识和请求 ID，客户端核对后打开原请求。退出时普通输入仅在窗口内存中暂存，密码输入不保留。
- F2 的 New chat 和 `/new` 共用 `lib/tui/new-chat.js`。选定工作区后，Host 打开候选会话，客户端按实际能力显示模型与推理档位，选定模型后重新查询档位。适配器提供模型默认档位时，Host 将其作为 `effort.defaultEffort` 与当前值 `effort.current` 分开发送。`runtime/pua-tui/src/new_chat.rs` 根据 `chatStep` 和 `chatContext` 展示进度与已选项。确认后挂接该实例。取消或切换工作区时，`release-idle` 携带 `ifUnused`，Host 只释放仍未被使用的同一实例。
- TUI 的 `/theme` 和 Settings → Colors 共用 `lib/tui/commands.js` 的选择器。默认使用 Terminal，也可选择 Tide、Tokyo Night 或 Monochrome。选择保存在本机 `~/.pua/config/tui/settings.json`，通过 `head.theme` 传给渲染器。`src/palette.rs` 在每帧绘制时为缓存的 Markdown 标题、粗体、链接等分配主题颜色，保留图片像素和 Kitty 图像定位标记。
- TUI 默认打开主页并聚焦 F2 会话栏，直接进入指定会话时保留对话焦点。输入区用 Ctrl+L 补全命令和技能，Ctrl+A 回到行首，Alt+A 默认选择 Agent，侧栏打开时 Tab 切换焦点。Esc 中断前由 `src/interrupt.rs` 确认，`head.stopTarget` 标识当前会话实例和轮次，目标变化时关闭弹窗。`/images` 的 `lib/tui/images.js` 按需读取草稿和会话结果图。附件菜单只展示 Harness 提供的消息或轮次时间（`imageTime`），按 TUI 所在时区显示为 `YYYY-MM-DD HH:mm`，不使用本地回放时间。`menu.gallery` 启用 `p/n` 切换图片，`src/viewer.rs` 返回 `step` 并在本地处理缩放与平移。预览与缩略图共用 `pt_render::graphics`，终端尺寸变化或清屏后重新绘制可见图片。启动时探测协议，窗口缩放时更新单元格尺寸。`NO_COLOR` 只影响显示，剪贴板与通知沿用终端的通信能力。Kitty 直连和 SSH 使用原生图形，tmux 仅在外层为 Kitty 且允许透传时使用相对定位，其余环境显示字符块。
- TUI 的 `/titles` 控制 Kitty 标签页与 tmux 窗口标题。`lib/tui/window-title.js` 使用当前 Host 的会话、审批、提问和回合事件，只有实时完成才标记未读。Host 名称由 `lib/agents/host-name.js` 维护，未设置时采用系统 hostname。客户端用 `host-name` 改名，清空恢复默认。`host-state` 推送 `hostName` 和 `hostname`，Hive、Gateway、通知和标题共用该名称。SSH 别名用于连接和区分入口，本机缓存已连接 Host 的最近名称，会话和连接不以显示名为键。`terminalTitle` 由 `src/title.rs` 负责截断、动画与 OSC 2 输出。`lib/tui/tmux-title.js` 借用 tmux 的活动分屏标题转发和焦点事件，最后一个使用者退出时恢复原设置。
- TUI 的 Queued question 切换到自定义回答时，`lib/tui/sessions.js` 通过 `menu.referenceRows` 传递当前题的选项、说明与勾选标记。`src/render.rs` 将其作为只读内容与题干一起分页，输入区独立编辑，不参与选项筛选。
- TUI 的 [pt-render](https://github.com/lizuojun04/pt-render) 由 `runtime/pua-tui/Cargo.toml` 和 `Cargo.lock` 锁定 Git 修订。库负责 Markdown 和 HTML 排版、代码高亮、语言图标、虚拟表格、结构化数据、提示块、公式、Mermaid、SVG、图片解码和终端绘制。Flutter 继续使用 Dart 渲染器和 `app/assets/code-icons.txt`，Nerd Symbols 排在系统中文回退字体之前。
- 客户端插件由 `lib/tui/plugins.js` 和 `app/lib/plugins/client_plugins.dart` 从本机读取。TUI 的每个窗口用 `head.plugins` 和 `head.theme` 建立独立的 `pt_render::Renderer`。Agent 和会话图标由 `src/palette/plugins.rs` 解析。Flutter 的 `client_style.dart` 和 `markdown_fence.dart` 应用主题、图标及代码围栏规则。插件只改变展示，复制与会话存储保留原文。
- `src/rich.rs` 保留消息身份和原生命令前缀，按消息持有 `Document`。同一帧收到的正文增量合并追加，最终正文通过 `replace` 同步。库复用未变的顶层代码框，未闭合的围栏从上个完整行继续高亮。`src/scrollback.rs` 从受影响的消息或工具组重排。忙碌状态变化时，只需从可能改变折叠状态的第一个工具组开始更新。滚动时只绘制可见行。只读菜单通过 `render_text` 复用同一窗口的样式。
- `src/visual.rs` 只调度可见媒体，后台任务通过 `eventfd` 唤醒终端主循环，按文档批量提交渲染结果并用阅读锚点修正滚动位置。库向客户端提供 `Request`，不访问消息里的路径或 URL。`lib/tui/markdown-image.js` 通过会话 Host 的 `workspace` 读取文件，公网图片由 TUI 读取。公式、Mermaid 和 SVG 在客户端生成，无图形协议时使用字符排版。F1 阅读模式按 `m` 从当前阅读位置打开 `visual/preview.rs`，`p/n` 按会话顺序循环预览回复中的图片、GIF、视频、公式、Mermaid、SVG 和已闭合的代码围栏。`scrollback.rs` 在排版时记录位置，`visual/window.rs` 复用正文已加载的内容，仅为当前项和前后各一项按需加载，退出时释放预取窗口。按 `q` 或 `m` 返回阅读位置，`s` 切换源码。Host 保留原始消息，不保存客户端生成的渲染图。
- 会话预览按每条消息的排版位置合并 `Document::media` 和 `Document::embeds`，保留表格内媒体的源码顺序。已选代码块优先，其他情况下按阅读位置定位。内嵌 HTML 只在正文排版，其中的图片可单独预览。`visual/preview/document.rs` 按需打开围栏的 `Embed`，复用解析结果，切换源码时保留浏览位置。HTML 预览中的图片与正文使用同一套可见范围调度、Host 路由和缓存。CSV 和 TSV 使用 `pt_render::preview::Grid` 只绘制可见行列，`y` 复制字段，`c` 复制整个围栏的原文。代码块和单元格都沿用 `copyBlock`，不需要 Host 解析文档。
- 正文和表格里的媒体先用预计比例占位。TUI 在首次 `workspace.bytes` 或 `workspace.poster` 请求上设置 `measure`，会话 Host 读取文件头或获取 FFmpeg 输出尺寸，用同一请求的 `media-size` 事件提前通知客户端，按文件版本复用尺寸。网页图片读取响应头部字节，网页视频从本机封面解码过程获取尺寸。共享库在解码时补测，客户端在尺寸变化时重排并保留阅读锚点。
- `F1` → `m` 预览中，`visual/preview/copy.rs` 使用共享库导出选中媒体。`y` 复制原文件，`Y` 复制按键时的画面或播放帧，`c` 复制路径或网址。公式、Mermaid 与 SVG 的两个图片键均导出 PNG，`c` 复制 LaTeX 或源码。剪贴板由运行 TUI 的客户端管理。Wayland 通过 `src/media_clipboard.rs` 同时提供文件引用与原图或 PNG 数据。仅 SSH 终端可通过 Kitty 复制图像，视频文件引用需要本地桌面。
- `lib/tui/video-copy.js` 直接引用本机文件。远端和网络视频仅在复制原文件时流式写入本机 `$XDG_CACHE_HOME/pua/clipboard`（默认 `~/.cache/pua/clipboard`），最多保留 100 个文件、合计 256 MiB。远端文件命中缓存前仍向会话 Host 核对版本。清理旧文件后对应的剪贴板历史引用失效。
- TUI 的 `visual/cache.rs` 用主机、会话、Agent、工作目录和资源标识区分媒体。正文、预览、历史缩略图和附件按最近使用顺序共用 128 MiB 进程内缓存。同一范围内可跨文档复用相容的渲染结果。淘汰屏外图像时保留占位尺寸，进程退出即清空。附件通过 `menu.view.asset` 查询，未命中时由 `step: load` 请求原图。`historyImage.request` 区分同一缩略图的多次请求。文件改动和附件替换通过 `mediaChanges` 定向失效，Host 确认删除会话后通过 `forgetMedia` 清理。`pt_render::graphics` 为 Kitty 保留已上传的图片，按解码像素估算 64 MiB 预算，优先保留可见图片。
- Markdown 文件、图片和视频通过会话所属 Host 的 `workspace` 读取。Linux Host 与 Android 内嵌桥按会话工作目录解析相对路径，允许所有者通过绝对路径、父目录或软链接读取 Host 进程可读的其他项目的普通文件。`stat`、`read`、`bytes` 和 `poster` 共用此规则。引擎自身的图片地址沿用会话鉴权。
- 回复中的 GIF 和视频在正文只展示首帧。远端工作区封面由 `lib/agents/media.js` 在会话 Host 上用 FFmpeg 提取。全屏播放时，`lib/tui/media-source.js` 和 Flutter 的 `app/lib/media/clip_source.dart` 通过临时回环地址向解码器提供单个资源，按需读取区间并校验文件版本，退出时关闭。TUI 的 `lib/tui/playback.js` 通过 FFmpeg 按客户端确认推送静音画面，`visual/player.rs` 负责进度条和控制，空格暂停或继续，视频用 `h/l` 前后跳转 5 秒。桌面和 Android 从 `motion_preview.dart` 点击进入图片或视频查看器，视频分别使用 GStreamer 和 Media3。
- 公开网页图片和视频由运行客户端的设备下载。TUI 的 `lib/tui/markdown-image.js`、桌面和 Android 的 `app/lib/state/viewer_network.dart` 读取本机 Host 的网络设置。Auto 读取客户端进程的代理环境，Manual 使用本机 HTTP、HTTPS 代理和绕过列表，Direct 直连。未安装本地运行环境的手机使用 Auto。本机网络设置变更时，TUI 通过 `mediaChanges.web` 刷新网页图片，Flutter 通过 Host 状态流刷新正文、配对预览和分享卡片的下载。
- 会话回复中的 `sandbox:/mnt/data/…` 由 Agent Host 和移动桥的 `lib/agents/sandbox-links.js` 从流式消息、恢复历史和只读预览提取。TUI、桌面和手机通过会话的 `workspace` 读取已引用的普通文件，路径属于会话所在主机，不开放目录浏览，也不另存原件。
- TUI 的 `user` 行携带 Harness 返回的 `imageRefs` 和消息中的 `imageMarks`。`src/history.rs` 按可见范围发出 `historyImage`，`lib/tui/images.js` 按会话通过现有 `result-image` 获取数据。Host 不额外保存历史附件。输入框为空时 ↑ / ↓ 从当前会话回填用户消息，修改后恢复光标移动。回填图片使用独立草稿标识，失效附件必须移除或重新粘贴后才能发送。Ctrl+V 和附件菜单粘贴时，`pasting` 让输入框在插入点绘制恢复会话的旋转圆圈，不写入草稿。SSH 下通过 `menu.clipboard` 请求 `src/clipboard.rs` 在主事件循环中分块读取 Kitty OSC 5522 响应，本机通过系统剪贴板工具读取。
- F1 只读模式在 `src/reading.rs` 用 `[` 和 `]` 定位用户消息，`c` 复制对应回复。`src/scrollback/blocks.rs` 将 pt-render 的 `Document::blocks()` 源码字节范围和渲染行范围映射到会话，复用同一 Git 修订的 pt-reader 处理单块选择、多选、滚动和选区标记。历史前插和窗口重排后按消息与源码位置恢复选区。
- `i` 进入选块，`v` 切换多选，`y` 复制选区，单个代码块只复制代码。单选用户消息时，Enter 打开 `lib/tui/prompt-actions.js` 的操作菜单，`y` 复制整条图文，`m` 打开附图。图集中 p/n 切换，c 复制当前原图，q 或 m 退出预览。Kitty 通过 OSC 5522 同时写入 `application/x-pua-prompt+json`、纯文本、HTML 和可选单图。Ctrl+V 优先读取有序图文片段。
- 三端通过 `organize` 执行会话操作，按 `actions` 显示改名、分支、归档和删除。指定回复 `through` 只对能定位原生分支点的会话开放。只支持整体分支的会话从当前末尾创建，Host 不拼接历史或重发提示词。图片由引擎保存，`session-library.js` 记录定位和标记位置。
- F2 主机行只负责切换，主机管理从 `/hosts` 或 Settings 打开，由 `lib/tui/work.js` 处理。普通 SSH 连接自动加入 Hive，Keep Hive connected 让本机 Host 在最后一个窗口离开后继续保持连接，只有当前主机显示会话限制和关闭操作。全局菜单在 `lib/tui/navigation.js`，渠道管理与单个 Agent 的渠道绑定在 `lib/tui/manage.js`。
- F2 在会话上按 `l` 进入 `lib/tui/session-options.js`，使用 `dividerAfter` 在常用设置和管理操作之间绘制分隔线。后台会话使用独立的 `SessionContext` 绑定 Host 和会话 key，按需读取一次性快照，保留前台的消息订阅和草稿。需要在目标会话输入框插入内容时先确认切换。
- F2 的 Hive 入口与 `/hive` 共用 `lib/tui/hive.js`，通过本机 Host 的 `hive-watch` 取得快照并订阅变化，退出页面时取消订阅。`lib/agents/presence.js` 按节点 ID 汇总设备，按 Waiting、Working、Ready 的优先级汇总每个 Agent 的状态。桌面和手机从 `host-watch` 快照的 `devices` 读取相同的状态字段，在跨设备显示开启时接收可达节点，不为浏览 Hive 遍历连接所有保存的 SSH 主机。每个窗口按主机名分配颜色编号，在设备列表、地图和 Activity 中保持一致。Rust 端的 `runtime/pua-tui/src/hive.rs` 负责布局与状态展示。四种布局和 Activity 共用工作中的点阵动画，所有 Agent 空闲或等待时停止动画。
- Antigravity 官方登录的额度由 `lib/agents/agy-usage.js` 提供，有会话时按 key、未开会话时按 backend 调用 `harness-usage`。适配器调用本机检测到的 `agy usage --json`，仅返回额度窗口、模型组、剩余百分比和重置时间。Host 按实例合并并发查询，最多缓存 30 秒，回合结束或登录变更时失效。`lib/tui/usage.js` 保存当前连接的显示值，状态栏、F3 和 `/usage` 共用，独立于 ACP 的上下文统计。Antigravity 在回合结束后重新查询，Codex 通过 app-server 接收额度推送，在回合结束和读取用量时主动核对，TUI 约每 30 秒刷新一次。
- Antigravity 的 ACP 历史事件时间为回放时间。Host 和手机桥的 `lib/agents/agy-history.js` 只读本机 `~/.gemini/antigravity-cli/conversations/<id>.db` 的步骤类型和时间元数据，按用户轮次恢复开始及结束时间。若原始输入比回放轮次多，适配器再读取用户输入步骤的正文，逐轮核对相邻输入拼接后是否与回放完全一致，匹配后使用每组的首次开始和末次结束时间。没有可信时间时省略时长和时刻。
- F2 聚焦时 `s` 发送 `sortSessions` 切换时间与名称排序，`sessionOrder` 与会话选择器共用，置顶优先。终端帮助页（`lib/tui/help.js`）和 MCP 扫描详情（`lib/tui/mcp.js`）通过 `view.kind = tables` 传递二维行列数据。菜单的 `detailTable` 复用同一渲染器，在说明与选项上方展示可分页的表格。渲染器按当前窗口宽度统一计算列宽，各表保留独立表头，配置路径作为纯文本在单元格内换行。设置菜单按筛选后的条目循环选择，文档滚动仍在首尾停下。
- MCP 扫描详情按 Harness 分组，组内只在首行显示名称。TUI 在线目录使用 `remoteSearch` 菜单，Rust 通过 `menuSearch` 传递查询词和滚动到底事件，JS 在输入停顿 400 毫秒后向当前 Host 并发查询 MCP Registry 和 npm。每个来源独立推进游标，同一 npm 包合并为一行并保留不同版本。结果通过带菜单 ID 和查询词的 `update.search` 更新，普通菜单仍在本地筛选。
- `lib/tui/link.js` 通过本机 Host 的 `/pua/client` 订阅会话。指定 SSH 别名或配对电脑时，`lib/service/connections.js` 按传输方式和对端复用连接，`lib/service/multiplex.js` 在 `/pua/relay` 上分开各视图的订阅。Linux 的 OpenSSH 会话由 GUI 和 TUI 同接 `/pua/client?ssh=别名`。`lib/service/shared-views.js` 在同一中继内复用主机状态、会话目录和同一会话的快照与事件，指令及进度留在各自通道。最后一个视图离开时释放订阅，断线后重新从远端 Host 获取快照。文件访问仍使用独立通道。Host 通过 `host-changed` 通知所有者窗口刷新会话列表或运行状态，此通知不含聊天内容，也不经 Hive 转发。目标 Host 的 `lib/service/owner-actions.js` 执行工作区、Git 和管理操作。上述端点及 `/pua/connections` 限无浏览器来源、持有主机凭据的客户端访问。
- SSH 客户端通过 `open` 或 `attach` 请求 `thin` 快照。`lib/agents/session-history.js` 统一回放和保留未决请求，只折叠已完成的大型工具调用，展开时按会话键、实例 ID 和调用 ID 通过 `tool-detail` 读取原始事件。Host 保留完整历史，客户端不另存工具详情。Markdown 中指向图片的普通链接保留标题和路径，TUI 的 `pt-render` 和 Flutter 的 `render/file_reference.dart` 复用各端图片预览。
- 桌面通知由 `runtime/agent-host/lib/notifications/` 从各 Agent 的实时事件和安装、更新等操作生成。各端通知标题显示事件，正文首行单独显示主机名或 SSH 别名，随后显示 Agent 和会话标题、工作目录和耗时。历史回放和用户主动中断不提醒。每条远端连接通过所有者专用的 `/pua/relay` 订阅一次，通知只转发一跳，不进入 Hive。问题预览默认关闭，审批命令、登录链接和标记为私密的答案不会加入预览。
- `app/lib/desktop/notifications.dart` 与 `lib/tui/notifications.js` 通过本机 `/pua/client` 的 `notifications` 指令报告焦点和会话，接收跳转请求。本机 Host 默认经 `notify-send` 投递给 SwayNC 等桌面通知服务。桌面与 Kitty 通知发送时从当前安装版本读取透明底图标，单独更新图标无需重启 Host。直接 SSH 运行 TUI 时可经 Kitty OSC 99 回传，tmux 需要允许透传，终端链路需要保持连接。TUI 的 `/settings → Notifications` 提供事件、隐私、投递方式及焦点筛选，配置保存在本机 `~/.pua/agents/notifications.json`，可用 `Send test notification` 验证。
- Linux 图形端 `app/lib/remote/host_lease.dart` 通过 `/pua/connections` 保持连接引用。系统 OpenSSH 共用私有 ControlPath。本机 Host 通过租约的 `relayReady` 标识已建立的中继，桌面端仅在复用时并行握手和读取远端端点。主动配对的电脑经 Gateway 已认证链路转发。最后一个使用者离开时释放传输，目标机继续运行任务。移动端和使用密码或私钥的客户端通过各自的 SSH 隧道连接目标 Host。
- `lib/service/ssh-client.js` 为前台命令持有 `/pua/connections` 的 HTTP 长连接，由 Host 在 `lib/service/ssh-presence.js` 中为每条 SSH 传输复用一条 Hive 状态通道，前台、后台和普通窗口各持有一个连接引用。`lib/service/ssh.js` 在远端没有安装时部署 Host，已安装则启动或复用，协议冲突时报告错误。构建哈希不用于推断版本顺序。`lib/service/hosts.js` 管理后台 Hive 连接，CLI 在 `/pua/cli` 的 `hosts` 请求中指定 `progress: true` 时接收逐行 JSON 步骤及最终结果或错误，`lib/service/deploy-progress.js` 将进度写到标准错误。电脑和手机通过 `app/lib/remote/host_hive_links.dart` 管理所选主机的后台连接。`lib/tui/hive.js`、`lib/tui/session-tools.js` 和 `lib/tui/provider-tools.js` 提供蜂群、会话管理和 MCP 操作。`tooling/build-linux.sh` 将 Linux x86_64 musl 渲染器编入桌面和 CLI 工具包。
- `lib/agents/presence.js` 发布本机 Agent 名称、标识和忙碌、等待标志。跨设备只转发 `hive` 状态流，主机上的会话正文、审批和工作区不进入快照。

### 2.1 启动链、首页与平台通道分组

```text
app/lib/main.dart (帧探针 -> 并行加载语言/LocalPaths -> Feel.load -> 注册许可 -> 唯一 ProviderScope)
  -> app/lib/app.dart (唯一 MaterialApp; _themesFor 缓存 7 键; 首帧后预热 DistortionWave/MetalShader)
  -> app/lib/ui/shell/root_gate.dart (initialOnboardingStep() 单一判据: 本机并行解压 / 远程主机)
  -> app/lib/ui/web/mode_home.dart
       └─ 默认首页: HomeShell (ChatScreen + SessionsDrawer + QuickPanel + SystemEntryHost/LinkHost) 或 WebHome (官方 Web)
```

- 路由为分散式（页面自行 `Navigator.of(context).push`，转场走 `app/lib/ui/theme/page_transitions.dart`），仅深链（`app/lib/links/page_links.dart`）、设置索引（`app/lib/ui/settings/index/spots.dart`）和功能目录（`app/lib/ui/features/feature_catalog.dart`）有集中表。
- **平台通道按域分组**
  - **核心跨端**：`dsh/runtime`（+ `/events`）、`dsh/app`、`dsh/files`、`dsh/media`、`dsh/native-files`、`dsh/native-media`（+ `/events`）、`dsh/notify`（+ `/actions`、`/taps`）、`dsh/links`、`dsh/share`、`dsh/shortcuts`、`dsh/launch`、`dsh/launch_clip`、`dsh/launcher_icon`、`dsh/islands`、`dsh/performance`（+ `/events`）、`dsh/diagnostics`、`dsh/usage`、`dsh/voice`（+ `/events`）、`dsh/speech`、`dsh/speech_voice`。
  - **Android 专有/特权**：`dsh/phone`（+ `/events`、`/preview`、`/operator`、`/trace`）、`dsh/update`、`dsh/pet_overlay`、`dsh/dynamic_color`、`dsh/feel`、`dsh/media_video`、`dsh/picture_shortcut`、`dsh/web-files`，以及 `io.github.ccch1mneyyy.dsh_app/remote_background`。

桌面和移动端的对话与工作区 Markdown 预览共用 `app/lib/ui/chat/render/markdown_body.dart`。`file_reference.dart` 分开呈现标题和链接目标，`formula_preview.dart` 提供公式缩放、源码和 LaTeX 复制。`markdown_spacing.dart` 根据实际折行调整一级列表行距。TUI、桌面和移动端的 Markdown 表格在相邻行之间始终显示一条横线，单元格折行时不额外留白，表尾不加线。表格列宽拖动由 `table_resize.dart` 处理，`mermaid_preview.dart` 在桌面使用 Flutter 本地绘图，移动端使用 WebView。

### 2.2 统一连接装配与对话事件流

```mermaid
flowchart LR
    Host["hosts_state.dart (ActiveHostController)"] --> Conn["connection_state.dart (_connectionForHost)"]
    Conn -->|本机| Local["127.0.0.1 token -> cookie (DshHttpCarrier)"]
    Conn -->|SSH| SSH["OpenSSH / dartssh2 本地转发"] --> Hub["PUA Host (AgentHub)"]
    Conn -->|本机电脑或配对电脑| Hub
    Conn -->|Relay| Relay["dsh_remote: Relay WS + WebRTC + Noise IK (RemoteTunnelCarrier)"]
    Local & Relay --> Carrier["统一 DshCarrier -> DshClient"]
    Carrier -->|POST /api/session/prompt| RPC["DshRpc (unary)"]
    Carrier -->|WS /api/remote.mux $events| Mux["DshMux -> watch() -> ChatTranscript -> ChatState -> ChatRowsCache"]
```

DeepSeek 对话导入由 `packages/dsh_client/lib/src/deepseek_import_api.dart` 提供：`deepSeekImportLimits()` 探测 `deepseekChatImport/limits`，只有精确接口缺失或不支持 HTTP 流的承载返回 null。账户导入和已知长度归档上传通过现有 `DshHttpCarrier`（本机引擎）访问 `/api/deepseek-chat-import/account` 与 `/api/deepseek-chat-import/archive`，按 NDJSON 解析进度及终末结果；普通 HTTP/权限/业务错误原样暴露。

`RemoteTunnelCarrier` 尚无这两条 HTTP 流式通路，limits 返回 null，强行导入返回 unsupported。取消订阅撤销本次上传来源和响应读取，不回滚 Host 已写成的 Session，也不自动重试导入。

### 2.3 六条贯穿主线与不可破契约

1. **对话流**：UI → `app/lib/state/chat_state.dart`（`autoDispose.family(sessionId)`）→ `DshClient.prompt`（`POST /api/session/prompt`）；下行由引擎 `$events` 经 `DshMux`（首帧必为 `ready`）→ `DshClient.watch()` → `ChatTranscript.apply()` → `ChatState` → `ChatList` + `ChatRowsCache`。
   - 失败回合继续：`session/control` → 共享 `SessionControlHub` → `SessionPanelsController` → `ChatState.conversationContinuation`；control 变化不重启 follow，延迟的 follow 快照不覆盖实时资格。`DshClient.continueConversation` 经 `conversation_continuation_api.dart` 发送空 `session/prompt`，主机复核队列与可继续性，拒绝仍保留原错误。
   - *不变量*：业务错误走 HTTP 200 + `result.ok:false`（区分 `DshRemoteException` 与管道故障 `DshCarrierRefusedException`）；每世代先快照、durable 事件 `seq` 严格连续；审批/提问经 `$events/result` 应答并按 `eventId` 去重，发送结果未知重发复用 `requestId`。**流式性能红线**：`ChatScreen.build` 仅 watch 单个 `select` 元组，全量 `ChatState` 仅在 `ChatList.build` watch；`ChatRowsCache` 仅 draft 变化不清 `_built`；抽屉滑动时聊天不得重建。
2. **原生插件流**：宿主插件按 `sdk/plugin-kit` 契约注册 → `runtime/bridge/pua-bridge/lib/index.js` 暴露 `/pua/v1/{capabilities,inventory,occupancy,contributions,views,invoke,assets,stream,media,files,plugin-config}`（统一错误 `{error:{code,message}}`，未知路由 404 `route-not-found` 作为旧桥降级判据）→ `app/lib/plugins/native/` 与 `app/lib/plugins/seams/`（`cordis` / `dsh_ui_panel` / `pet` / `schema_config` 适配器 + `seat_planner`）→ 渲染于 `app/lib/ui/chat/dsh_ui/` 及 `app/lib/ui/plugins/`（含 `islands/` WebView 沙箱）。
   - *`ui.json` 现状*：`app/lib/ui_config/` 解析完整，当前主要消费点为 `theme.mode`、`composer.quickActions`、`hide.pluginCapsule`、`plugins.seats`（修改 `app/lib/ui_config/ui_config_schema.dart` 的页面列表后，运行 `dart app/tool/sync_ui_pages.dart` 同步 `app/assets/skills/pua-ui/schema.json`）。
3. **手机操控流**：引擎发出 MCP 工具调用，由 Android 按任务所有者结算，**失败结果不自动跨路线重放**。
   - Android：`PhoneGuest.kt` 写入 `/opt/dsh-app/phone/{relay.cjs,phone.patch.yml}` 挂载 MCP → `McpServer`/`PhonePlugin`（`dsh/phone`）→ `PhoneCore`/`PhoneTasks` → **`SafetyGate`（最终审批门）** → `a11y/`（无障碍+OCR+浮层）/ `background/`（Shizuku/ADB 虚拟屏）/ `shell/`。诊断预设按 `/opt/dsh` 中实际安装的包选择原生工具注册器或旧执行器，升级与回退均保留禁用继承工具、完整 persona 和不注入运行时上下文的约束。
   - Android caller 扩展按运行时 manifest 的 `dsh-mcp-client.diff`（兼容旧 caller 补丁名）启用，再与 MCP 服务端协商。工具批次捕获 Agent/turn，PTC 嵌套调用保留父目标和取消信号；仅未确认的 run-end 请求可重试，已接纳工具调用不重放。对应 `runtime/tests/phone-caller-context.test.mjs`、`runtime/tests/phone-caller-batch.mjs`。
4. **桌宠与社区**：桌宠事件由 `app/lib/pets/pet_signals.dart` 接收，Android 悬浮窗仅显示像素宠物。社区由 `app/lib/ui/community/` 提供。精简模式只控制这两项。
5. **多主机与远程传输流**：`app/lib/state/hosts_state.dart` + `app/lib/state/connection_state.dart` 统一收口到 `activeConnectionProvider`。登录、设备身份与刷新留在账号主站；`RemoteAccount` 校验 Host 后按目标发现网关，控制 WS 和 TURN 凭据走同一入口。精确迁移提示先于旧租约恢复，旧站仍可使用主站。
   - **隧道调用**：`packages/dsh_remote/lib/src/carrier/remote_endpoints.dart` 分开一次调用、订阅与允许重读的端点。只有明确只读请求在 Host 响应超限后可重读；附件先选会话回执或工作区路径，结果未知不切路重传。大消息按 Noise 会话协商，文件二进制读、下载和 1 MiB 分块分别判断能力。
   - **会话**：`listSessions()` 保留全量；`app/lib/state/session_list_refresh.dart` 在缺事件时仅前台可见且就绪的列表补读。`app/lib/state/chat_compaction.dart` 以原请求 ID 恢复普通 `/compact`，取得操作 ID 后只查状态或主动取消。
   - **备份与网页**：`RemoteSessionTransfer` 通过 `session.transfer.*` 导入，`app/lib/remote/session_backup/backup_store.dart` 加密保存成功或待核对的部分结果。`RemoteDshWeb` 使用当前 Noise 的 `dsh.web.open` 分配的 HTTPS 根地址，`app/lib/ui/remote/remote_web/` 按协议、主机与端口同源换票和导航；票据禁入 URL、日志或持久化。
   - **已登录设备**：`packages/dsh_client/lib/src/device_hub_api.dart` 通过 `deviceHub/list`、`deviceHub/requestLogout` 与 `deviceHub/presence` 读取设备、请求各凭据签发者注销和订阅在线状态；同一 API 经 HTTP 或 `RemoteTunnelCarrier` 传输。端点缺失或远程隧道明确返回 `METHOD_NOT_ALLOWED` 时隐藏设备能力，本机/直连的同码错误以及权限、临时错误保持可见；注销不乐观删除行，未知结果及响应过大均不自动重放。取消订阅直接关闭本次逻辑流，重连由调用方决定。
6. **语音 / 媒体 & 本地引擎生命周期**：
   - 语音：`app/lib/ui/speech/` + `app/lib/ui/chat/voice/` → `app/lib/speech/` + `app/lib/voice/` + `app/lib/state/streaming_asr_state.dart` ↔ 原生 `dsh/voice`、`dsh/speech`与 Bridge `/pua/v1/speech/{tts,asr}`。
   - 图片和视频生成工具由用户通过插件管理按需安装。运行时提供媒体文件操作与结果预览。
   - **本地引擎唯一事实源在原生层**（Android `RuntimeController.kt`）；Dart `app/lib/runtime/runtime_state.dart` 仅镜像 `dsh/runtime/events`。Android 分层升级由 `RuntimeInstaller.kt` + `EngineUpgrade.kt`（`ENGINE_PATHS` 须与 `runtime/lib/rtbuild.py` 一致）事务替换引擎层并保留用户 `/root`。
   - Android 本机启动的 `dsh` shim 与 Direct 主进程 preload 在 CLI 读 profile 前共用 `runtime/boot/local-web.mjs`，仅向 profile 末尾补入缺失的官方执行主机套件；本机 overlay 的 bridge row 同时启用 `appExecHosts`。普通 web profile 保留已有套件顺序和其他字段；安全模式仍由官方初始化器重建隔离的救援 profile，再执行同一追加步骤。启动准备不受 boot cache 开关影响。
   - **后台作业与终端**：作业所有者销毁并移除记录时，`follow` 以最后终态投影结束；取消观察者只结束订阅。后台终端发送的一次成功取消只向发送操作转发一次，同步抛错仍允许重试；终端就绪等待按单调时钟计时。回归入口为 `runtime/tests/job-follow-removal.test.mjs`、`runtime/tests/terminal-job-cancel-live.test.mjs` 和 `runtime/tests/terminal-readiness-clock.test.mjs`。

### 2.4 引擎桥路由家族（`/pua/v1/*`）

> 统一分派入口在 `runtime/bridge/pua-bridge/lib/index.js`（同时声明 `CAPABILITIES`）；完整字段与错误码契约见 [`docs/design/bridge-contract.md`](design/bridge-contract.md)。

| 路由家族 | 桥接实现入口 | 客户端 / App 消费入口 |
|---|---|---|
| `/capabilities` `/inventory` `/occupancy` | `runtime/bridge/pua-bridge/lib/index.js` | `packages/dsh_client/lib/src/dsh_go_api.dart`、`packages/dsh_client/lib/src/client_inventory_api.dart` |
| `/contributions` `/views` `/invoke` `/assets` + WS `/stream` `/media` `/files` | `runtime/bridge/pua-bridge/lib/native/routes.js`、`runtime/bridge/pua-bridge/lib/native/core.js` | `app/lib/plugins/native/native_state.dart`、`app/lib/state/plugins_state.dart` |
| `/plugin-config`（及子路径） | `runtime/bridge/pua-bridge/lib/plugin-config.js` | `packages/dsh_client/lib/src/plugin_config_api.dart`、`app/lib/state/plugin_config/plugin_config_state.dart` |
| `/sessions/deletion` `/sessions/delete` | `runtime/bridge/pua-bridge/lib/session-deletion.js` | `packages/dsh_client/lib/src/session_deletion_api.dart`、`app/lib/state/session_deletion_state.dart` |
| `/speech` `/speech/tts` `/speech/asr` | `runtime/bridge/pua-bridge/lib/speech.js` | `packages/dsh_client/lib/src/speech_api.dart`、`app/lib/speech/` |
| `/exec-hosts` + WS `/exec-hosts/channel`（本机 owner + loopback） | `runtime/bridge/pua-bridge/lib/exec-hosts/routes.js`、`provider.js`、`subprocess.js` | `app/lib/remote/exec_host_bridge.dart`、`app/lib/state/exec_host_bridge_state.dart`；业务操作沿用上游 `execHostOption/*` |
| `/agent-backends`、`/agent-backends/sessions`、`/agent-backends/image` + WS `/agent-backends/channel`（owner） | `runtime/bridge/pua-bridge/lib/agents/routes.js`、`hub.js`、`agent-install.js`、`agent-uninstall.js`、`package-install.js`、`claude-sdk.js`、`login.js`、`image-input.js`、`session-cost.js`、`dsh-ask.js` | `packages/dsh_client/lib/src/agent_backends_api.dart`（带类型的主机登录、自定义 ACP、安装结果/进度及可空费用；主机操作模型 `agent_host_ops.dart`）、`app/lib/state/agent_backend_state.dart`；会话跑着时 `cancel` 要带所见回合 `{instanceId,turnToken}`（来自 `attach` 和事件信封），过期目标记 skipped 不调后端，回执为 unknown/failed 时客户端 `cancel` 抛错；后端确认且该回合 `turn.end` 到达前拒收新输入，同号回合重叠的歧义保持到会话关闭；`install` 按后端独立安装 Claude SDK、Codex、Pi 或受支持 Linux 的 agy，进度以 `install-progress` 推送并按 `requestId` 对应请求，列表提供 `uninstallTarget` 时可确认后调用 `uninstall`，见 [安装契约](design/bridge-contract.md#外部-agent-安装)，`auth` 查登录状态或启动后端自带的登录流程（Claude 要在主机上 `claude login`）；`submit` 可带图片；后端负回执未带 `dropped:true` 时结算为 `submission-unknown`，保留暂存图片且不重发，见 [桥契约](design/bridge-contract.md#外部-agent-图片)；`cost` 为当前 live instance 最近接纳的完整会话费用报告，独立于日志裁剪，见 [费用口径](design/bridge-contract.md#外部-agent-会话费用)；桥的 hub 开会话时直接借出 stdio MCP 服务 `dsh`（工具 `ask_dsh`），独立 agent-host 则读 DSH 发布的 `ask.json` 后借出同一服务，都经桥的回环端点运行普通 DSH 会话，审批在 PUA 里做；测试 `runtime/tests/agent-host-*.test.mjs`、`agent-host-claude-install.test.mjs`、`packages/dsh_client/test/agent_cancel_test.dart`、`packages/dsh_client/test/agent_backend_ops_test.dart` |
| `/usage/collect`（POST，仅 loopback） | `runtime/bridge/pua-bridge/lib/usage.js` | `app/lib/usage/usage_stats.dart` |

`runtime/agent-host/` 的 `pua serve` 持有 AgentHub。服务使用自己的 cookie 或 Bearer 凭据，WS 只接受同源或无 Origin 的请求。客户端断开时解除观察，远端任务由主机管理。SSH 部署使用 `app/lib/remote/ssh/agent_host_package.dart` 打包的资源（`runtime/agent-host` 本身就是资源包），`app/lib/remote/ssh/agent_host_link.dart` 负责发现和部署，`app/lib/remote/ssh/ssh_link.dart` 负责转发、验证和重连。本机电脑和配对电脑使用 `app/lib/remote/computer/computer_link.dart`。详见[独立 Agent 主机](design/agent-host.md)。回归见 `runtime/tests/agent-host-service.test.mjs`、`runtime/tests/pua-cli.test.mjs`、`app/test/remote/pua_ssh_test.dart` 和 `app/test/desktop/computer_link_test.dart`。

Linux 输入框粘贴时通过 `pua/image_clipboard` 的 `readPng` 调用 `app/linux/runner/image_clipboard.cc`，GTK 返回 PNG 字节或空值。图片进入与加号选图共用的草稿附件栏，纯文本继续走 Flutter 粘贴操作。

桌面工作区由 `app/lib/desktop/ui/workspace_panel.dart` 按会话管理目录树和预览标签。全屏分栏保留目录树的显示状态，预览聚焦时左右键按目录顺序切换文件，图片支持滚轮和按钮缩放。目录浏览和搜索仍以会话工作区为界，支持指向其他项目普通文件的软链接，不递归遍历目录链接。Linux 通过 `dsh/files` 调用 `desktop/native/pdf.dart`（Poppler），通过 `dsh/media_video` 调用 `app/linux/runner/workspace_video.cc`（GStreamer 纹理）。

Linux 窗口由 `app/linux/runner/my_application.cc` 选择 Skia 渲染。桌面消息由 `desktop/ui/desktop_notices.dart` 统一放在标题栏空白处。鼠标滚轮的距离和时长由 `ui/settings/wheel_settings.dart` 设置，`desktop/wheel_scroll.dart` 按 Flutter 帧时钟分配位移。试滚区只统计有滚动位移的应用帧间隔。

Linux 打包会把 `dsh-cli-account.diff` 和 `dsh-mcp-client.diff` 应用到独立的工具 SDK，补丁和锁文件共同决定缓存版本。只有通过身份校验的连接器才能按 Agent 分配。

会话能力里的 `steer` 表示 Harness 原生支持运行中追加文字。未声明此能力时由 Host 排队。Linux DSH 与手机端共用 `agents/dsh-events.js` 回放原生事件，手机内嵌 DSH 分支使用回复对应的事件序号。会话目录合并尚未写入引擎索引的活动会话，`running` 标记仅用于当前列表。停止请求绑定实例和轮次，六秒后仍在同一轮时仅关闭该会话。

桥的主机终端由 `runtime/bridge/pua-bridge/lib/terminals/{mount,engine,host-manager,remote}.js` 独立持有，经公开 `subprocess.spawnTerminal` 创建 PTY，DSH 会话终端路径保持原有配额。Host 池只读当前 terminalController 的公开有效配置，共用上限数值和空闲回收规则；`hostTerminal/*` 的 follow 与有序 write/resize 由桥注册，协议见 [主机终端](design/bridge-contract.md#主机终端)。HTTP 能力数组按可用性追加 `host-terminal`，Relay 通过 `hostTerminal/capabilities` 查当前状态。BrowserTerminal、TerminalRetention 和 shell 解析在运行时经 `profileContext.installAnchor` 从本机引擎的 `@deepseek-ai/dsh-api-terminal-controller/src/*` 加载（`terminals/engine.js`），桥里不带引擎代码；加载不到就不报能力。回归入口为 `runtime/tests/bridge-host-terminal-*.test.mjs`、`bridge-http-errors.test.mjs` 和 `agent-host-service.test.mjs`；实际 Relay allowlist 由部署方放行。

外部 agent 的 live 列表提供 `startedAt`、`lastActive`（毫秒时间戳）与 `clients`（观察者数）；`startedAt` 是本次 live 实例的创建时间。`close-all {backend?}` 关闭调用时匹配的所有 live，包括忙会话，等待这些实例的清理后返回 `{closed:n}`；单个 `close {key}` 保持原行为。完整语义见 [桥契约](design/bridge-contract.md#外部-agent-会话状态与批量关闭)，回归见 `runtime/tests/agent-host-session-controls.test.mjs`。

AgentHub 按会话键串行处理打开和修改，同一会话同时恢复只启动一次。不同会话可并行，启动前预留运行名额，维护操作等待对应后端完成启动。ACP 适配器优先通过同一连接的 `session/load` 回放并继续会话，只有未声明加载能力的后端才走 `session/resume`。`open` 可直接附着已有进程，`open` 和 `attach` 请求 `deferCatalog` 时先返回当前模型、权限和会话状态。若响应带 `capabilities.catalogPending`，客户端通过 `capabilities` 异步补齐模型列表和原生命令，只应用于本次附着。

AgentHub 的 `preview` 按通道容量分页。支持唤醒前预览的后端可并行读取历史，TUI 临时显示最近 40 条，收到正式快照时整体替换。Dart 客户端先显示最近一页，把返回的 `next` 作为下一次的 `before`，按时间顺序合并。大体积 Codex 记录只读取已完成的可见消息，续聊按首条重叠提问衔接历史。

外部 Agent 的会话目录由 Host 和手机桥的 `lib/agents/session-catalogs.js` 按 Agent 与工作目录共享。TUI 和 Flutter 的 `packages/dsh_client/lib/src/agent_session_catalog.dart` 使用 WS `catalog-watch` 接收 `session-catalog`，Remote 客户端通过 `agentBackends/watch` 订阅同一目录。Host 在会话变化后刷新，查询失败时保留最近成功的列表并通知客户端，最后一个订阅释放后停止定时查询。单次读取和订阅的区别见[目录缓存契约](design/bridge-contract.md#外部-agent-会话目录缓存)。回归见 `runtime/tests/agent-host-catalog-cache.test.mjs` 和 `runtime/tests/pua-cli.test.mjs`。

外部 agent 的资源默认值在 hub 构造时按宿主启动标记选择：`DSH_GO_RUNTIME_ROOT`（Android）非空时，最多 2 个会话、空闲阈值 10 分钟；电脑仍为 4 个、30 分钟。owner 可通过 `settings` 读取和保存 `idleMinutes` / `maxLive`，数据由两份 `agents/session-settings.js` 存在各自 host 的数据目录，保存成功后应用；新开会话先读取保存的限制，调低 `maxLive` 不直接关闭已有忙会话，见 [资源设置契约](design/bridge-contract.md#外部-agent-资源设置)。手机 ACP 后端的检测等待上限为 45 秒，其他检测仍为 20 秒；这是主机等待上限，超时不表示已终止后端探测。非零阈值每 60 秒检查，仅处理无观察者且 idle/disposed 的会话；0 在空闲且无人观察时立即关闭，包括第一次 attach 前的空档。满了再开新会话时先关最久没动的空闲会话，旧实例清理完才复用容量。此策略依据实际承载 hub 的宿主，与观察者 App 的平台无关；回归见 `runtime/tests/agent-host-settings.test.mjs`、`runtime/tests/agent-host-limits.test.mjs`、`runtime/tests/agent-host-phone-defaults.test.mjs`。

`ask_dsh` 的 MCP 配置在外部 agent 打开时提供；首次打开的调用标识绑定到公开 hub key，同一 Hub 中关闭后恢复继续使用它，host 重启不保留此映射。同一 Hub 会话的稳定 MCP key 上的调用依次执行，默认续用该 key 上次用过的 DSH 会话，显式 `session_id` 会成为之后的默认。DSH 会话有运行中的回合、排队或待审批的输入时，新问题返回 busy，空 prompt 可以继续等。单次默认等 150 秒，到点正常返回 `still-running`，DSH 继续执行；同 key、同会话的空 prompt 沿未完成问题的原游标续等，用本次 wait 游标限定终态检查，取得终态后清记录。agent 真正放弃调用时撤回本次排队的输入，找不到该排队项则取消会话。工具请求带 `_meta.progressToken` 时每 30 秒发一次 MCP progress（只是等待计数）。审批仍由普通 DSH 会话处理，用宿主默认预设和策略。

插件配置的准入失败由 WebServer 原生鉴权决定。仅当 `/pua/v1/plugin-config` 或其子路径被原生鉴权拒绝为 503 时，响应提供 `host-unavailable` 业务错误，让客户端与 App 保持“主机暂不可用”的分类；HEAD 保留响应头而不发送正文。`x-pua-guard: reject` 仅兼容现有诊断探针，不参与准入。401/403、其他路径、业务 handler 自己返回的 503 及 upgrade 响应保持各自语义；服务恢复后由下一请求重新执行原生鉴权。

## 3. 按功能找文件 & 改法速查矩阵

| 功能垂线 | UI 入口 | State / 核心逻辑 | Client / Bridge / 原生 / 云端 | 关键契约 / 生成脚本 | 最小验证命令 |
|---|---|---|---|---|---|
| **Agent 安装与工具授权** | `app/lib/ui/remote/agent_settings_page.dart`、`app/lib/ui/plugins/connectors_page.dart` | `app/lib/state/agent_install_state.dart`、`applicationRuntimeProvider` | AgentChannel 按 Host 的 `features`、`enabled`、`install` 和 `uninstallTarget` 显示管理操作，使用 `auth`、`backend-enabled`、`uninstall` 与应用服务的 `POST /runtime` | `runtime/agent-host/lib/managed/`、`runtime/bridge/pua-bridge/lib/mobile/{application-tools,bundled-package}.js` | `node --test runtime/tests/managed-host.test.mjs`（设置 `DSH_PREFIX` 可验证离线恢复） |
| **Linux 桌面版** | `app/linux/runner/`、`app/lib/desktop/ui/` | `app/lib/desktop/local_computer.dart`、`app/lib/desktop/window.dart` | `runtime/agent-host/`、`app/lib/desktop/native/` | `app/linux/CMakeLists.txt`、`tooling/desktop/linux/AppRun`、`tooling/build-linux.sh` | `(cd app && flutter test test/desktop)`、`bash tooling/build-linux.sh` |
| **外壳、首页与深链** | `app/lib/ui/shell/root_gate.dart`、`app/lib/ui/shell/home_shell.dart`、`app/lib/ui/features/feature_catalog.dart`、`app/lib/ui/settings/slim_mode_section.dart`、`app/lib/ui/onboarding/slim_step.dart` | `app/lib/main.dart`、`app/lib/app.dart`、`app/lib/state/ui_mode_state.dart`、`app/lib/state/slim_mode_state.dart`、`app/lib/links/page_links.dart`、`app/lib/ui_config/` | `dsh/app`、`dsh/links`、`dsh/shortcuts` | 新页用 `AppPage`；守 `app/test/arch/import_direction_test.dart` 与 `app/test/ui_config/schema_sync_test.dart` | `(cd app && flutter test test/arch/ test/ui_config/schema_sync_test.dart)` |
| **对话页与流式渲染** | `app/lib/ui/chat/chat_screen.dart`、`app/lib/ui/chat/chat_list.dart`、`app/lib/ui/chat/chat_rows.dart`、`app/lib/ui/chat/chat_rows_cache.dart`、`app/lib/ui/chat/render/` | `app/lib/state/chat_state.dart`、`app/lib/state/reply_versions_state.dart`、`app/lib/state/cot_translation_state.dart` | `packages/dsh_client/lib/src/session_api.dart`、`packages/dsh_client/lib/src/messages_api.dart`、`packages/dsh_client/lib/src/transcript.dart`、`packages/dsh_client/lib/src/mux.dart` | 守 §2.3 流式性能契约；改行模型必跑 chat 行缓存与几何回归 | `(cd app && flutter test test/chat/chat_rows_test.dart test/chat/chat_rows_cache_test.dart test/chat/stream_geometry_test.dart)` |
| **会话列表、搜索与安全删除** | `app/lib/ui/shell/sessions_drawer.dart`、`app/lib/ui/shell/session_search_page.dart`、`app/lib/ui/session/`、`app/lib/ui/replay/` | `app/lib/state/sessions_state.dart`、`app/lib/state/session_deletion_state.dart`、`app/lib/state/session_export.dart`、`app/lib/state/session_search.dart` | `packages/dsh_client/lib/src/session_deletion_api.dart`、`runtime/bridge/pua-bridge/lib/session-deletion.js`、`runtime/agent-host/lib/agents/harnesses/dsh/deletion.js` | 删除前必先读 `/sessions/deletion` `supported:true`；由原生 `workspaceRegistry.deleteSession` 处理 | `node --test runtime/tests/{session-deletion-route,harness-driver,mobile-dsh-backend}.test.mjs` + `(cd packages/dsh_client && dart test)` |
| **冷会话标题与投影刷新** | `app/lib/ui/shell/sessions_drawer.dart` | `runtime/patches/dsh-api-session-controller.diff`、`runtime/patches/dsh-session-projection-cache.diff` | `runtime/patches/dsh-storage-domain.diff`、`runtime/patches/dsh-storage-json.diff` | 按记录刷新外部 checkpoint；缺失时只读 JSONL | `DSH_PREFIX=<engine-prefix> node --test runtime/tests/title-projection-refresh.test.mjs`；`node runtime/tests/title-cache-stat-regression.mjs <engine-prefix>` |
| **工具声明的历史查询与校验** | 引擎请求组装 | `runtime/patches/dsh-session-store.diff` | SessionData 状态与 Session surface | 多个 tool-addition 共用当前消息内索引；历史 header和首错顺序保持 | `DSH_PREFIX=<engine-prefix> node --test runtime/tests/developer-header-cost.test.mjs runtime/tests/tool-history-lookup.test.mjs` |
| **模型、供应商与引擎配置** | `app/lib/ui/providers/providers_page.dart`、`app/lib/ui/engine_settings/`、`app/lib/ui/settings/index/spots.dart`、`app/lib/ui/access/`、`app/lib/ui/account/`、`app/lib/ui/plugins/connectors_page.dart` + `app/lib/ui/plugins/mcp/`（自定义 MCP 服务器）+ `app/lib/ui/plugins/official_connectors.dart`（官方连接器）+ `app/lib/ui/plugins/connector_accounts.dart`（连接器账号）+ `app/lib/ui/plugins/mcp/mcp_host_server_form_page.dart`（主机设置里的 MCP 服务器）+ `app/lib/ui/plugins/mcp/mcp_server_advanced_page.dart`（自定义服务器的高级项，经 bridge 的 `mcp-server-*` 行例外） | `app/lib/state/providers_state.dart`、`app/lib/state/models_state.dart`、`app/lib/state/engine_settings_state.dart`、`app/lib/state/settings_state.dart`、`app/lib/state/provider_keys.dart`、`app/lib/state/custom_mcp_state.dart`、`app/lib/state/mcp_host_servers_state.dart` | `packages/dsh_client/lib/src/providers_api.dart`、`packages/dsh_client/lib/src/engine_settings_api.dart`、`runtime/provider-discovery/`、`packages/dsh_client/lib/src/connectors_api.dart`、`packages/dsh_client/lib/src/custom_mcp_api.dart`、`packages/dsh_client/lib/src/mcp_servers_api.dart`、`packages/dsh_client/lib/src/account_notifications_api.dart` | 发现请求头补丁由 `runtime/provider-discovery/generate.py --prefix <npm前缀> --output <目录>` 以发布包为原像按包生成；密钥只走安全存储；设置标题与入口单一源在 `spots.dart` + `app/lib/ui/settings/index/settings_pages.dart` | `DSH_PREFIX=<已打补丁前缀> node --test runtime/tests/provider-discovery-headers.test.mjs` + `(cd app && flutter test test/settings/ test/providers/)`；`(cd packages/dsh_client && dart test test/mcp_management_api_test.dart)` + `(cd app && flutter test test/plugins/connectors_mcp_test.dart)`；`(cd packages/dsh_client && dart test test/account_notifications_api_test.dart)` |
| **技能目录与变更通知** | `app/lib/ui/features/skills_page.dart`、`app/lib/ui/chat/slash_palette.dart` | `app/lib/state/features_state.dart`、`app/lib/state/commands_state.dart` | `packages/dsh_client/lib/src/features_api.dart`、`runtime/patches/dsh-api-remotes.diff` | Host 转发已有的无参数 `skills/change`，SDK 以 `UnknownHostEvent` 保留；消费者按自己的会话重新读取 `skills/list` | `DSH_TEST_PREFIX=<engine-prefix> node --test runtime/tests/skill-catalog-remote-change.test.mjs` |
| **计划模式与待决恢复** | 上游 `/plan` 命令、`exit_plan_mode` 工具 | `runtime/patches/dsh-plan-mode.diff` | 上游 PlanModeController、JSONL SessionData 与 projection cache | 只恢复成功命令的待决选择；失败命令保留此前选择，取消后不复活；提议步骤的策略、状态与工具保持一致 | `DSH_PREFIX=/path/to/isolated/0.3-prefix node --test runtime/tests/plan-pending-restore.test.mjs runtime/tests/plan-failed-command-pending.test.mjs` |
| **输入投递、去重与恢复** | 上游 Session Remote 的 prompt / fork | `runtime/patches/dsh-agent-loop.diff`、`runtime/patches/dsh-api-session-controller.diff` | 原生 receipt、SessionData / JSONL 与 AgentLoop claim | 首次入队即确认接收；失败后保留未入模输入，同 ID 重试只确认；fork 的父输入不占子会话请求 ID | `DSH_PREFIX=/path/to/isolated/0.3-prefix node --test runtime/tests/input-receipts-native.test.mjs` |
| **外部 Agent 交接包** | 客户端确认后自行提交 | `runtime/bridge/pua-bridge/lib/agents/handoff.js` | `runtime/bridge/pua-bridge/lib/agents/hub.js`、`routes.js` | [桥契约](design/bridge-contract.md#外部-agent-交接包)：只读保留日志，有结构出处，不自动执行 | `node --test runtime/tests/agent-host-handoff.test.mjs` |
| **AgentHub 会话管理** | `app/lib/ui/shell/drawer/{agent_session_list,agent_session_menu}.dart` | `app/lib/state/agent_backend_state.dart` | AgentChannel 的 `organize` | `runtime/bridge/pua-bridge/lib/agents/{harness-registry,command-registry,hub,fork,session-library,session-title,codex-preview}.js` 与 `runtime/agent-host/lib/agents/` 同步。引擎通过注册表接入。会话库管理别名、置顶和图片布局。原生历史、改名、分支、归档和删除由适配器负责。超出 SDK 读取上限的 Codex 分页记录只预览文件末尾已完成的可见消息 | `app/test/agents/agent_session_menu_test.dart`、`runtime/tests/{session-library,agent-command-registry}.test.mjs` |
| **会话操作与轨迹** | `app/lib/ui/chat/{chat_screen,agent_chat_screen,trajectory_sheet,step_detail_page}.dart`、`ui/session/session_detail_page.dart` | `app/lib/state/session_hub.dart` → `chat_state.dart` 或 `agent_backend_state.dart` | Android 本机统一使用 AgentChannel，直连 DSH 主机使用原生接口 | 共用普通消息发送、停止、会话轨迹和步骤详情。后端负责各自的会话恢复和历史分页。Agent 待办按轮展示，进度面板保留最后一次上报 | `app/test/agents/agent_permissions_ui_test.dart`、`packages/dsh_client/test/agent_transcript_test.dart` |
| **Agent 会话工作区** | `app/lib/ui/session/agent_conversation_panel.dart`、`workspace_files.dart` | `app/lib/state/agent_workspace.dart`、`workspace_state.dart`、`artifact_files.dart` | `AgentChannel.request('workspace')` → 桥和独立主机的 `lib/agents/{commands,hub,workspace}.js` | owner 只读，按主机、后端和会话区分。根目录由主机从运行中、最近关闭的会话或后端目录取得。本机 DSH 同样使用 Hub 工作区，直连 DSH 主机保留 `workspaceFiles` | `runtime/tests/agent-workspace.test.mjs`、`app/test/agents/agent_workspace_test.dart` |
| **Android AgentHub 与会话交接** | `app/lib/ui/remote/agents_page.dart`、`app/lib/ui/chat/agent/agent_handoff_sheet.dart` | `app/lib/state/mobile_runtime.dart`、`app/lib/state/connection_state.dart` | `DshProcess.kt` → `runtime/bridge/pua-bridge/lib/mobile/host.js` → `agents/hub.js`，本机适配器由 `mobile/harnesses.js` 注册，DSH 由 `mobile/{dsh-backend,dsh-events,dsh,child}.js` 驱动 | [本机控制与授权](design/bridge-contract.md)，救援模式保留原启动链 | `runtime/tests/mobile-agent-runtime.test.mjs`、`runtime/tests/mobile-dsh-backend.test.mjs`、`app/test/agents/mobile_handoff_test.dart` |
| **Android 官方连接器授权** | `app/lib/ui/plugins/mobile_connectors_card.dart`、`app/lib/ui/plugins/mcp/{agent_mcp_access_card,mcp_grant_controls,local_mcp_service_page}.dart` | `app/lib/state/mobile_connectors.dart`、`app/lib/state/agent_mcp_access.dart` | `runtime/bridge/pua-bridge/lib/mobile/host.js` · `connectors.js` · `connector-packages.js` · `official.js` · `catalog.js` | 本机应用服务通过受保护的 `/runtime` 管理安装及账号，独立加载 Cordis 账号服务，空闲回收。仅开放 OAuth 回调路径。所有 Agent 包括 DSH 均须按安装实例及账号授权，调用时复核 | `runtime/tests/official-connectors.test.mjs`、`app/test/agents/{agent_access_ui,local_mcp_service}_test.dart` |
| **Android 本机 MCP 目录** | `app/lib/ui/plugins/mcp/mcp_directory.dart`、`app/lib/ui/plugins/mcp/mcp_discovery_card.dart` | `app/lib/state/mcp_registry.dart`、`app/lib/state/mobile_runtime.dart` | `runtime/bridge/pua-bridge/lib/mobile/{catalog,import-servers,mcp-packages}.js`、`runtime/bridge/pua-bridge/lib/mobile/pypi_mcp.py` | 添加页统一搜索官方连接器、第三方常用连接器（`third_party_connectors_card.dart`）、MCP Registry 与 npm，支持手动添加。管理页发现本机配置，用户确认后再次核对、备份并移除原条目。按包和版本复用安装目录，最后一个引用移除时清理。 | `app/test/plugins/mcp_directory_test.dart` |
| **新对话默认 Agent 与 MCP 授权** | `app/lib/ui/remote/primary_agent_row.dart`、`app/lib/ui/plugins/connectors_page.dart`、`app/lib/ui/plugins/mcp/{agent_mcp_access_card,mcp_grant_controls,local_mcp_service_page}.dart` | `app/lib/state/primary_agent.dart`、`app/lib/state/agent_mcp_access.dart` | `runtime/bridge/pua-bridge/lib/agents/{remote,mcp-access,peer-server,shared-mcp}.js`、`runtime/bridge/pua-bridge/lib/mobile/{mcp-manager,catalog,local-mcp}.js` | [桥契约](design/bridge-contract.md)。Android 本机会话通过 `pua_mcp` 搜索、安装和调用已授权的服务。回环 HTTP 服务可由用户确认启动配置，本机引擎启动时恢复，调用时按需拉起。仅安装者可在私有状态更新或移除自己安装的服务。共享授权、官方账号登录及配置迁移由应用用户操作。ACL 限制经代理转发的调用，工作区与 CLI 文件仍共享。 | `runtime/tests/{agent-mcp-access,mobile-mcp-manager,mobile-mcp-recovery}.test.mjs`、`app/test/agents/{agent_access_ui,local_mcp_service}_test.dart` |
| **聊天中的小红书笔记** | Markdown、附件网页和小应用 | `app/lib/links/chat_links.dart`、`app/lib/ui/chat/open_chat_link.dart` | Android `LinksPlugin.kt` · `dsh/links` 的 `openRedNote` | 只向小红书包投递笔记与官方网页，失败后由用户选择 | `app/test/links/chat_links_test.dart` |
| **外部 Agent 清单与指令文件** | `app/lib/ui/remote/agent_inventory_pages.dart`、`agent_instruction_file_page.dart` | `runtime/agent-host/lib/agents/instruction-files.js`（与 bridge 同份） | 两份 `agents/hub.js`、`commands.js`；清单来自 bundled dsh-TUI 的 `inventory(session)` | [桥契约](design/bridge-contract.md#外部-agent-清单与指令文件)：逐 live 最近成功清单授权路径，临时写后 rename | `node --test runtime/tests/agent-host-inventory.test.mjs` |
| **外部 Agent 诊断日志** | 后端 debug / warn / stderr 和 SDK 安装输出 | `runtime/bridge/pua-bridge/lib/agents/diagnostics.js` | `runtime/bridge/pua-bridge/lib/agents/hub.js`、`claude-sdk.js` | 只在日志入口清理已知凭据格式与 URL 路径/查询，事件原文不改 | `node --test runtime/tests/agent-host-diagnostics.test.mjs runtime/tests/agent-host-claude-install.test.mjs` |
| **自定义 ACP 后端** | owner Agent channel；已有后端列表 | `runtime/bridge/pua-bridge/lib/agents/custom-acp.js` | `runtime/bridge/pua-bridge/lib/agents/hub.js`、`routes.js` | [桥契约](design/bridge-contract.md#自定义-acp-后端)：持久化命令与 argv，删配置不关闭已运行会话 | `node --test runtime/tests/agent-host-custom.test.mjs` |
| **外部 Agent API Key** | `app/lib/ui/remote/agent_api_keys_page.dart`、`agent_api_key_form_page.dart`（Key 列表与添加/编辑）、`agent_sign_in_page.dart`（登录方式） | `runtime/bridge/pua-bridge/lib/agents/api-keys.js`（与 `runtime/agent-host/lib/agents/` 同份） | `runtime/bridge/pua-bridge/lib/agents/hub.js`、`commands.js`；Claude/Codex 使用 dsh-TUI 渠道，agy 使用独立 metadata 和启动环境；共用 DSH 凭据库 | [桥契约](design/bridge-contract.md#外部-agent-api-key)：Key 只回末四位，新进程生效；`keyId:null` 解除主机覆盖，agy 保留父 `GEMINI_API_KEY` | `node --test runtime/tests/agent-host-api-keys.test.mjs runtime/tests/agent-host-agy-api-keys.test.mjs`；`(cd packages/dsh_client && dart test test/agent_backend_ops_test.dart)` |
| **外部 Agent 模型渠道** | `app/lib/ui/remote/model_channels_page.dart`、`model_channel_page.dart`、`app/lib/ui/remote/channels/`（一等官方 OAuth 行、渠道表单、快速切换弹层 `agent_channel_sheet.dart`、`agent_route_chip.dart`）及侧栏/聊天 `/channel`/模型弹窗入口 | `app/lib/state/model_channels_state.dart`、`model_channel_presets.dart`、`agent_channel_switch.dart`、`agent_channel_models.dart`；`runtime/bridge/pua-bridge/lib/agents/channels.js`、`gateway.js`、`gateway-sessions.js`、`gateway-translate.js`、`acp-env.js`、`oauth-detect.js`（均与 `runtime/agent-host/lib/agents/` 逐字节同份） | `packages/dsh_client/lib/src/agent_backends_channels_api.dart`、`agent_host_ops.dart`；`api-keys.js`、`login.js`、`hub.js`、`commands.js`；登记 `model-channels.json` 与 `<dataRoot>/channel-homes/` 隔离目录，Key 在 DSH 凭据库。启动前从已分配的渠道读取模型。对模型目录固定的 ACP 客户端，网关按会话分配独立路径，选择只影响本会话的主渠道。桌面 DSH ACP 使用独立的 `--patch` 配置，密钥通过子进程环境传入。手机原生 DSH 通过 `mobile/child.js` 在会话范围内注册渠道，关闭会话时释放；两端使用同一套渠道保存和切换接口 | [桥契约](design/bridge-contract.md#外部-agent-模型渠道)：由各 Harness 插件声明支持的渠道绑定；直连与 `127.0.0.1` 四协议互转网关并存，独立探测本机 OAuth 且不覆写 OAuth 凭据，首字节前 Failover | `node --test runtime/tests/agent-host-gateway-translate.test.mjs runtime/tests/agent-host-gateway-server.test.mjs runtime/tests/agent-host-all-backends-channels.test.mjs runtime/tests/agent-host-channels.test.mjs runtime/tests/bridge-package.test.mjs runtime/tests/agent-permissions-hive.test.mjs`；`(cd packages/dsh_client && dart test test/agent_backend_ops_test.dart)`；`(cd app && flutter test test/remote/model_channels_ui_test.dart)` |
| **失败回合继续接口** | 界面读取 `ChatState.conversationContinuation` 或 `SessionPanels.conversationContinuation` | `app/lib/state/chat_state.dart`、`app/lib/state/session_detail_state.dart`、`app/lib/state/session_control_stream.dart` | `packages/dsh_client/lib/src/conversation_continuation_api.dart`、`packages/dsh_client/lib/src/models.dart` | baseline 缺键清除；delta 缺键保留；control cut 失效清资格；不以旧 follow 快照覆盖实时值 | `(cd packages/dsh_client && dart test test/conversation_continuation_test.dart)`；`(cd app && flutter test test/chat/conversation_continuation_state_test.dart)` |
| **本地引擎与生命周期** | `app/lib/ui/engine/engine_screen.dart`、`app/lib/ui/onboarding/`、`app/lib/ui/safe_mode/` | `app/lib/runtime/runtime_state.dart`、`app/lib/runtime/runtime_bridge.dart`、`app/lib/runtime/local_paths.dart`、`app/lib/state/engine_control.dart`、`app/lib/state/android_features.dart` | `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/runtime/` + `runtime/build-runtime.sh` | 新补丁必入 `runtime/patches/pins.json` `targetSets`；生命周期身份不匹配后的显式放弃由已观察事件前缀见证跨冷启保留，不映射旧调用或重放工具 | `(cd app && flutter test test/runtime/)` + Android 真机 |
| **重启恢复决定** | 恢复提示入口接入 | Host 全局恢复报告 | `packages/dsh_client/lib/src/session_auto_resume_api.dart` | `sessionAutoResume/watch` 全量视图，`decide` 接收会话决定与旧运行回执；不重放决定 | `(cd packages/dsh_client && dart test test/session_auto_resume_api_test.dart)` |
| **[蜂巢状态](design/agent-hive.md)** | `app/lib/ui/hive/hive_page.dart` | `app/lib/state/hive_state.dart` | `packages/dsh_client/lib/src/` 的 Hive 订阅 | `runtime/agent-host/lib/agents/presence.js` 和手机桥接对应实现 | `app/test/hive/`、`runtime/tests/agent-host-link.test.mjs` |
| **外部 Agent 后端与 Relay** | `app/lib/ui/remote/agent_backend_section.dart`、`app/lib/ui/remote/agent_settings_page.dart`（Agent 设置；`agent_inventory_pages.dart`、`agent_instruction_file_page.dart` 看 MCP/技能/子代理、改指令文件）、`app/lib/ui/chat/agent_chat_screen.dart`（`agent/` 下模型、权限模式、用量弹层与 `agent_commands.dart` 指令面板）、`app/lib/ui/session/agent_conversation_panel.dart`（对话详情：页、半屏或侧栏） | `app/lib/state/agent_backend_state.dart`、`app/lib/state/agent_settings_state.dart`（新对话默认值按主机+Agent 存本机，开新会话时套用）、`packages/dsh_client/lib/src/agent_transcript.dart` | `packages/dsh_client/lib/src/agent_backends_api.dart`、`packages/dsh_client/lib/src/agent_backends_remote.dart`；`packages/dsh_remote/lib/src/carrier/remote_endpoints.dart`；`runtime/bridge/pua-bridge/lib/agents/` | `docs/design/bridge-contract.md`；[选择性后端检测](design/bridge-contract.md#外部-agent-后端检测) 的 `list.only` 只探测点名后端，其余沿用上次结果，从未检测的行带 `unknown:true`；正式 call/watch/image 端点，外部 Host allowlist 仍是部署依赖，输入不自动重发；会话级 `inventory`、`instruction-file`、`instruction-file-save` 带 `{key}`，旧主机回 `unknown-op`/`unsupported` 时界面只提示更新主机 | `node --test runtime/tests/agent-host-backends.test.mjs runtime/tests/bridge-agent-remote.test.mjs`；真实引擎 `DSH_PREFIX` + `runtime/tests/bridge-agent-remote-engine.test.mjs`；`(cd packages/dsh_remote && dart test test/agent_backends_endpoints_test.dart)` |
| **远程主机、备份与远程 WebUI** | `app/lib/ui/remote/remote_screen.dart`、`app/lib/ui/remote/session_backup_page.dart`、`app/lib/ui/remote/remote_web/`、`app/lib/ui/web/dsh_web_launcher.dart` | `app/lib/state/hosts_state.dart`、`app/lib/state/connection_state.dart`、`app/lib/state/session_backup_state.dart`、`app/lib/state/remote_web_state.dart`、`app/lib/remote/` | `packages/dsh_remote/`、`packages/dartssh2/`、`app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/remote/` | 新增远程端点先核 `harnessRemoteAllowlist`；访问票据禁落盘/禁进 URL | `(cd packages/dsh_remote && dart test)` + `(cd app && flutter test test/remote/ test/remote_web/)` |
| **手机操控** | `app/lib/ui/phone/phone_control_screen.dart`、`app/lib/ui/phone/dnd_mode_page.dart` | `app/lib/state/phone_state.dart`、`app/lib/state/phone_skills_state.dart`、`app/lib/state/phone_operator_state.dart`、`app/lib/phone/` | `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/` | 必须过 `SafetyGate`/任务授权；桌面单测不可替代真机 | `(cd app && flutter test test/phone/)` + `(cd app/android && gradle :app:testArm64DebugUnitTest)` + 真机验收 |
| **原生插件协议、座位与市场** | `app/lib/ui/plugins/plugins_screen.dart`、`app/lib/ui/plugins/market_tab.dart`、`app/lib/ui/plugins/engagement_widgets.dart`、`app/lib/ui/plugins/islands/`、`app/lib/ui/plugins/seats/`、`app/lib/ui/chat/dsh_ui/dsh_ui.dart`、`app/lib/ui/cordis/` | `app/lib/state/plugins_state.dart`、`app/lib/state/plugins/`、`app/lib/state/market_stats.dart`、`app/lib/state/plugin_config/`、`app/lib/plugins/native/`、`app/lib/plugins/seams/` | `runtime/bridge/pua-bridge/lib/native/`、`runtime/bridge/pua-bridge/lib/plugin-config.js`、`sdk/plugin-kit/`、`market/`、`services/share-worker/src/market.ts` | 改 SDK/桥/视图后跑 §4 完整生成链；`sdk/plugin-kit` 同步 `app/assets/skills/pua-plugin/` | `(cd sdk/plugin-kit && npm test)` + `node --test runtime/tests/*native*.test.mjs` + `(cd market && npm test)` |
| **Bot 与定时自动化** | `app/lib/ui/bots/bots_page.dart`、`app/lib/ui/features/schedules_page.dart`、`app/lib/ui/features/schedule_editor/` | `app/lib/state/bots_state.dart`、`app/lib/state/schedule_editor_state.dart` | `packages/dsh_client/lib/src/dsbot_api.dart`、`packages/dsh_client/lib/src/schedule_list_api.dart` | 定时调度鉴权与 RRULE 规则由引擎补丁守卫 | `(cd app && flutter test test/bots/)` + `node --test runtime/tests/*schedule*.test.mjs` |
| **时间线编辑** | 会话页接入 | 会话 `timeline` 投影与代理 admission | `packages/dsh_client/lib/src/timeline_api.dart`、`packages/dsh_client/lib/src/timeline_models.dart` | owner 的 `/timeline/edit` 通道；control 保存与普通 prompt 交付分开，未启用返回 null | `(cd packages/dsh_client && dart test test/timeline_api_test.dart)` |
| **子代理团队、工作区与终端** | `app/lib/ui/agents/team_page.dart`、`app/lib/ui/workspace/workspaces_page.dart`、`app/lib/ui/terminal/terminal_page.dart`、`app/lib/ui/features/jobs_page.dart` | `app/lib/state/agents_state.dart`、`app/lib/state/workspaces_state.dart`、`app/lib/state/workspace_state.dart`、`app/lib/state/terminal_state.dart` | `packages/dsh_client/lib/src/agents_api.dart`、`packages/dsh_client/lib/src/agent_team_api.dart`、`packages/dsh_client/lib/src/workspaces_api.dart`、`packages/dsh_client/lib/src/terminal_api.dart`、`packages/dsh_client/lib/src/exec_hosts_api.dart` | 任务板按根会话读取 `agentTeam`，模式经 `agentTeams/setEnabled` 写入，变化走 `session/control`；Remote 允许开关但不在响应超大后重派 | `(cd app && flutter test test/agents/ test/terminal/ test/workspace/)`；`(cd packages/dsh_client && dart test test/agent_team_api_test.dart test/agent_team_toggle_test.dart test/exec_hosts_api_test.dart)`；`(cd packages/dsh_remote && dart test test/agent_team_endpoints_test.dart)` |
| **语音输入、实时通话与朗读** | `app/lib/ui/speech/voice_call_page.dart`、`app/lib/ui/chat/voice/` | `app/lib/speech/`、`app/lib/voice/`、`app/lib/state/voice_state.dart`、`app/lib/state/streaming_asr_state.dart` | `packages/dsh_client/lib/src/speech_api.dart`、`runtime/bridge/pua-bridge/lib/speech.js`、`app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/speech/` | 音频焦点由各端原生协调器管理 | `node --test runtime/tests/bridge-speech.test.mjs` + `(cd app && flutter test test/speech/ test/voice/)` |
| **创意工坊、主题包、特效与桌宠** | `app/lib/ui/workshop/workshop_screen.dart`、`app/lib/ui/workshop/workshop_theme_preview_sheet.dart`、`app/lib/ui/pets/pet_settings_page.dart`、`app/lib/ui/fx/`、`app/lib/ui/theme/`、`app/lib/ui/wallpaper/` | `app/lib/workshop/`、`app/lib/state/market_stats.dart`、`app/lib/themes/`、`app/lib/pets/`、`app/lib/feel/`、`app/lib/state/appearance_state.dart` | `services/share-worker/src/workshop.ts`、`services/share-worker/src/pet-market.ts`、`app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/`、`app/shaders/fx/` | 主题缓存键见 `app/lib/app.dart`；动效遵 `.agents/skills/flutter-motion/SKILL.md`；打包脚本 `app/tool/make_pet_pack.py` | `(cd app && flutter test test/workshop/ test/pets/ test/theme/ test/fx/)` |
| **文件与附件预览** | `app/lib/ui/files/files_page.dart`、`app/lib/ui/chat/media/` | `app/lib/state/attachments.dart`、`app/lib/media/` | `packages/dsh_client/lib/src/files_api.dart`、`app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/` | 图片、视频与插件返回的媒体卡片 | `(cd app && flutter test test/media/ test/files/)` |
| **分享、论坛与匿名统计** | `app/lib/ui/share/`、`app/lib/ui/share_code/`、`app/lib/ui/share_hosted/`、`app/lib/ui/forum/forum_home_page.dart`、`app/lib/ui/community/` | `app/lib/share_code/conversation_redact.dart`、`app/lib/share_hosted/hosted_client.dart`、`app/lib/forum/`、`app/lib/usage/`、`app/lib/diagnostics/` | `services/share-worker/src/index.ts`、`runtime/bridge/pua-bridge/lib/usage.js`、`infra/forum/` | 导出前必经脱敏打码；托管链接端到端加密（密钥仅在 `#k=`） | `(cd services/share-worker && npm test)` + `(cd app && flutter test test/share/ test/share_code/ test/share_hosted/ test/usage/)` |
| **自更新、打包构建与 CI** | `app/lib/ui/update/update_sheet.dart`、`app/lib/ui/update/update_launch_check.dart` | `app/lib/state/update_state.dart`、`app/lib/update/` | `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/update/`、`tooling/build-apk.sh`、`tooling/dev-run.sh`、`.github/workflows/` | Android `targetSdk=28` + `useLegacyPackaging=true` | `python3 -m unittest discover -s tooling -p 'test_*.py'` + `(cd app && flutter test test/update/)` + 看 `CI OK` |
| **多语言文案与用户指南** | 全局 `context.l10n` / `appL10n` | `app/lib/l10n/parts/` → `app/lib/l10n/gen/` | `docs/guide/`→ `app/assets/skills/pua-guide/` | 内置中文和英文（`zh`/`en`）与平台原生同步，用户指南保持中英（非中文回退英文）；严禁手改生成物 | `python3 app/tool/l10n_merge.py --check && python3 app/tool/guide_sync.py --check` |

插件包管理的引擎侧改动集中在 `runtime/patches/dsh-plugin-manager.diff`。更新在修改 profile 前重新核对已安装版本，并保留锁内的最终 bundle 选择；取消在恢复文件前确认本次启动的进程组已停止，无法确认时保留运行记录并返回失败。

这条垂线的定向验证需要准备好的 `DSH_PREFIX` 和真实 `PNPM_BIN`：`node --expose-internals --test runtime/tests/plugin-update-*.test.mjs` 通过私有 registry 驱动真实包安装与 Loader/HMR；`runtime/tests/plugin-manager-cancel-tree-confirmation/run.py --prefix <runtime> --out <evidence>` 使用真实 Token、Connection、Gateway 与操作服务，但包管理进程是受控测试程序，用于验证取消、恢复和进程组边界。

## 4. 架构护栏、生成链与 CI 分工

### 4.1 六条架构硬护栏

1. **状态单一 Owner 与语言/主题约束**：全局跨页状态一律放在 `app/lib/state/`，UI 仅通过 `ref.read(x.notifier).method()` 修改，不在 `ui/` 新造跨页状态。`appL10n` 非 `InheritedWidget`，widget 内优先用 `context.l10n`，不得在 `initState`/const 中缓存；新增主题维度须同步扩 `app/lib/app.dart` 的 `_themesFor` 缓存键。
2. **`ui/` 依赖方向棘轮**：`app/lib/ui/`（含 `app/lib/desktop/ui/`）可 import 任意目录；**UI 目录以外禁止 import `ui/` 或 `desktop/ui/`**（`app/lib/main.dart` 与 `app/lib/app.dart` 除外）。`app/test/arch/import_direction_test.dart` 维护只减不增的历史白名单，查看当前边运行 `cd app && dart run tool/import_graph.dart --edges`。
3. **生成物禁手改与按序生成链**：严禁手改 `app/lib/l10n/gen/`、`app/assets/skills/`、`sdk/plugin-kit/types/`、`sdk/plugin-kit/lib/bridge/`、`sdk/plugin-kit/lib/messages.json`、`sdk/plugin-kit/test/parity/` 及 `app/tool/make_*.py` 产物。修改输入后运行对应生成器：
   - 界面文案：`app/lib/l10n/parts/`（`*_{zh,en}.arb` 同步）→ `python3 app/tool/l10n_merge.py`（校验 `--check`）
   - 用户指南：`docs/guide/`→ `python3 app/tool/guide_sync.py`（校验 `--check`）
   - 回放查看器：`site/share/` → `python3 app/tool/make_replay_viewer.py`（校验 `--check`）
   - PUA 标识：`app/assets/brand/glyph-light.svg`、`glyph-mono.svg` 和 Android 启动器背景 → `python3 app/tool/make_brand_mark.py`（使用 `rsvg-convert`）→ Flutter 共用图形 `app/lib/launch/brand_glyph.g.dart`、Linux 图标、Host 通知、Android 启动器与状态栏、网站图标。应用内与桌面通知使用透明底原色标识，默认启动图标使用蓝绿渐变背景，Android 按系统蒙版裁切。
   - 插件 SDK（按序）：`node sdk/plugin-kit/scripts/gen-types.mjs` → `sync-bridge.mjs` → `sync-messages.mjs` → `gen-parity.mjs` → `gen-controls-parity.mjs` → `sync-skill.mjs`（`(cd sdk/plugin-kit && npm test)` 统一防过期）
4. **平台分支与运行时边界**
   - 桌面 GUI 和 TUI 通过同一 Host 接入。Android 的原生能力由平台通道提供。
   - 引擎补丁按包收在 `runtime/patches/`，由 `series` 排序，`pins.json` 记录 `targetSets` 和补丁前后摘要。`runtime/bridge/pua-bridge/cordis.patch.yml` 的 `# --- shared rows ---` 是构建切分标记，不可破坏。
   - 执行主机的独立 daemon 内联文件操作与 hunk 实现；维护 `dsh-util-file-operations` / `dsh-fs-patch` 时须同步 `dsh-exec-host` 的 `env.files`，用 `runtime/tests/exec-host-files.test.mjs` 运行真实 daemon/worker。普通远程文件工具发送共享函数源码，既有兼容版本的远端 daemon 仍按上游规则复用。
5. **协议双端对齐与危险操作**：改客户端、Bridge 或插件协议须同时检查对端与旧版本兼容；删除会话、权限、凭据等危险操作以 Host/引擎实际返回为准，失败返回稳定错误码，不静默吞掉；新增 Bridge 路由须同步 `runtime/bridge/pua-bridge/lib/index.js`（分派 + `CAPABILITIES`）、[`docs/design/bridge-contract.md`](design/bridge-contract.md) 与 `packages/dsh_client/`。
6. **真机验证边界与文档防腐烂**：
   - 手机操控、PRoot/直接启动、APK 自更新须真机验证，桌面测试与 CI 不可替代。
   - **补丁不再单建维护合同**：新增或修改 `runtime/patches/` 补丁只维护 `.diff` + `runtime/patches/pins.json` + 对应 `runtime/tests/` 回归测试（在测试顶部简注不变量）与 commit/PR 描述，不再为单个补丁新建维护文档。

### 4.2 CI 工作流分工（`.github/workflows/`）

| 分组 | 工作流 | 职责 |
|---|---|---|
| **通用 CI 与准入** | `ci.yml`、`pr-gate.yml`、`goldens.yml` | PR 按路径筛选 / `main` 全量验证（含文档卫生门禁，看 `CI OK`）、自动关闭外部 PR、手动渲染 golden |
| **Android 运行时与发布** | `runtime.yml`、`tawcroot-compat.yml`、`release-apk.yml`、`phone-delay-benchmark.yml` | rootfs 运行时构建、tawcroot 兼容检查、手动发版 APK、手机操控延迟基准 |

> 完整本地验证命令见 [`CONTRIBUTING.md`](../CONTRIBUTING.md)。

## 5. 权威活文档索引

> 本节统一登记仓库长期维护的活文档。**`docs/design/` 根目录下的全部一级设计规范均在此登记**。

### 5.1 工程、平台、运维与维护参考
- [`CONTRIBUTING.md`](../CONTRIBUTING.md) · [`docs/release.md`](release.md) · [`docs/changelog.md`](changelog.md) — 贡献与验证、发版流程、版本变更记录
- [`docs/i18n.md`](i18n.md)（[`i18n.en.md`](i18n.en.md)）— 界面文案与静态/增量国际化流程
- [`docs/maintenance/provider-quirks.md`](maintenance/provider-quirks.md) · [`docs/maintenance/runtime-invariants.md`](maintenance/runtime-invariants.md) · [`docs/maintenance/dsh022-saved-preset-migration.md`](maintenance/dsh022-saved-preset-migration.md) — 上游模型兼容怪癖、跨层运行时不变量与历史预设迁移
- [`docs/testing/device-probes.md`](testing/device-probes.md) · [`docs/phone-eval/README.md`](phone-eval/README.md) — 真机探针说明与手机操控评测基准
- [`docs/forum/deploy.md`](forum/deploy.md) · [`docs/ops/workshop-deploy.md`](ops/workshop-deploy.md) · [`services/share-worker/README.md`](../services/share-worker/README.md) · [`services/share-worker/docs/workshop-api.md`](../services/share-worker/docs/workshop-api.md) — 论坛、工坊与 Worker 运维部署

### 5.2 对外用户与生态作者指南
- [`docs/guide/README.md`](guide/README.md) — App 双语用户指南（内置教学技能真源）
- [`docs/plugins/README.md`](plugins/README.md) · [`sdk/plugin-kit/README.md`](../sdk/plugin-kit/README.md) · [`market/README.md`](../market/README.md) — 插件作者教程、SDK 手册与插件市场
- [`docs/pets/README.md`](pets/README.md) — 像素宠物包作者指南
- [`packages/dsh_client/README.md`](../packages/dsh_client/README.md) · [`packages/dsh_remote/README.md`](../packages/dsh_remote/README.md) · [`packages/dsh_tavern/README.md`](../packages/dsh_tavern/README.md) — 核心包入口

### 5.3 设计与协议规范登记表（`docs/design/` 全量登记）
- **桥接与原生插件**：
  - [`docs/design/bridge-contract.md`](design/bridge-contract.md) — Bridge `/pua/v1/*` HTTP/WS 协议契约
  - [`docs/design/multi-backend-agents.md`](design/multi-backend-agents.md) — 外部 Agent 的主机所有权、事件顺序、输入与取消、ask_dsh
  - [`docs/design/native-plugins-protocol.md`](design/native-plugins-protocol.md) — 原生插件协议 v1（清单/调用/流/媒体/文件）
  - [`docs/design/native-plugins-views.md`](design/native-plugins-views.md) — 声明式插件视图 DSL、组件与预算规格
  - [`docs/design/dsh-ui-live-cards.md`](design/dsh-ui-live-cards.md) — 模型交互卡（dsh-ui v2）：本地重算、公式、函数图、题目、表单、计时器与清单
  - [`docs/design/dsh-ui-rich-replies.md`](design/dsh-ui-rich-replies.md) — 可视化回复：流式出卡、散点/雷达/仪表/热力/堆叠图、全屏放大、HTML 小应用（dsh-app）
  - [`docs/design/plugin-seams.md`](design/plugin-seams.md) — 原生插件座位规划、Web 岛屿与插件市场集成
  - [`docs/design/plugin-config.md`](design/plugin-config.md) — 插件配置 Schema 读写与安全字段编辑
- **手机操控与跨端**：
  - [`docs/design/phone-control.md`](design/phone-control.md) — 手机操控安全门、浮层、特权背景屏与技能录放
  - [`docs/design/phone-runtime.md`](design/phone-runtime.md) — 手机操控运行时契约（含 Kotlin 单测解析的可执行 JSON 示例）
  - [`docs/design/desktop.md`](design/desktop.md) — Linux 桌面版架构、独立主机、Noise 网关配对、防火墙与宽屏界面
- **桌宠与历史设计参考**：
  - [`docs/design/whale-island.md`](design/whale-island.md) — 鲸屿 3D 盒庭与认领机制
  - [`docs/design/roleplay.md`](design/roleplay.md) — 酒馆 Roleplay 兼容、代理与界面规格
  - [`docs/design/pets.md`](design/pets.md) — 桌宠精灵包格式、动作与悬浮交互
- **语音、媒体、外观与动效**：
  - [`docs/design/voice-speech.md`](design/voice-speech.md) — 语音输入、实时通话、TTS/ASR 与流式字幕
  - [`docs/design/theme-packs.md`](design/theme-packs.md) — 主题包、字体与外观扩展规格
  - [`docs/design/libraries-fx.md`](design/libraries-fx.md) · [`docs/design/polish-guide.md`](design/polish-guide.md) — 着色器特效库与界面动效/打磨规范
- **分享、工坊、更新与统计**：
  - [`docs/design/sharing.md`](design/sharing.md) — 分享码脱敏导出与端到端加密托管链接
  - [`docs/design/workshop.md`](design/workshop.md) — 创意工坊客户端与 Worker 接口设计
  - [`docs/design/delta-update.md`](design/delta-update.md) — Android 增量更新包与自更新安装校验
  - [`docs/design/usage-metrics.md`](design/usage-metrics.md) — 匿名使用统计日账本与 Worker 上报报表
