# PUA Harness 能力接入核对

8 个 Harness 共 102 项，公共契约 13 项，合计 **115 项，❌ 未完成 14 项，✅ 完成 101 项**。第三节单独记录验证进度，不计入功能统计。

**会话管理**　Delete 按原生删除语义核算，区分软删除、移入回收站和永久删除。单纯归档或隐藏 PUA 列表项不计为删除。DSH 的 Linux 和 Android 驱动分开核算。八个内置 Harness 的新会话默认使用各自支持的最高授权档位 `Full Access`，手动指定和用户保存的默认档位优先。旧会话按原生状态恢复。标有 `↻ Reload` 的选项会重载当前空闲会话。免审批不代表解除沙箱或获得系统管理员权限。

**核对标准**　只看 PUA 是否已实现该功能。通过 ACP、App Server、SDK、CLI 或多种接口组合实现都记为“✅ 完成”。只提供操作指引、仍需用户离开 PUA 手动执行的功能记为“❌ 未完成”。同一功能中能独立使用的操作分行记录。账号权限、版本条件和真机测试情况单独说明。

## 接入原则与接口选择

**一个会话由一个运行实例负责。** 插件选择可以完整保留原生行为的主接口。独立的安装、登录、目录或只读操作可以使用其他原生接口。写同一会话时优先复用主进程，必须交接时先释放再接管，完成后恢复同一原生 ID。用户打开第二个 PUA 窗口只会新增订阅。

