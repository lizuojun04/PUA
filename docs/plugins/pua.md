# PUA 的 Host 与客户端插件

在运行 Harness 的机器安装 Host 插件，在阅读会话的设备安装客户端插件。连接远端 Host 时，两边可以各自更新。本文的 `plugin.json` 使用 PUA 本地插件格式，与创意工坊的组件包分开管理。

## 用两个示例走通流程

在仓库根目录执行以下命令。目标目录应当尚未安装同名示例。

```sh
mkdir -p ~/.pua/agents/plugins ~/.pua/plugins
cp -R examples/pua-plugins/local-count ~/.pua/agents/plugins/
cp -R examples/pua-plugins/metrics ~/.pua/plugins/
pua plugins list
pua plugins reload
```

`list` 读取磁盘清单，不执行外部适配器。已安装且正在运行的 Host 收到 `reload` 后，等任务结束、客户端断开再重启。Host 尚未启动时用 `pua server start`。在目标主机运行这些命令。

重新连接后，选择 [Local Count](../../examples/pua-plugins/local-count/adapter.mjs) 新建会话，发送“你好”。这个示例只在本机计数，不调用模型，也不保存历史。它输出的 `metrics` 代码块经 [Metrics](../../examples/pua-plugins/metrics/plugin.json) 渲染为表格，包含 6 个 UTF-8 字节和 2 个 Unicode 码点。停用 Markdown 扩展后可查看原始代码块。

- TUI 在 Settings → Local plugins 刷新、切换主题或分别开关 Markdown 和图标。也可以用 `/theme` 选主题。
- Linux GUI 和 Android 在设置 → 外观 → 本地客户端插件导入 `plugin.json`、刷新、选择主题及图标、切换 Markdown。Android 将清单保存到应用私有目录。界面只移除经它导入且内容未变的清单。
- 手工安装的插件可移出对应的 `plugins` 目录，或给文件夹名加上点号。Host 插件需要重载 Host，客户端插件只需在对应客户端刷新。

## 共同格式

每个插件占一个目录，包含常规文件 `plugin.json`。必填项为 `apiVersion: 1`、非空显示名称 `name`、符合 `^[a-z][a-z0-9_-]*$` 的 `id`。同一目录内多个包声明同一 ID 时全部跳过。客户端保留 `terminal`、`tide`、`night`、`plain`。不要用软链接代替插件目录或清单。

`capabilities` 列出包实际提供的字段，省略时从清单推导。`harness`、`provider`、`panels` 面向 Host，`theme`、`icons`、`markdown` 面向客户端，`directory` 仅供随应用发布的目录使用。显式声明必须与字段一致。`dependencies` 为同一加载目录内的插件 ID 数组，默认空数组。加载器先解析依赖，再按顺序注册。缺失、循环、重复 ID 或版本不符会使相关插件跳过。客户端的资源只在本机解析，界面开关独立于安装依赖。

## Host 插件

**只安装可信来源的 Host 插件。** 启动命令使用 Host 用户的权限，`adapter.mjs` 在 Host 进程内执行，没有沙箱。安装位置为 Host 数据目录下的 `plugins/`，默认是 `~/.pua/agents/plugins/`。不要把模型输出、其他用户上传的文件或项目检出的内容自动放到该目录。客户端导入仅处理展示字段。

内置 Harness 直接使用插件 ID，外部插件使用 `plugin:<id>`，用户手工配置的 ACP 程序使用 `custom-<UUID>`。切换主协议时保持身份不变，客户端从能力声明获取可用操作。

遵循 ACP 的 CLI 可以只提供清单。例如下面的包注册为 `plugin:lab`，需要在目标主机安装 `lab-agent`。

```json
{
  "apiVersion": 1,
  "id": "lab",
  "name": "Lab",
  "harness": {
    "acp": { "command": "lab-agent", "args": ["acp"], "versionArgs": ["--version"] }
  }
}
```

可选的 `harness.install` 接受 `{"kind":"npm-global","packages":[{"name":"lab-agent","version":"1.2.3"}]}`。首次安装默认使用各包的 npm `latest` 标签。清单中的版本号用于「安装已验证版本」，请填写一起验证过的确切版本。指定版本安装只切换第一个主包，辅助包保留已安装版本，首次安装使用清单值。用 `defaultModes` 声明模式列表，`loginHint` 给出登录提示。

