# PUA 主机服务与命令行

手机、电脑和服务器各自管理 Agent、工作区和授权。Hive 汇总已连接主机上的 Agent 状态。

## 无 root 安装

在 Linux 桌面端打开主机选择器，添加 SSH 主机，选择 OpenSSH，填入已在终端验证过的 SSH 别名。手机可以使用密码或私钥。应用先连接已有的 PUA Host，未运行时自动启动，首次使用时自动部署。DSH 和其他 Agent 一样按需安装。桌面安装包会向 Linux x86_64 服务器传送内置 Node 和连接器工具。手机首次连接缺少 Node 的服务器时，可先用桌面部署，或把独立命令行包传到服务器，执行以下命令。

```sh
tar xzf pua-cli-*-linux-x86_64.tar.gz
./pua-cli/install.sh
~/.pua/bin/pua server status
```

安装只写入当前用户的目录。已有同名命令时保留原文件，始终可以用 `~/.pua/bin/pua`。源码运行可用 Node 22 以上版本执行 `node bin/pua.js start`。通过 SSH 安装时需有可用的 POSIX shell、tar 和可执行的主目录。没有 tmux 时仍可单独运行 `pua tui`。

## 使用

```sh
pua host list
pua host add qh01
pua connect qh01
pua --host qh01 agent list
pua --host qh01 chat --agent codex --cwd /path/to/project
pua session list
pua attach KEY
pua session list --agent codex
pua attach --agent codex --session SESSION_ID
```

`host add` 安装或更新远端主机服务，自动创建名为 `pua` 的 tmux 会话。也可以登录服务器后执行 `tmux attach -t =pua`。按 Ctrl+B 再按 D 分离终端。TUI 内输入 `/help` 查看切换、提问、审批、停止和退出命令。输入 `/exit` 退出，只取消本次订阅。工作中的 Agent 继续执行，空闲会话的历史由各自的 Agent 保存。

## 多端使用

同一用户、同一数据目录只运行一个 PUA Host。直接运行 `pua` 或 `pua --host qh01`，也可以在手机和电脑上连接同一台服务器。分别打开同一个会话就能看到正在进行的回复、工具活动和审批。各窗口可独立切换会话、编辑草稿、查看历史。关闭窗口不会中断任务。停止主机服务会结束它管理的 Agent 进程。

Linux 桌面端选择 OpenSSH 并使用相同别名时，多个窗口和 TUI 共用主机服务管理的 SSH 连接。已配对电脑通过已有的配对链路访问。手机及使用密码或私钥的客户端自行建立 SSH 隧道，任务仍在目标主机运行。联机查看同一会话无需 tmux。

## 交互终端

直接运行 `pua`，从最近会话继续，或选 Agent 与工作区开始新会话。默认从任何目录启动都进入同一首页。每个主机分别记住常用、固定和默认目录。`/workspace` 可以浏览文件夹、输入路径、选择启动目录或修改默认目录。打开历史会话时沿用它的工作区。

```sh
pua
pua --agent codex --cwd .
pua --host qh01
pua --host qh01 --agent codex --cwd '~/project'
pua --profile training
pua restore lab
```

`pua --host qh01` 在当前终端打开独立客户端，使用服务器上的 Agent 和文件。远端路径中的 `~` 要加引号，避免本机 shell 提前展开。`pua connect qh01` 接入服务器的 tmux 控制台。两种方式都复用服务器上的 PUA Host。已有旧版控制台的服务器可在用户目录执行新版安装脚本，随后新开终端运行 `~/.pua/bin/pua`。