| Harness | 主会话接口 | 辅助接口与边界 |
|---|---|---|
| [Codex](https://developers.openai.com/codex/app-server/) | App Server | 原生 CLI 负责登录、插件等独立操作。回退、队列、目标和消息留在同一个线程。 |
| [Claude Agent](https://code.claude.com/docs/en/agent-sdk/typescript) | Agent SDK | 使用 SDK 的 Query、会话和设置接口，CLI 管理登录及原生插件。根据实际命令和 SDK 方法提供会话控制，另用 CLI 执行安装诊断。 |
| [Antigravity](https://antigravity.google/docs/ide/extensions/acp/) | 官方 ACP | 同连接发送插话，按 AIR 扩展指定分叉锚点。原生 CLI 负责插件和终端专属操作。 |
| [OpenCode](https://opencode.ai/docs/build/api) | ACP | 同一进程的鉴权 HTTP 和事件流提供管理与工作区信息。独立 CLI 负责插件操作。 |
| [DSH](https://github.com/deepseek-ai/deepseek-harness/blob/master/packages/api/session-controller/README.md) | Linux 使用 ACP，Android 内置驱动直接使用原生服务 | Linux 在启动的 DSH 进程中通过 Cordis 控制会话。两个驱动共用目标操作。 |
| [Kimi Code](https://moonshotai.github.io/kimi-code/en/reference/kimi-acp.html) | ACP | 2.11.1 的 npm 版在 ACP 子进程内复用原生目标、任务及媒体服务。改名和分叉在空闲时交接给 KAP。 |
| [Pi](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/rpc-commands.md) | 原生 RPC | 同版本 SDK 的 SessionManager 读取会话和创建分支，扩展接口注册 MCP，CLI 管理登录和插件。 |
| [ZCode](https://github.com/zai-org/ZCode/blob/main/docs/zcode-protocol.md) | ZCode ACP Server | 用原生扩展读取目标、任务和用量，按命令公告处理改名与压缩。配套 CLI 负责登录和插件。 |

Host 向各客户端只发布当前连接可执行的能力。外部 CLI 自主启动的会话仍受各自的原生占用规则约束。协议切换不会给内置 Harness 换 ID。旧的 `acp:` 标识没有迁移映射，本次采用新的标识。

## 1. 各 Harness

“插件”指 [PUA 的 Harness 适配器](../runtime/agent-host/lib/agents/harnesses/)。“插件与公共层”表示还涉及共享的 Host 契约或客户端交互。原生插件管理指各 CLI 自身的扩展系统。`/pua/` 开头的命令由 Host 插件提供。

**CLI 支持有两种含义。** 能带参数执行且能核实结果的命令可以由插件直接调用。只能在交互窗口里触发的动作，还要核实 SDK、同进程服务或原生数据是否提供等价操作。下表中的缺口对应第三节列出的版本。未把向模型发送同名文字、改写私有数据库或模拟键盘操作计作原生接入。

### Codex

| 功能 | 当前核查结论 | 未完成原因 | 实现范围 | 核对结果 |
|---|---|---|---|---|
| 与外部客户端并发写队列 | Host 对自己的写请求串行处理，提交前检查冲突，提交后按回执核对最新队列并提示后续变化。其他写入者在检查和写入之间的修改仍可能被覆盖。 | [原生队列协议](https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/app-server-protocol/src/protocol/v2/thread.rs)的更新和排序没有预期版本或共享写锁。CLI 也使用同一队列，无法要求其他写入者遵守 PUA 的锁。 | 插件与公共层 | ❌ 未完成 |
| Delete | App Server 的 `thread/delete` 删除原生线程。归档和恢复另用 `thread/archive`、`thread/unarchive`。 | — | 插件 | ✅ 完成 |
| 全权限 | `Full Access` 同时设置 `approvalPolicy=never` 和 `sandbox=danger-full-access`。Plan 保留原权限。 | — | 插件与公共层 | ✅ 完成 |
| `/btw`、Side conversation | `/btw` 和 `/side` 按原生 TUI 的流程临时分叉、写入旁路上下文边界，支持追问、审批、刷新和停止。关闭面板取消旁路工作并退订，主线程不接收旁路问答。 | — | 插件 | ✅ 完成 |
| 多账号管理 | `/pua/accounts` 可列出账号和工作区，查看当前激活项，添加、切换账号或取消登录。停用的工作区不可选。 | — | 插件 | ✅ 完成 |
| 全局记忆管理 | `/pua/memory` 可切换线程记忆，单独确认后可用 `memory/reset` 清空全局记忆。 | — | 插件 | ✅ 完成 |
| Hooks | `/pua/hooks` 可查看来源、错误、内容哈希和信任状态。改变启用或信任设置前会重新读取配置。 | — | 插件 | ✅ 完成 |
| Apps | `/pua/apps` 可分页查看应用、连接状态与工具，确认后可启停应用。连接授权由提供方处理。 | — | 插件 | ✅ 完成 |
| 实验功能 | `/pua/features` 可分页查看和切换运行时开关，确认时会告知变更影响整个 App Server。 | — | 插件 | ✅ 完成 |
| 原生插件分享 | `/pua/plugin-share` 可列出、分享、取回和删除分享，调整可见范围与分享对象。组织权限由服务器校验。 | — | 插件 | ✅ 完成 |
| 原生消息队列 | `/pua/server-queue` 支持任意排序、分段编辑、启动和删除，保留附件、提及及 UTF-8 占位范围。与 Ctrl+S 队列分开。 | — | 插件 | ✅ 完成 |
| 历史搜索 | `/pua/search` 可用游标打开尚未加载的命中回合和上下文，保留主会话滚动位置。 | — | 插件与公共层 | ✅ 完成 |
| 历史回退 | `/pua/revert` 可逐页读取更早的用户消息，按原生回合标识回退。 | — | 插件与公共层 | ✅ 完成 |
| MCP 二进制资源 | `/pua/resources` 和 `/pua/mcp-resource` 可读取原始内容，解码文本、预览图片、另存其他二进制文件。 | — | 插件与公共层 | ✅ 完成 |
| 消息中的 Mention | `/pua/mention` 可新建或复用历史引用，随消息传递原生名称和路径。 | — | 插件与公共层 | ✅ 完成 |
| 实时语音交互 | `/pua/voice` 已接通麦克风授权、双向 PCM 音频流、超时和关闭。使用时需要有实时语音权限的账号。 | — | 插件与公共层 | ✅ 完成 |
| 同一 Host 的多客户端队列同步 | 同一 Host 上的客户端共享队列变更通知。Host 串行写入，提交前重读，发现冲突时保留原队列。 | — | 插件与公共层 | ✅ 完成 |
| 已有线程恢复 | 可从控制套接字恢复 Daemon 中已有的线程，也能在遇到写入者冲突后重新连接。 | — | 插件 | ✅ 完成 |

### Claude Agent

| 功能 | 当前核查结论 | 未完成原因 | 实现范围 | 核对结果 |
|---|---|---|---|---|
| Goal 暂停、继续 | 已提供设置、替换和清除。没有可独立暂停后再继续的原生动作。 | SDK 仅上报 `active_goal`。实测 CLI 把 `/goal pause` 和 `/goal resume` 解析成新目标文本，`stop` 等同于清除。PUA 不发送这两条伪控制指令。 | 插件 | ❌ 未完成 |
| Claude 私有 MCP 全量枚举 | Claude 自行启动的私有 MCP 目前只能从工具发现关联资源。 | [Query](https://code.claude.com/docs/en/agent-sdk/typescript) 只提供服务器状态和 MCP Apps 的 `ui://` 读取。CLI 的资源工具由模型调用，SDK 的 `mcp_message` 是给 SDK 托管服务的消息通道，不能取得 CLI 私有连接的资源和模板列表。 | 插件 | ❌ 未完成 |
| Delete | 调用原生 Agent SDK 的 `deleteSession` 删除指定会话。 | — | 插件 | ✅ 完成 |
| 全权限 | Host 按需添加 `--allow-dangerously-skip-permissions`，通过 SDK 切换 `bypassPermissions`。已有进程未启用该能力时才重载。 | — | 插件与公共层 | ✅ 完成 |
| Goal 查看、设置、替换与清除 | 同一 Query 执行原生 `/goal`。按本地命令回执和 Stop Hook 事件更新目标。设置和替换会按原生规则启动模型回合。 | — | 插件 | ✅ 完成 |
| 终端专属命令 | 当前版本标记的四项均有入口。`/color`、`/reload-plugins` 走原生命令，`/focus` 切换 SDK 的 viewMode，`/doctor` 保留原生命令，`/pua/diagnostics` 独立运行 CLI 安装诊断。 | — | 插件 | ✅ 完成 |
| PUA 托管 MCP 资源与模板 | `/pua/mcp-resources` 用当前会话已授权的连接列举资源、模板和读取 URI，支持分页，撤销授权后拒绝访问。 | — | 公共层 | ✅ 完成 |
| MCP 工具关联资源浏览 | `/pua/resources` 可从已连接的工具发现并查看 `ui://` 资源源码。 | — | 插件 | ✅ 完成 |
| MCP 动态配置 | `/pua/session-mcp` 可替换会话动态服务、设置权限覆盖、查看增删和失败项，并保护保留名称与现有 SDK 服务。 | — | 插件 | ✅ 完成 |
| Thinking 配置 | `/pua/thinking-budget` 可设置思考预算上限和显示模式，也可恢复默认值。自适应模型按 SDK 规则使用预算。 | — | 插件 | ✅ 完成 |
| 动态设置 | `/pua/settings` 可更新项目的 `outputStyle` 和用户的 `effortLevel`，保存档位时保留当前会话设置。 | — | 插件 | ✅ 完成 |
| 原生事件与界面命令 | 可显示 Hook、插件安装和活动目标事件，并执行 SDK 公布的会话命令。 | — | 插件 | ✅ 完成 |

### Antigravity（AGY）

| 功能 | 当前核查结论 | 未完成原因 | 实现范围 | 核对结果 |
|---|---|---|---|---|
| Rename | 仍只提供复制改名指令，不能在 PUA 内确认原生改名。 | qh01 的 ACP 对 `session/set_title` 返回 -32601。`agy conversations` 没有 rename 子命令，带会话 ID 的 `--print /rename` 退出码为 2，提示没有会话管理器。[原生 TUI](https://antigravity.google/docs/cli/reference/) 和 Hub 界面有改名入口。 | 插件 | ❌ 未完成 |
| 成果批准、拒绝、评论 | 可打开、查看成果，原生审批请求仍可正常响应。不能主动对指定版本提交审阅决定或评论。 | [原生查看器](https://antigravity.google/docs/cli/reference/)只能交互打开，`--print /artifact` 退出码为 2。Hub 界面有私有交互数据，当前 ACP 和 CLI 未开放可关联成果、版本和审阅回执的写入操作。 | 插件与公共层 | ❌ 未完成 |
| `/btw` | 运行中插话会进入主回合，无法取得独立旁路回复。 | [原生命令](https://antigravity.google/docs/commands/btw/)只在交互回合内运行。实际 ACP 命令表没有该项，`--print /btw` 退出码为 2，明确说明单次执行没有活动回合可插入。 | 插件 | ❌ 未完成 |
| Goal 状态与控制 | 可启动目标，无法单独读取、暂停、继续、清除目标对象。 | [原生 Goal](https://antigravity.google/docs/commands/goal/)通过启动新目标或对话改变任务。ACP 只公告斜杠命令，`conversations` 没有目标管理子命令。空参数 `--print /goal` 实测运行普通回合，未返回可操作的目标对象。 | 插件 | ❌ 未完成 |
| 全权限 | 按需重载以添加或移除[原生开关](https://antigravity.google/docs/learn/permissions-and-unattended-runs/) `--dangerously-skip-permissions`，沙箱独立控制。 | — | 插件与公共层 | ✅ 完成 |
| Delete | 关闭空闲会话后，用完整会话 ID 调用 [`agy conversations clean --yes`](https://antigravity.google/docs/cli/conversations/?app=antigravity)。确认删除一条后才移除 PUA 记录。自定义数据目录无法与清理命令对齐时隐藏入口。 | — | [插件](../runtime/agent-host/lib/agents/harnesses/agy/native.js)与公共层 | ✅ 完成 |
| `/artifact` | `/artifact` 在 Host 上按原生会话 ID 读取成果列表和正文，按内容及元数据计算版本。仅展示 AGY 标记为 `userFacing` 的成果，不把工作目录里的所有图片当成成果。 | — | 插件 | ✅ 完成 |
| `/browser` | PUA 可发现并执行 AGY 公布的 `/browser` 命令，保留用户输入的参数。 | — | 插件 | ✅ 完成 |
| `/goal` 命令 | PUA 可发现并执行 AGY 公布的原生 `/goal` 命令。 | — | 插件 | ✅ 完成 |
| 指定历史消息分叉 | 通过 AIR 的 `_meta.jetbrains.air.fork` 传入原生 `step-*` 消息 ID。子会话只保留选中回合及之前的内容。缺失消息 ID 时会提示无法定位。 | — | 插件 | ✅ 完成 |
| AGY 专属元数据 | `/pua/session-info` 按实际返回值显示 `tier`、`autoReview` 和 `turnUsage`，保留原生系统提示设置。 | — | 插件 | ✅ 完成 |
| 运行中插话 | 通过并发 `session/prompt` 在同一回合插话。所有请求结束后才关闭该回合。 | — | 插件 | ✅ 完成 |

### OpenCode

| 功能 | 当前核查结论 | 未完成原因 | 实现范围 | 核对结果 |
|---|---|---|---|---|
| 全权限 | 按 [`--auto` 的行为](https://github.com/anomalyco/opencode/blob/v1.19.6/packages/opencode/src/cli/cmd/run.ts#L792-L802)在当前会话自动选择原生单次放行。保留明确拒绝规则，不写永久授权。 | — | 插件与公共层 | ✅ 完成 |
| Delete | 已加载会话通过 `DELETE /session/{id}` 删除并检查返回值。未加载会话调用 `opencode session delete <id>`，核对原生回执中的 ID。 | — | [插件](../runtime/agent-host/lib/agents/harnesses/opencode/session.js) | ✅ 完成 |
| 原生插件管理 | 可用官方 CLI 安装、更新 npm 和本地 `file://` 插件，通过全局配置接口列举及移除。移除时保留源码、其他设置和注释。 | — | 插件 | ✅ 完成 |
| 登录 | `/pua/provider-login` 根据提供方的原生表单处理条件输入、OAuth 授权和回调。 | — | 插件 | ✅ 完成 |
| 私有重试状态 | 按会话接收 `session.status`，展示重试次数、原因和下次重试时间。 | — | 插件 | ✅ 完成 |
| 私有压缩摘要 | 合并 `message.updated` 和对应文本片段，展示压缩开始、结束、失败和摘要。 | — | 插件 | ✅ 完成 |
| 改名、归档、恢复 | 通过同一进程的 HTTP 接口改名、归档或恢复会话，并校验写入回执。 | — | 插件 | ✅ 完成 |
| 指定回复分叉 | 分叉保留选中回复及之前的消息。支持从末尾分叉，找不到指定回复时会报错。 | — | 插件 | ✅ 完成 |
| 工作区与子会话 | `/pua/work` 查看当前会话的任务、子会话和文件变更。 | — | 插件 | ✅ 完成 |
| 撤销与恢复 | `/pua/session` 可按消息 ID 撤销并恢复。ACP 仍会回放完整历史，面板显示实际撤销位置。 | — | 插件 | ✅ 完成 |
| 分享和取消分享 | `/pua/session` 按服务配置提供分享与取消分享。操作前检查会话版本、请求确认，操作后核对分享链接。 | — | 插件 | ✅ 完成 |

### DSH

| 功能 | 当前核查结论 | 未完成原因 | 实现范围 | 核对结果 |
|---|---|---|---|---|
| Linux 音频输入 | 可以上传文件，但不能将音频直接作为给模型的音频内容块。 | 0.3.0-rc.4 的 ACP 拒绝 audio，原生 User 内容定义支持文本、图片和文件，附件服务只创建文件句柄。没有原生音频输入类型。 | 插件 | ❌ 未完成 |
| Delete（Linux） | 0.3.0-rc.4 的 ACP 和会话控制器均未提供删除动作。PUA 不提供仅隐藏条目的替代操作。 | [SQLite 存储](https://github.com/deepseek-ai/deepseek-harness/blob/master/packages/session/session-persistence-sqlite/README.md)的分叉共享历史段，[JSONL 存储](https://github.com/deepseek-ai/deepseek-harness/blob/master/packages/session/session-persistence-jsonl/README.md)也没有原生删除接口。 | 插件 | ❌ 未完成 |
| 全权限 | Linux 与内置驱动均使用[原生权限预设](https://github.com/deepseek-ai/deepseek-harness/blob/master/packages/client/ui-permission-presets/README.md) `danger-full-access`，核对原生回执。 | — | 插件与公共层 | ✅ 完成 |
| Delete（Android 内置） | 内置驱动通过安全删除服务核对活动任务、关联会话及写入占用。必要的引擎补丁缺失时拒绝删除。Android 连接 Linux 时按 Linux Host 的能力执行。 | — | [内置驱动](../runtime/bridge/pua-bridge/lib/session-deletion.js) | ✅ 完成 |
| 内嵌文件资源 | Linux 通过同进程附件服务登记内容，再交给原生 followup 或 steer。Android 内置驱动上传文件并传递原生 receiptId。 | — | 插件与内置驱动 | ✅ 完成 |
| Linux 改名 | 通过同进程的 `sessionTitle.rename` 修改原生会话标题，重新打开后可读取新标题。 | — | 插件 | ✅ 完成 |
| Linux 分叉 | 用 `sessionQuery` 定位事件，调用 `data.fork` 和 `agents.createFromData` 创建可重新打开的原生分支。 | — | 插件 | ✅ 完成 |
| Linux 运行中插话 | 调用活动 Agent 的 `steer`，保留请求 ID，第二条指令进入当前回合。 | — | 插件 | ✅ 完成 |
| Android 内置驱动 | 内置驱动已接入原生会话、改名、分叉和目标操作，与 Linux 共用目标控制逻辑。 | — | 内置驱动 | ✅ 完成 |
| 目标生命周期 | 可读取、设置、编辑、暂停、继续和清除目标。修改时校验目标 ID 和版本。 | — | 插件与内置驱动 | ✅ 完成 |
| Linux 历史恢复 | 读取活动会话的原生事件快照，恢复用户消息、工具和目标事件。 | — | 插件 | ✅ 完成 |

### Kimi Code

| 功能 | 当前核查结论 | 未完成原因 | 实现范围 | 核对结果 |
|---|---|---|---|---|
| Delete | ACP 公布 `sessionCapabilities.delete` 时直接按 ID 调用 `session/delete`，无需恢复对话。与通过 KAP 改名的版本条件独立。 | — | 插件与公共层 | ✅ 完成 |
| 全权限 | 使用 [`Auto`](https://moonshotai.github.io/kimi-code/en/reference/kimi-acp) 自动处理敏感操作，保留明确拒绝规则。`YOLO` 仍是独立选项。 | — | 插件与公共层 | ✅ 完成 |
| Goal 继续执行 | 在持有该会话的进程内恢复目标。接收后续回合的启动、结束、取消和状态变化，不在控制返回时关闭进程。 | — | 插件 | ✅ 完成 |
| 停止后台任务 | `/pua/background` 可按原生代理和任务 ID 读取最近输出、停止运行中的后台任务并回读最终状态。 | — | 插件 | ✅ 完成 |
| 音频输入 | 当前模型声明 `audio_in` 时，通过原生媒体存储传入 `audio_url`。更换模型后按模型能力判断，提交时再次核对。 | — | 插件 | ✅ 完成 |
| Goal 设置、修改、暂停与取消 | 使用持有目标的原生服务设置、修改、暂停、取消及回读目标，支持设置 token 预算。 | — | 插件 | ✅ 完成 |
| 后台任务查看与通知 | `/pua/background` 按会话和子代理读取任务 ID、状态及最近输出，接收任务起止通知。 | — | 插件 | ✅ 完成 |
| 原生插件管理 | 通过 CLI 的本机插件服务列出市场和插件，可安装、停用、启用及卸载插件。 | — | 插件 | ✅ 完成 |
| 运行中插话 | 在 Kimi 公布 `steering.supported` 时，使用原生插话操作向当前回合发送指令。 | — | 插件 | ✅ 完成 |
| 改名和指定回合分叉 | 可修改原生标题，按当前回合标识或已保存的提示 ID 定位分叉点。子会话保留所选历史，原会话可继续对话。 | — | 插件 | ✅ 完成 |
| 会话交接 | 会话空闲且没有运行中任务时，先释放 ACP 会话，再启动临时服务。服务退出后恢复同一个会话。 | — | 插件 | ✅ 完成 |

### Pi

| 功能 | 当前核查结论 | 未完成原因 | 实现范围 | 核对结果 |
|---|---|---|---|---|
| 音频输入 | Pi 仅能接收文本和图片。 | [RPC prompt](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/rpc-commands.md) 没有音频输入。1.10.0 的 pi-ai SDK UserMessage 也只有字符串或 TextContent、ImageContent 数组。 | 插件 | ❌ 未完成 |
| 内嵌资源 | 图片可以直接发送，其他文件不能作为原生文件块附加。 | RPC、SDK 的用户消息类型都没有通用文件块。路径文本和让模型调用工具读文件无法保留同样的输入语义。 | 插件 | ❌ 未完成 |
| 自定义扩展界面 `custom()` | 任意扩展绘制的 TUI 布局无法从 RPC 获取。 | [扩展 RPC 契约](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/rpc-extension-ui.md)中 `custom()` 返回 undefined。组件工厂依赖 Pi 自己的终端、主题与按键对象，没有序列化布局或交互回执。 | 插件与公共层 | ❌ 未完成 |
| 全权限 | 以唯一选中项显示原生进程权限。没有其他权限档位可切换，扩展仍能要求审批。 | — | 插件与公共层 | ✅ 完成 |
| Delete | 用 SDK 定位并核对原生会话 ID，优先将会话文件移到回收站，移入失败时直接删除文件。 | — | [插件](../runtime/agent-host/lib/agents/harnesses/pi/catalog.js) | ✅ 完成 |
| 扩展文本组件与状态 | 显示 `setWidget` 和 `setStatus` 文本，按键更新或移除，另可查看标题及编辑器文本提示。不会覆盖正在编辑的草稿。 | — | 插件 | ✅ 完成 |
| MCP | 通过扩展接口 `registerMcpServer` 注册 Host 授权的 stdio 服务。配置经专用管道传入，未写入用户目录。 | — | 插件 | ✅ 完成 |
| `pua_mcp` | 模型可发现并调用 `pua_mcp` 工具，执行结果随下一次请求返回模型。 | — | 插件 | ✅ 完成 |
| 独立 Thinking 流 | 直接处理 Pi RPC 的 `thinking_delta`，历史回放保留推理内容。 | — | 插件 | ✅ 完成 |
| 原生会话目录与分支 | SDK 支持列表、预览、定位及分叉，RPC 支持改名。恢复会话时只回放活动分支。 | — | 插件 | ✅ 完成 |
| 插话与后续消息 | `steer` 在当前回合插话，`followUp` 在下一回合执行。 | — | 插件 | ✅ 完成 |
| 会话控制面板 | `/pua/session` 可查看统计信息，设置插话、后续消息模式和自动压缩，并导出 HTML。 | — | 插件 | ✅ 完成 |
| 扩展对话框与通知 | 已接入扩展发出的选择、确认、输入、编辑和通知请求。 | — | 插件 | ✅ 完成 |

### ZCode

| 功能 | 当前核查结论 | 未完成原因 | 实现范围 | 核对结果 |
|---|---|---|---|---|
| Goal 预算写入 | 可查看目标自带的预算和用量。用户不能随 set 或 replace 设置预算。 | ACP 0.118.3 不转发 tokenBudget，实测传入 50 后仍显示 none。配套 CLI、原生 V1 和 V4 的目标处理器都没有传入预算。底层存储虽有该字段，当前发行包没有对应的外部操作。 | 插件 | ❌ 未完成 |
| 独立 Host 之间的状态同步 | 跨设备可连接同一个会话所有者。两个各自运行 CLI 的独立 Host 没有同一会话的双向写入同步。 | [原生协议](https://github.com/zai-org/ZCode/blob/main/docs/zcode-protocol.md)规定远控仅连接已有 CLI，单个 CLI 持有权威投影。没有跨独立运行实例的复制、合并或冲突解决操作。按会话名称或本地 ID 合并会混淆不同主机的数据。 | 插件与公共层 | ❌ 未完成 |
| Delete | npm 版 `zcode-acp-server` 0.118.3 在当前 Node 进程内解析原生 ID，通过 [V4 `deleteSession`](https://github.com/zai-org/ZCode/blob/main/docs/zcode-protocol.md) 软删除会话并同步桌面索引。未加载的会话通过原生目录核对 ID 和工作区，无需恢复对话。后台任务未结束时拒绝删除。指定 Bun、强制编译或转发给其他引擎时不启用该路径。 | — | [插件](../runtime/agent-host/lib/agents/harnesses/zcode/delete-service.js)与公共层 | ✅ 完成 |
| 全权限 | 使用原生 `YOLO` 跳过工具权限提示，其他执行策略仍由 ZCode 控制。 | — | 插件与公共层 | ✅ 完成 |
| Goal 控制及用量读取 | 按实际返回的 `snapshot.session.target` 读取目标 ID、状态、用量和预算。支持查看、设置、替换、暂停、继续与清除。 | — | 插件 | ✅ 完成 |
| Goal 外部变更同步 | 打开会话、回合结束或定时刷新时读取最新目标，去重并丢弃过期结果。外部修改在下一次回读时显示。 | — | 插件 | ✅ 完成 |
| 编辑历史消息及重试 | `/pua/revise` 已接入原生编辑和重试。服务需提供 `rewind`、回合状态与会话加载能力。当前独立 CLI 包不会显示该入口。 | — | 插件 | ✅ 完成 |
| 独立账号用量页面 | 可在会话外通过 Host 用量入口查询 `account/usage_stats`，保留各组时间窗口、剩余比例和重置时间。 | — | 插件 | ✅ 完成 |
| 登录退出管理 | 通过配套 CLI 提供无浏览器 OAuth 登录和退出。 | — | 插件 | ✅ 完成 |
| 原生插件管理 | 通过配套 CLI 列出、安装、卸载、启停、更新及校验插件，管理插件市场。 | — | 插件 | ✅ 完成 |
| 私有压缩状态 | 已接收原生 `compaction_update` 事件，通过公共事件流展示压缩状态。 | — | 插件 | ✅ 完成 |
| 同一 Host 的跨设备状态同步 | 连接同一 Host 的设备共享目标与任务事件。外部变更在服务回读后同步。 | — | 插件与公共层 | ✅ 完成 |
| 会话改名 | 服务公布 `rename` 时可修改标题。会话 ID、标题与结束回执均匹配才报告成功。 | — | 插件 | ✅ 完成 |
| 主动压缩 | 服务公布压缩命令时调用 `session/compact`，锁超时或执行失败时报告具体错误。 | — | 插件 | ✅ 完成 |

## 2. 公共契约

| 公共能力 | 当前核查结论 | 优先级 | 核对结果 |
|---|---|---|---|
| ACP 认证状态 | 接收 `auth/status`、`auth/status_update` 并在共享连接上广播，支持通过 `/pua/session-details` 查看。 | 高 | ✅ 完成 |
| ACP 统一退出 | 服务声明支持退出时提供操作，确认会话空闲并收到用户确认后执行，校验原生回执。 | 高 | ✅ 完成 |
| 会话创建前配置 | `/pua/session-options` 可按原生选项在同一工作区新建会话。显式选择的权限优先于新会话默认档位，其他选项只提交改动的值。 | 高 | ✅ 完成 |
| 请求级取消 | 双向 `$/cancel_request` 按请求 ID 清理待决审批和表单，其他请求保持不变。 | 高 | ✅ 完成 |
| 跨客户端状态同步 | 同一 Host 上的客户端共享会话事件、队列和任务状态。外部修改在收到通知或重新读取后显示。 | 高 | ✅ 完成 |
| 历史消息定位 | Host 分页读取尚未加载的历史，搜索结果可以直接打开命中回合。 | 高 | ✅ 完成 |
| ACP 元数据 | 保留标题、更新时间、用量、容量、费用和币种，插件负责解释专属字段。 | 中 | ✅ 完成 |
| 二进制资源 | 公共面板支持图片和文件。`/pua/tool-media` 可浏览内嵌数据，只有 URL 或文件 ID 时显示引用。 | 中 | ✅ 完成 |
| ACP 文件委托 | 执行 Host 逐次确认 `fs/read_text_file` 和 `fs/write_text_file`。支持按行读取和取消请求。 | 中 | ✅ 完成 |
| ACP 终端委托 | 支持创建、输出、等待、终止和释放终端。终端归属当前会话，会话结束时回收。 | 中 | ✅ 完成 |
| 实时媒体 | 已实现语音握手、双向音频帧、设备授权、取消和断开清理。 | 低 | ✅ 完成 |
| 协议与身份解耦 | 主协议、辅助接口及启动参数由插件选择。Linux、Android 和各客户端使用相同的插件 ID。 | — | ✅ 完成 |
| 并发恢复与写入 | 同一原生会话的不同标识指向同一运行实例。普通恢复复用打开操作，改模式和重载按顺序执行，失败释放容量。 | — | ✅ 完成 |

### 14 项缺口的边界

- **会话管理，1 项**。Linux DSH 缺少原生删除接口。
- **仅有交互入口或私有实现，5 项**。AGY 改名、成果审阅写入、旁路问答和 Pi 自绘界面依赖原生界面。Claude 私有 MCP 的完整资源发现依赖 CLI 内部工具。这些版本没有把对应的独立控制交给外部会话客户端。
- **没有对应的原生动作或输入类型，5 项**。Claude 没有独立的目标暂停和恢复，AGY 没有可单独操作的完整目标状态，DSH 和 Pi 没有原生音频输入，Pi 没有通用文件块。
- **协议或存储语义不支持，3 项**。Codex 没有跨独立写入者的原子版本检查，ZCode 的外部目标操作没有预算参数，也没有独立 Host 双向复制功能。修改上游运行时、重写私有数据或新增一套独立同步机制会改变原生行为。

### 原生接口交叉核对

| 范围 | 核对依据与可重复观察 |
|---|---|
| Codex | [TUI 原生分叉流程](https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/tui/src/app_server_session.rs)和[旁路上下文](https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/context-fragments/src/side_conversation.rs)说明它由多个请求组成。[实际 App Server 测试](../runtime/tests/session-controls-live.test.mjs)确认能读取上文，连续两次问答均未写回主对话。[队列并发测试](../runtime/tests/native-operations.test.mjs)分开验证提交前冲突与提交后变化。 |
| Claude | [真实 Query 测试](../runtime/tests/session-controls-live.test.mjs)验证本地命令回执、原生目标替换和清除。设置目标后刻意让本地模型请求失败，仍能从同一会话读回目标。另核对 `claude mcp --help`、SDK 类型和控制通道。用 [Host MCP 测试](../runtime/tests/agent-mcp-access.test.mjs)验证授权、跨页列表、模板和资源读取。 |
| AGY | qh01 上的 1.6.6 用临时会话核对了 ACP、`conversations`、`server`、`--conversation … --print`，并检查了 [Hub](https://antigravity.google/docs/cli/hub/) 界面和 [Python SDK 0.1.24](https://antigravity.google/docs/sdk/sessions/)。SDK 可保存恢复自身会话，没有提供对活动 CLI 会话执行上述四项控制的接口。实机核实两份带公开标记的成果，[回归测试](../runtime/tests/agent-command-registry.test.mjs)排除了隐藏项、缺件和符号链接。 |
| DSH、Pi | 对照安装包中的 `@deepseek-ai/dsh-llm` 用户消息、附件及会话服务和 [Pi 用户消息类型](https://github.com/earendil-works/pi/blob/main/packages/ai/src/types.ts)。Pi 的真实扩展测试发出列表更新和状态撤销，另有 [Dart 回归](../packages/dsh_client/test/agent_transcript_test.dart)验证撤销状态后目标仍更新在正确行。 |
| Kimi | [进程内服务绑定](../runtime/agent-host/lib/agents/harnesses/kimi/services.js)仅适用于 npm 版 2.11.1 和支持 Node 加载钩子的运行环境。该版本未直接导出服务，加载时只在专用子进程内接入，不改写用户的安装目录。升级 CLI 时需重跑 [Kimi 真实进程测试](../runtime/tests/transport-live.test.mjs)。 |
| ZCode | 核实 zcode-acp-server 0.118.3 和 zcode-app-cli 4.2.1-55，并对照原生 [CLI](https://github.com/zai-org/ZCode/blob/main/apps/zcode-cli/packages/cli/src/command-center/handlers/goal.ts)、[V1](https://github.com/zai-org/ZCode/blob/main/apps/zcode-cli/packages/bootstrap/src/zcode-protocol/server-operations.ts)、[V4](https://github.com/zai-org/ZCode/blob/main/apps/zcode-cli/packages/bootstrap/src/zcode-protocol-v4/commands/handlers/goal-compact.ts)及[内部会话服务](https://github.com/zai-org/ZCode/blob/main/apps/zcode-cli/packages/bootstrap/src/app/session-facade.ts)。设置预算需要原生入口传入该参数，单改本地显示或写数据库无法建立原生控制语义。 |

## 3. 验证与复查

AGY 已在本机和 qh01 使用测试会话验证删除，OpenCode 已在隔离目录验证原生 CLI 删除。ZCode 的未加载会话删除通过协议模拟测试，未对真实账号执行删除。

本节只记录检查是否做完。例如，双向音频已经实现，真实账号和 Android 真机通话仍需另行验证。

| 检查项目 | 当前核查结论 | 核对结果 |
|---|---|---|
| 全权限 | Linux 上用八个内置 Harness 的空会话核对默认选择，七个可切换的 Harness 均完成降权与恢复。Android 内置驱动只做接口测试。 | ✅ 完成 |
| ACP 实际握手 | AGY、OpenCode、Kimi、ZCode、DSH 共 5 个插件的初始化声明均与基线一致。Pi 另跑原生 RPC 集成测试。 | ✅ 完成 |
| ACP 协议基线 | 48 个协议名称比对一致。 | ✅ 完成 |
| Codex 协议基线 | 本机 Codex 0.180.0 导出的 314 个协议名称比对一致。 | ✅ 完成 |
| Claude SDK 基线 | Claude SDK 0.3.346 的 70 个名称比对一致。 | ✅ 完成 |
| 相关回归测试 | Host 与 TUI 的 76 项行为检查和 Flutter 的 3 项交互检查均通过。 | ✅ 完成 |

| 检查级别 | 当前核查结论 | 核对结果 |
|---|---|---|
| 客户端入口 | 已检查 TUI 和 Flutter 的桌面、手机两档宽度。Android 真机启动、重连及目标恢复尚未实测。 | ❌ 未完成 |
| 端到端验证 | 尚未验证真实分享、付费语音通话、真实账号切换，以及能提供编辑和重试能力的 ZCode 桌面服务。 | ❌ 未完成 |
| 原生发现 | 核对了真实握手、Codex 导出、ACP Schema 和 Claude SDK 类型定义。 | ✅ 完成 |
| 插件接入 | 核对了内置插件的注册、原生操作、协议调用和响应处理。 | ✅ 完成 |
| Host 契约 | `--behavior` 覆盖委托、状态、历史和表单交互。 | ✅ 完成 |

[能力门禁](../runtime/lib/check-native-coverage.mjs)的执行条件见[插件文档](../docs/plugins/pua.md#核对原生能力变化)。只运行离线基线检查不会执行真实握手或行为测试。接口名称一致也不能证明账号权限、实时回调和恢复流程均可用。

- 原生范围包括 Codex 0.180.0、Claude SDK 0.3.346、qh01 上的 AGY 1.6.6、OpenCode 1.19.6、Kimi Code 2.11.1、Pi 1.10.0、DSH 0.3.0-rc.4 和 zcode-acp-server 0.118.3。Codex 本机探测使用 0.180.0，默认安装清单为 0.177.4。安装版本、动作及握手列表见[插件基线](../runtime/tests/fixtures/native-coverage/harnesses.json)。
- [面板与写入](../runtime/tests/native-operations.test.mjs)、[委托与请求取消](../runtime/tests/acp-protocol.test.mjs)、[服务和事件](../runtime/tests/native-adapters.test.mjs)、[媒体与任务](../runtime/tests/native-media.test.mjs)、[Flutter 两档宽度](../app/test/agents/interaction_panel_test.dart)分别验证不同层。
- [原生接入测试](../runtime/tests/transport-live.test.mjs)覆盖 Kimi 交接、改名、分叉和目标状态，OpenCode 改名、归档、恢复、删除和会话面板。[Pi RPC](../runtime/tests/pi-rpc.test.mjs)覆盖工具调用、统计面板和恢复。[DSH 与 AGY](../runtime/tests/harness-driver.test.mjs)覆盖真实 DSH 服务、模拟重叠请求与分叉锚点。Kimi、DSH 和 Pi 的模型响应来自本地测试服务，运行的是实际 CLI。Kimi 测试校验了音频载荷、后台输出、停止回执和恢复后启动的回合。DSH 测试校验了文件投递和取消，另用 [Android 内置驱动测试](../runtime/tests/mobile-dsh-backend.test.mjs)在 Linux 上验证文件上传。OpenCode 的撤销与恢复另用临时原生会话实测，未实际发布分享。
- qh01 上已登录的 AGY 实测公布 `/browser` 和 `/goal`，并验证了插话和分叉。ZCode 在隔离环境中实测改名、获取授权链接及目标的查看、设置、暂停、恢复、替换和清除。OpenCode 分享及取消分享使用模拟服务验证，未发布真实会话。
- Codex 和 Claude 面板另有原生操作测试。Codex 语音使用模拟音频验证双向传输，真实服务在缺少 API Key 时返回鉴权错误。Pi 的 `pua_mcp` 测试使用本地测试工具，验证了工具发现、调用及模型收到结果的全过程。
- 全量 Node 测试通过 3,868 项，跳过 Windows 和可选性能基准 2 项。包含真实 Codex Daemon、tmux 和 TUI 图片测试。Dart 客户端通过 1,123 项，跳过 32 项。插件 SDK 通过 135 项，跳过 12 项。DSH 补丁测试运行 33 项，跳过 1 项。
- 本轮 Flutter 和 Dart 静态分析通过。最近一次完整 Flutter 分组覆盖 1,306 个测试文件，修复并复测两项标识变更相关用例后，累计通过 14,940 项，跳过 493 项。另有 4 项截图基准失败，修改前的 `592553577` 有相同文件和相同差异像素数。未改基准图。未运行 Android 真机。
- 真机复查时应从 Android 打开内置 DSH 并重连，核对任务和历史。用支持实时接口的账号确认麦克风授权、播放、进入后台及断线回收。Linux 语音使用本机 PipeWire 的 `pw-cat`。
- 上游更新后重新探测。没有原生操作时不注入提示词、不代写原生状态、不另开普通会话冒充该能力。