自有协议使用 `harness.entry` 指定 `adapter.mjs`，注册为 `plugin:<id>`。导出 `create({id, name, root})`，返回包含原样的 `id`、`descriptor.label`、`detect` 和 `open` 的适配器。示例演示了订阅、提交和销毁。可导出 `policy` 提供命令、用量等能力，或导出 `auth` 处理认证。ACP 包也可加入口文件提供钩子，仍由 Host 创建 ACP 连接。参见[双端契约测试](../../runtime/tests/pua-plugins.test.mjs)。

### Harness 原生能力

支持最高权限预设的适配器可以声明 `policy.fullAccess`。例如 `{ id: 'auto', description: 'Approve requests. Deny rules still apply.' }` 将此插件的原生 `auto` 投影为唯一的 `full-access`，新建时默认选中，显式指定的模式和 Host 保存的用户偏好优先。仅当会话确实提供该模式时才调用 `modes.set` 并读取 `modes.current()` 核对。未声明的插件保持原行为。

如需启动参数，由插件的 `launch(args, full)` 返回本次启动的参数。仅启动时能开关的权限使用 `process: true` 和 `active(args)` 判定真实状态。支持进程内降权的适配器以 `id` 是否在原生列表里决定是否需要重载。原生工具始终按进程权限工作的适配器可用 `fixed: true` 标明固定状态。不要将固定状态用于模拟原生拒绝的权限。

`open` 返回的会话通过 `capabilities` 声明实际可执行的操作。Host 不会推测权限模式、补写系统提示词或用历史重放模拟分支。审批的 `options` 要提供原生选项 ID、类型和标签，同类选项可以有多个。模式切换失败需要向调用方返回错误。会话级变更不应覆盖其他会话的默认设置。

- `fork.fork(anchor, title)` 从指定回复创建分支，`forkSession(title)` 从会话末尾创建分支。只支持后者的客户端入口位于会话菜单。归档与删除分别使用独立方法。
- `catalog.actions()` 可发布冷会话能执行的原生操作。会话内的能力和目录方法共同决定会话列表的 `actions`。
- `policy.nativePlugins` 用 `prefix` 和 `verbs` 将插件管理动作映射到当前 CLI。比如 `{prefix: ['plugin'], verbs: {list: ['list'], install: ['add', '{target}'], 'marketplace-list': ['marketplace', 'list']}}`。Host 只向客户端发布动作 ID 和是否需要输入目标，将用户填写的目标作为单个参数传入，原样保留 CLI 对标识格式和安装来源的要求。此接口管理 Harness 自己的插件，PUA 插件仍按本文的插件目录加载。
- 需要临时本机服务时，适配器可由 `policy.nativePlugins.service({action, target})` 返回 `{args, env, receive}`。Host 启动 CLI，逐行调用 `receive(line, signal)`，取得结果、异常退出或超时后回收进程。适配器负责识别服务地址、鉴权和原生请求，客户端只接收动作结果。
- ACP 使用初始化响应和会话事件声明模式、附件类型、额外目录与会话管理能力。只有协议实际提供的命令和显式安装的扩展会进入命令注册表。参见[协议回归测试](../../runtime/tests/native-fidelity.test.mjs)。

### 新增会话能力

遵守开闭原则。先在对应 Harness 插件内复用已有操作、事件和界面。只有多个插件都可能需要、现有契约无法表达的基础能力才进入公共层。客户端按能力展示，私有协议及 RPC 留在 Host。