| 操作 | 按键与命令 |
|---|---|
| 查找命令 | 输入 `/`，键入关键词筛选，方向键或 Ctrl+N/P 向下、向上选择，Ctrl+L 补全命令或 `$` 技能，Enter 执行。使用 `/help` 查看清单 |
| 会话与主机 | Alt+A 选 Agent，Ctrl+X 新建，Ctrl+K 切换已连接主机的会话，Ctrl+R 恢复当前主机的历史会话。`/search` 搜索消息，`/host` 切换主机，`/hosts` 管理主机和配对设备 |
| 输入与中断 | Enter 发送，工作中支持插话的 Agent 会立即收到追加输入。Ctrl+S 排到下一轮，两侧栏收起且无候选项时也可按 Tab。Esc 停止。Ctrl+Y 回答审批或问题，弹窗内按 Esc 返回，Ctrl+C 停止等待中的回合 |
| 编辑 | Ctrl+J 换行，Ctrl+G 调用 `$VISUAL` 或 `$EDITOR`，默认 vi。输入 `@` 浏览文件，Ctrl+V 调用本机 wl-paste 或 xclip，`/images` 添加和移除图片 |
| 阅读 | PgUp、PgDn、Ctrl+N/P 或滚轮浏览，Esc 恢复跟随，Ctrl+T 展开工具输出。`/files` 预览文本、Markdown、代码和图片，`/diff` 查看 Git 差异。PDF、视频需要本地图形查看器 |
| 交接 | `/fork` 分支，`/handoff` 选择交接内容和接收 Agent，检查生成的草稿后按 Enter 发送。`/export` 导出到当前主机的新文件 |
| 管理 | `/agents`、`/login`、`/channel`、`/model`、`/permissions`、`/mcp`、`/skills` 和 `/instructions`。模型、权限与登录方式由各 Agent 提供 |
| 命令与状态 | `!命令` 在所选工作区执行短命令，F2 → Hive 或 `/hive` 查看各主机的 Agent 状态 |
| 偏好 | `/profile` 保存或切换主机、Agent、目录和模型组合。`/settings` 设置启动方式、主题、快捷键和鼠标，Menu → Windows 设置 tmux 标题。更换渠道影响该主机上该 Agent 的后续会话 |

两侧栏默认收起。按 F2 或输入 `/sessions` 开关左侧会话栏，按 F3 或输入 `/details` 开关右侧详情栏。宽屏可同时展开，窄窗优先显示当前操作的侧栏。Tab 按左栏、主对话、右栏的顺序切换焦点，跳过已收起的栏目。Shift+Tab 反向切换，切换时保留草稿。侧栏使用 `j/k` 上下移动，`g/G` 跳到首尾，`h` 或 Esc 返回。按 `/` 搜索会话或筛选子菜单。输入框中可正常输入这些字符。

F2 左栏依次显示主机、Hive、Menu、已安装的 Agent、新对话和当前 Agent 的历史。选 New chat 或输入 `/new` 后依次选 Workspace、Model 和 Effort，没有选项的步骤会跳过。Enter 选择 Agent，按 `l` 或点击登录方式打开该 Agent 的登录、模型渠道和启动参数。在主机行按 Enter 或 `l` 切换主机。用 `/pua:hosts` 或 Settings → Manage hosts 管理主机。选当前主机可管理会话限制和运行中的会话，选 SSH 主机可切换 Keep Hive connected。Menu 分别管理 Agent、模型渠道、MCP、配置组合、窗口、偏好和维护。F3 直接显示 Info，包含用时、步数、文件变更、上下文用量和 Agent 配置。用 `j/k` 切换 Info 和 Trajectory，按 Enter 查看完整内容。`/resume` 仍可跨 Agent 查看按 Agent、路径、标题分列的会话。各窗口复用主机内存中的会话索引，后台刷新期间仍可操作。

在 F2 的会话列表按 Enter 进入会话，按 `l` 或右方向键打开操作菜单，可重命名、置顶、分支、交给另一 Agent、归档或删除。交接后先检查草稿，再发送。Archived 中可取消归档。删除需要确认，Host 拒绝时会保留原会话。Ctrl+O 可将选中的会话放进新 tmux 窗口或分屏。

按 Enter 后，输入框上方立即显示提问。Sending 表示正在发送，Working 显示用时和正在执行的工具，Waiting 表示等待应答。主对话显示中断提示时可按 Esc 停止当前轮次。错误、重试和空回复会直接显示在对话中。版本兼容提示和 Codex 忽略的配置项可以按 F3 选中 Info 后回车查看，也可以使用 `/doctor`。

多条会话能同时工作。切换只改变前台查看的会话，后台任务继续运行。默认主题下， 是历史会话，蓝色 󰸳 表示已打开、未执行任务，绿色  表示正在工作，等待应答时显示绿色 󰏤。下划线标记当前对话，`›` 标记键盘选中的行，󰐃 标记置顶。图标使用 Nerd Font。

在 Agent 详情的 Launch arguments 或 `/args` 中填写附加参数。GUI 和 TUI 在同一主机上共用配置。下次启动进程时生效，留空恢复默认值。支持引号、反斜杠续行和目标主机上的 `$HOME` 展开，不执行 shell 命令。参数以明文存储，密钥请使用模型渠道管理。在 SSH 延迟高的网络中，可在本地运行 `pua --host qh01`，让菜单和输入框在本地响应，Agent 仍在远端执行。