- `policy.panels(native, { history, older, idle, refresh, submit })` 同步返回当前会话的面板命令。驱动把可执行对象放在 `session.capabilities.native`，只传给 Host 插件。`history()` 返回最近一次根重置后的主会话事件，`idle()` 可核对当前是否允许操作，`refresh()` 重新发现命令。面板的 `open` 和 `action` 可异步请求上游，状态、原生 ID 和方法保留在 Host。参考 [Codex](../../runtime/agent-host/lib/agents/harnesses/codex/panels.js) 和 [Claude](../../runtime/agent-host/lib/agents/harnesses/claude/operations.js)。
- `older.available()` 表示可读取更早的事件。`older.read(0)` 从第一批历史页开始，后续传回上一页的 `next`。历史被替换时需重新打开。只有用户明确发送原生输入时才能调用 `submit`，不得补发历史。
- 使用 `/pua/操作名` 标记 Host 面板命令。原生同名命令优先。`/pua:命令名` 用于选择客户端命令。面板可请求确认，破坏性操作由 Host 重新核对原生对象和状态。
- `policy.events` 可以为事件提供标签，也可用同步函数将原生数据转换成一个公共事件。映射保留子代理归属。解释失败时返回警告。
- 内置适配器可用 `policy.createBackend({module, id})` 提供自己的运行时。例如 [Pi](../../runtime/agent-host/lib/agents/harnesses/pi/rpc.js) 用 RPC 处理活动会话，配套 SDK 负责目录、预览和创建分支。身份、历史与分支关系取自原生会话。
- `policy.acpExtension(module)` 每个会话创建一次。`prepareSession`、`sessionLaunch` 可在启动时接入同一进程的服务。更新钩子 `update({ method, params, sessionId })` 可提供 `childId`、替换后的 `update`、附加 `events` 或通过 `consume` 接管更新。外部回合状态使用 `running` 和 `usage`。`dispose()` 释放订阅和定时器。明确不转交 MCP 的桥接器可声明 `mcp: false`。
- `capabilities({ init, state, sessionId, request, emit, readPage, reload, running, commands, service, whileIdle, releaseFor })` 按握手和原生命令列表选择操作。`service` 访问同一进程的扩展接口。`whileIdle` 为同一会话独占执行空闲操作。参考 [ZCode](../../runtime/agent-host/lib/agents/harnesses/zcode/session.js) 和 [OpenCode](../../runtime/agent-host/lib/agents/harnesses/opencode/session.js)。
- 原生接口要求独占会话时，先核实上游支持关闭和恢复，并检查后台任务。用 `releaseFor(async (launch, signal) => …)` 临时交出会话，回调返回前须停止辅助进程。正常返回或操作失败后，驱动都会重新附着原 ID。重连失败则关闭并报告错误。参考 [Kimi](../../runtime/agent-host/lib/agents/harnesses/kimi/kap.js)。本机管理命令不得通过新会话模拟，也不得写入替代标题或向模型补发消息。
- [Kimi Code 2.11.1](../../runtime/agent-host/lib/agents/harnesses/kimi/native.js) 的 npm 入口未导出进程内服务。Host 检查包名、版本和入口，借助 Node 加载钩子在专用 ACP 子进程内绑定目标、任务和媒体服务，不改已安装的文件。升级时核对绑定点及原生事件，在真实 CLI 上运行音频、任务和目标恢复测试。其他入口不声明这些进程内操作。
- ACP 插件可用 `supportsAudio(model)` 按当前模型提供音频能力。接管文件回合的 `submitPrompt` 应配套实现 `cancelPrompt`，只在接管本次取消时返回 true。原生请求仍按 ACP 流程结束回合。
- [Codex 旁路面板](../../runtime/agent-host/lib/agents/harnesses/codex/side.js) 复用同一 App Server 的临时线程、审批和中断接口。[旁路上下文](../../runtime/agent-host/lib/agents/harnesses/codex/side-policy.js) 只传给临时子线程。主线程不会收到旁路指令或回复。
- `/pua/mcp-resources` 复用当前会话的 MCP 授权。原生 CLI 单独启动的私有服务不会加入 Host 的连接池。
- 在已打开的 OpenCode 会话中，`/pua/work` 查看任务、子会话和文件差异。`/pua/session` 按当前服务路由和配置提供撤销、恢复和分享。原生撤销点由 HTTP 接口返回，ACP 仍可能回放已撤销的消息。查看和打开面板不会公开会话。
- `policy.history` 可读取原生会话存储补全协议未返回的历史。不得把回放内容重新发给模型。

### 核对原生能力变化

`node --test runtime/tests/native-coverage.test.mjs` 随 Node 回归离线运行。它检查内置插件、安装版本和声明、协议关键入口以及基线一致性。上游升级时可分开执行下列检查，文件路径按本地实际位置填写。