输入 `/copy` 复制最近一条模型回复的原始 Markdown。按 F1 进入阅读模式，用 `[` 或 `]` 定位提问，按 `c` 复制该提问对应的最后一条回复。b/f 翻整页，u/d 翻半页，j/k 逐行，gg/G 到开头或末尾。按 `i` 选中屏幕中部的块，j/k 按块移动，`v` 切换多选。阅读时也可以按 `v` 从首个可见块开始多选。按 `y` 复制选区，单个代码块只复制代码。选中一条提问时，Enter 打开操作菜单，`m` 预览附图。Ctrl+T 展开或收起命令和输出，F2、F3 切换侧栏，q 或 Esc 返回。通过 SSH 复制到本机需要终端允许 OSC 52 写入。在 tmux 里每个窗格都可以独立运行 `pua`，Ctrl+B 再按 `[` 仍进入 tmux 原生复制模式。

Ctrl+O 可在新窗口、右侧或下方打开所选会话。连接同一会话的窗口共享消息和审批结果，各自保留输入草稿及阅读位置。`/layout lab` 保存当前 tmux 会话里的 PUA 布局，`/restore lab` 或同一 tmux 内的 `pua restore lab` 在新窗口中恢复。布局只记录连接目标和窗格排列，草稿留在当前进程中。历史恢复取决于 Agent 对该会话的支持。

按 F2 选中会话，按 `l` 可调整模型、思考强度和权限。More 中的搜索只查选中的会话，`/search` 仍可跨会话搜索。

输入 `/` 查看 PUA 命令、会话协议命令和适配器扩展。同名时使用 Host 下发的 `/agent:命令名`，例如 `/agent:usage`。More → Agent commands 或 `/native` 可以主动刷新。未识别的命令会提示错误。原生 CLI 新增的交互需要协议公开或适配器支持。

支持只读旁路查询的会话可以用 `/side <问题>` 或 `/btw <问题>`，后续提问沿用当前活动会话中的旁路上下文。`/side` 查看已完成的问答。旁路结果可以在其他窗口查看，关闭 Host 或重载会话会清除旁路上下文。

Antigravity 的 `/artifact` 打开全屏成果审阅面板，`/artifact <序号>` 直接打开一份成果。p/n 切换，t 返回列表，R 刷新，q 退出。按 a 批准、r 拒绝、c 单独添加意见。批准和拒绝也可附带意见。确认发送会在原会话发起新一轮对话，工具授权仍需单独处理。

新会话首个成功回合完成时，如果 Harness 尚未命名，Host 可以用一次隔离查询生成标题。这次查询可能消耗模型额度。缺少能力或请求失败时显示首条请求摘要。之后收到的原生标题优先，手动重命名始终保留。

用 `/usage` 查看可用的每周额度、上下文和费用。模型公开的服务档位会出现在原生命令列表中。例如 Codex 提供 Fast 时，可通过 `/fast on` 和 `/fast off` 切换。状态栏在模型名和推理强度后显示已启用的档位。F3 → Info 显示当前模型支持的档位及各自的 On / Off 状态。

在 `/agents` 选择 Agent 后，支持精确版本的安装会显示 Install specific version。筛选并确认版本可安装、升级或降级。自动检查更新只提示升级。外部管理的安装用原安装工具更新，再选 Reload runtime。

选择 Upload a local file 可向当前会话上传终端所在机器的文件。输入绝对路径或相对主目录的路径，核对接收主机和目录后确认。上传完成后，目标工作区 `.pua/uploads/` 内的文件路径会插入草稿，按 Enter 才会发给 Agent。

## 从源码验证终端

在仓库根目录运行。需要 Node 22 以上版本、Rust 1.89 以上版本和 tmux。Linux 发布构建另需 `rustup target add x86_64-unknown-linux-musl`。安装发布包的用户无需编译工具。

```sh
cargo build --locked --manifest-path runtime/pua-tui/Cargo.toml
cargo test --locked --manifest-path runtime/pua-tui/Cargo.toml
PUA_TUI_BIN="$PWD/runtime/pua-tui/target/debug/pua-tui" node --test runtime/tests/pua-tui.test.mjs
node runtime/agent-host/bin/pua.js
```

`/pua:hosts` → Paired devices → Show pairing QR code 可让手机扫码配对。扫码会授权设备访问这台主机。按 Esc 退出可撤销未使用的邀请。

用 `/pua:mcp` 或 F2 → Menu → MCP 打开连接器和 MCP 管理。在 Servers and agent access 选择服务并为 Agent 授权，选 Save 后原会话即可通过 `pua_mcp` 调用。Agent grant policy 控制 `mcp_grant` 和 `mcp_revoke`，默认 Ask，逐次向用户确认。若需刷新原生工具列表，选 ↻ Reload 重新连接空闲会话。在 F2 选中会话，按 `l` → More → Session MCP servers 可查看、启停或重连 Agent 支持的服务。

## 跨主机状态

使用 `pua host link qh01` 连接可信主机。用 `pua host link qh01 --background` 让 Host 保持连接，`pua host unlink qh01` 断开。打开 Hive 查看各台设备上哪些 Agent 空闲、工作中或等待输入。

## 服务

默认只监听 `127.0.0.1`，端口由系统分配，数据存放在 `~/.pua/agents`。Host 的渠道密钥和 Pi OAuth 备份保存在数据目录下的 `credentials/.credentials.yaml`。
可以显式指定监听地址、端口和数据目录：

```sh
pua serve --host 127.0.0.1 --port 0 --data /path/to/agents
```

启动只显示服务地址。程序通过本机私有状态文件查找凭据。
SIGTERM 和 SIGINT 会关闭连接、释放会话及后端进程，再退出。

### 后台运行

```sh
pua start    # 放到后台运行；已经在跑就直接给出它的地址
pua status   # 是否在运行，没有运行时退出码为 1
pua stop     # 结束它和它管理的 agent
```

`start` 接受和 `serve` 相同的参数。关掉终端不影响它，但重启电脑后要重新启动。

同一个数据目录只有一个 host。运行中的 host 把地址、令牌和进程号写在数据目录的
`host.json`（0600），本机程序靠它找到 host；正常退出时删除，异常退出留下的文件
由下一次启动接管。这个文件等同登录凭据，不要分享。

自定义后端配置保存在 host 数据目录，重启后保留。各 CLI 的登录凭据仍由
对应 CLI 自己保存，`--data` 不改变它们的凭据目录；host 重启不会自动重新登录。

## 连接

使用令牌访问登录 URL 会返回 303，并设置 HttpOnly cookie `pua-auth`。
HTTP 和 WebSocket 同时支持该 cookie 或 `Authorization: Bearer <token>`。
WebSocket 接受同源或没有 Origin 的请求；SSH 客户端使用自己的端口转发地址。

接口为 `/pua/v1/agent-backends`，会话目录与图片分别在 `/sessions`、`/image`，
WebSocket 在 `/channel`。channel 首帧为 `{op:'ready',v:1}`，操作和事件沿用
PUA 的外部 agent 协议。输入不会自动重发。

agent-host 可以在没有安装或启动 DSH 的主机上独立使用。DSH 是可选对端，
不负责 agent-host 的启动、鉴权或数据目录。

## 诊断日志

后端 debug/warn/stderr 和安装输出去掉已知密钥格式及 URL 路径、查询后，
同时写到 stderr 和数据目录的 `logs/agent-host.log`（0600）。文件满 2 MiB
轮转，只留一个 `.1` 副本；写得太快时多出的记录整条丢弃并记下条数。
写入失败只在 stderr 报一次错误码，之后不再写文件，不影响服务和安装。

## 可选的 DSH 对端

每次打开新的 agent 进程时，Host 读取 `~/.pua/ask.json`。描述文件由 DSH 的桥发布，只有
`url` 和 `token`。读取不到可用描述时，会话仍正常打开。

读到描述的新会话获得 stdio MCP 服务 `dsh`，工具为 `ask_dsh`。DSH 可以晚于
agent-host 启动；之后新开的会话会发现它，已经运行的会话保持原来的工具配置。
同一 Hub 会话的调用依次执行，并默认续用 DSH 会话。关闭后在同一个 host
进程中恢复该会话，会保留这项关联和未完成问题的等待位置。MCP 使用提前
分配、随后绑定到公开 hub key 的稳定标识；它不随每次恢复更换。host 重启
后不保留这张内存映射。

每次调用默认等待 150 秒；仍在执行时返回 `still-running`，使用返回的
`session_id` 和空 prompt 继续等待。真正取消工具或关闭 MCP 输入才撤回工作。
发现文件对应一个 DSH 主机；同一用户下多个 DSH 进程的并发更替
没有协调协议。

## 后端来源

`lib/vendor/agent-backends` 来自
[dsh-TUI](https://github.com/ccch1mneyyy/dsh-TUI) 的打包产物，来源提交与摘要在
随包的 `manifest.json` 中。更新通过仓库的 `runtime/lib/vendor-agent-backends.mjs`
生成；Claude SDK 由安装操作独立安装到数据目录。