```sh
node runtime/lib/check-native-coverage.mjs --behavior --flutter
node runtime/lib/check-native-coverage.mjs --codex
node runtime/lib/check-native-coverage.mjs --claude /path/to/sdk.d.ts --acp /path/to/schema.json
node runtime/lib/check-native-coverage.mjs --probe agy --probe kimi --probe dsh
node runtime/lib/check-native-coverage.mjs --probe opencode --probe zcode
```

通过环境变量指定 CLI 和 SDK 路径，测试会启动真实进程并使用隔离的主目录和临时会话。涉及模型的测试使用本地响应。ZCode 需要配套的 zcode 命令位于 PATH。Claude 需要 SDK 同级的 Linux x64 CLI 包。未提供相应程序时会跳过该用例。

```sh
KIMI_TEST_BIN="$(command -v kimi)" PI_TEST_BIN="$(command -v pi)" OPENCODE_TEST_BIN="$(command -v opencode)" \
  ZCODE_TEST_BIN="$(command -v zcode-acp)" PUA_TEST_CODEX_BIN="$(command -v codex)" \
  PUA_TEST_CLAUDE_SDK="/path/to/node_modules/@anthropic-ai/claude-agent-sdk/sdk.mjs" \
  node --test runtime/tests/transport-live.test.mjs runtime/tests/pi-rpc.test.mjs runtime/tests/session-controls-live.test.mjs
```

`--codex` 调用已安装的 App Server 导出实验协议，也可用 `--codex-schema` 指定导出目录。`--probe` 用临时 HOME 启动 PATH 上相应的 ACP 程序，只发初始化请求。新增、移除或丢失的声明使检查失败。先核对原生语义并补充行为测试，再更新 [基线](../../runtime/tests/fixtures/native-coverage/)。名称和源码标记检查无法证明操作可执行，账号、权限和设备相关行为需分别实测。

`--behavior` 运行 Host、适配器和 TUI 的行为测试，使用与 Node 完整回归相同的 DSH 测试前缀。`--flutter` 在已准备好依赖和测试字体的 app 下运行手机、桌面宽度的面板测试。任一组失败、跳过或未执行用例都会使命令失败。协议比对、行为测试、真实账号与 Android 设备验收分别记录，不能用其中一项推断其余结果。

### 生命周期与故障处理

`entry` 可指定 `plugin.mjs` 或 `adapter.mjs`。同一个插件可以提供多种能力。Host 校验声明和冲突后调用可选的 `activate(context)`，可返回清理函数。上下文包含 `apiVersion`、`id`、`pluginId`、`name`、`root`、`capabilities`、`dependencies` 和 `signal`。其中 `id` 对 Harness 为注册后的后端 ID。激活失败会跳过依赖方，其他包可继续启动。关闭 Host 时发出取消信号，再按依赖逆序调用清理函数和可选的 `deactivate(context)`。

Host 在钩子边界处理同步异常与 Promise 拒绝。探测失败只影响相应后端，命令发现失败返回空列表，面板执行失败返回 `panel-failed`。进程内代码仍可访问 Host 文件和网络，错误处理无法隔离死循环、进程退出或恶意行为。

### 模型渠道和协议

[Relay 示例](../../examples/pua-plugins/relay/plugin.mjs) 的清单按 `provider.protocol` 与 `provider.baseUrl` 匹配上游，忽略末尾斜线。选择 Gateway 让 Host 处理推理流量。Direct 由原生 CLI 自行发请求。配置中的示例域名仅用于测试。插件可接触匹配渠道的认证信息。

- `openai`、`responses`、`anthropic`、`gemini` 四种协议都使用相同的中间表示。`encodeRequest`、`decodeResponse` 和 `createUpstreamStreamDecoder` 可按需复用基础编解码器。流式解码器实现 `push` 和 `finish`。
- `headers`、`modelsUrl`、`inferenceUrl`、`countTokensUrl`、`modelIds` 可定制请求地址、认证和模型发现。协议与请求构造钩子同步执行，网络访问由 Host 负责。未实现的钩子走基础协议。

### 交互面板

将 [Measure](../../examples/pua-plugins/measure/plugin.json) 目录复制到 Host 插件目录，重载后在已打开的会话输入 `/measure 你好`。同名原生命令优先。插件导出 `panels[name].open` 和 `action`，返回 `title`、`components`、`actions` 和可选的私有 `state`，也可以返回 `{closed: true, notice}` 结束。Host 持有状态，客户端只收到可显示字段和操作票据。

展示组件有 `text`、`markdown`、`diff`、`image` 和 `file`（`text` 为 Base64，`mime` 标注类型）、`table`（字符串表头与等列数的行）和 `progress`（0 到 1）。输入组件有 `input`、`select`、`toggle`。操作使用唯一 `id`、`label`，可声明 `disabled` 或 `confirm` 提示。Host 校验会话实例、票据、字段、选项及操作可用性，操作成功后替换票据。客户端关闭面板后旧票据失效。

- 各窗口独立持有票据。面板 15 分钟无交互过期，`close` 或会话销毁会取消该面板的 `signal`。并发写入由插件针对原生对象检查版本或重读快照。`input.secret` 隐藏输入内容，密钥、临时服务口令和票据不得写入聊天或诊断。
- `voice(signal)` 返回处理单帧的异步函数。客户端在用户确认后用空 `voice` 请求建立连接，等到 `ready` 才能打开麦克风。音频采用 24 kHz 单声道有符号 16 位小端 PCM，按 Base64 传输，响应包含 `output` 数组或 `ended` 原因。连接超过 15 秒没有交换数据会释放。Linux 客户端使用 PipeWire 的 `pw-cat`，Android 复用录音授权和通话播放接口。音频只在发起端和 Host 间传递，不进会话事件广播。

### 内置目录和打包

MCP 搜索仅加载 `runtime/agent-host/lib/agents/directories/` 中的官方 MCP Registry 与 npm。每个目录提供 `page` 和 `summary`，分别供客户端检索和 Agent 工具使用。Host 将来源 ID、名称及可选的包类型发给客户端，单个来源失败不阻塞其他结果。安装前的参数检查和授权仍由 Host 负责。

从仓库构建独立的桥接 npm 包时，先展开 Linux 和 Android 共用的插件源码。Android 运行时构建自动执行同一流程，并额外装入锁定的离线依赖。

```sh
stage=$(mktemp -d)
python3 -I runtime/lib/bridge_dependencies.py --out "$stage/pua-bridge"
npm pack "$stage/pua-bridge" --ignore-scripts
```

## 客户端插件

Linux 默认从 `~/.pua/plugins/` 读取。主题、图标和 Markdown 可以独立使用。

| 字段 | 支持的内容 |
|---|---|
| `theme` | `base` 选择终端基础主题，Flutter 保留本机 Material 基础样式。`colors` 用 `#RRGGBB` 指定 `h1` 到 `h6`、`bold`、`code`、`link`、`path`、`image`、`text`、`muted`、`accent`、`success`、`error`、`border`、`background`。不设背景色可沿用终端背景。 |
| `icons` | `agents` 按后端 ID、`sessions` 按 `active`、`running`、`idle` 指定字符。`code` 按语言设置 `glyph` 与 `color`。TUI 合并已启用的图标包，当前主题包优先。Flutter 单独选择一个图标包。 |
| `markdown.fences` | 按代码围栏语言分派到 `code`、`code:python` 等语言、`table`、`math`、`mermaid` 或 `render:<名称>`。表格用制表符分列。TUI 还支持 `svg`。 |
| `markdown.callouts` | TUI 提示块，可按标记设置 `title`、`icon`、`color`、`quote`。例如 `{"sample":{"title":"样例","color":"#74D6C1"}}` 对应引用开头的 `[!SAMPLE]`。详见 [pt-render 提示块](https://github.com/lizuojun04/pt-render#callouts)。 |
| `markdown.renderers` | 自定义有名模板，`target` 必须是内置渲染目标。`line` 逐行转换，`header`、`footer` 和字面分隔符 `split` 可省略。 |

模板中 `$0` 为原行，`$1` 到 `$9` 为分隔后的字段，缺失字段为空。不设分隔符时 `$1` 是整行。`$$` 输出一个美元符号。替换只执行一遍。客户端不执行脚本，也不把模板生成的展示内容写回会话。复制代码保留原文。
