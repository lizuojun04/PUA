# PUA 使用指南

想在电脑上发起任务，再用手机跟进？先选定运行任务的主机。三端用同一个系统账号连接这台主机，选择相同的 Agent，打开同一条对话。你会看到同一份消息、工具活动和待审批请求。草稿、滚动位置和当前打开的侧栏由各窗口自己保留。

下面以 Linux 服务器 `qh01` 为例。请替换为你自己的主机别名和项目目录。

## TUI 篇

### 启动或重连

已在服务器安装 PUA 时，登录后直接运行 `pua`。如果终端找不到命令，执行 `~/.pua/bin/pua`。从任意目录启动都能选择工作区。想直接使用当前目录，运行 `pua --agent codex --cwd .`。

首次安装可用桌面端添加 SSH 主机，也可以在 Linux x86_64 主机上解压对应的 CLI 包。以下操作只写当前用户的目录，无需 root 权限。

```sh
tar xzf pua-cli-*-linux-x86_64.tar.gz
./pua-cli/install.sh
~/.pua/bin/pua server status
```

在本地终端按需要选一种连接方式。

| 目标 | 命令 |
| --- | --- |
| 回到服务器上已有的 PUA 窗口，保留原来的画面和草稿 | `ssh -t qh01 'tmux attach -t pua'` |
| 本机已装 CLI，接入服务器的 tmux 控制台 | `pua connect qh01` |
| 在电脑上新开独立界面，使用服务器上的 Agent | `pua --host qh01` |
| 新开界面并指定远程工作区 | `pua --host qh01 --agent codex --cwd '~/project'` |

后面三种方式使用本机 OpenSSH 配置。先在终端确认 `ssh qh01` 能登录，PUA 使用已验证的主机密钥和非交互式认证。给远程路径加单引号可保留服务器上的 `~`。

### 开始工作

按 F2 选择 Agent，再选 Workspace 和 New chat。在 Recent 中选中已有对话，按 Enter 恢复。标题左边的青色图标旋转时，PUA 正在载入对话，待原来的状态图标重新出现后再输入。菜单也可以从 F2 的 Menu 进入。

| 场景 | 操作 |
| --- | --- |
| 切换焦点、浏览列表 | Tab 或 Shift+Tab 切换栏目，j/k 或 Ctrl+N/P 移动，g/G 跳至首尾 |
| 浏览 F2 菜单 | Enter 或 `l` 进入，`h` 返回上一级，`/` 筛选。MCP 授权页选 Save 才会保存更改 |
| 查看对话操作 | 在对话上按 l，可重命名、置顶、分支、交接或归档 |
| 切换对话 | Ctrl+K 切换，Ctrl+R 查找当前主机的历史 |
| 发送、换行、排队 | Enter 发送，Ctrl+J 换行，Ctrl+S 排到下一轮 |
| 选择命令 | 输入 `/` 和部分命令名，按 Enter 执行高亮项。要补充参数，按 Tab 补全后继续输入 |
| 调整思考强度 | 输入 `/effort` 或进入 F2 → Menu → Chat → Thinking effort。支持的档位由当前 Agent 和模型决定 |
| 检查进度和审批 | F3 查看 Info 和 Trajectory，Ctrl+T 展开工具，Ctrl+Y 回答请求 |
| 查看历史 | PgUp、PgDn 翻页。在 tmux 中先按 Ctrl+B 再按 [，按 q 返回 |
| 配置工具 | Menu → Agents & connections → Connectors and MCP，选择服务，勾选 Agent 后选 Save |
| 上传本地文件 | 打开对话后选 Menu → Current session → Upload a local file，确认目标主机后把文件路径插入草稿 |
| 多 Agent 协作或长任务 | Menu → Jobs & collaboration，选 Multi-agent collaboration 或 Run and manage jobs |

工具调用期间，每行显示工具名和运行、成功或失败状态。Agent 继续回复或结束本轮后，同一组调用折叠为汇总。按 Ctrl+T 查看参数与输出，再按一次收起。

在 tmux 里按 Ctrl+B 再按 c 可以新建窗口，运行另一个 `pua`。按 Ctrl+B 再按 d 分离并保留整个窗口。输入 `/exit` 只退出当前 TUI。服务器上的 PUA Host 会继续执行进行中的任务。执行 `pua server stop` 会停止 Host 管理的 Agent 进程。

### 安装 Agent 和配置渠道

在 F2 的 Menu → Agents & connections 里打开 Manage agents，选择 Agent 后选 Install 或 Update package，确认后可查看阶段、耗时和安装器输出。下载总量已知时进度条按字节数填充。npm 等未提供总量时，显示已完成的阶段数和转圈提示。按 Esc 收起进度页，Host 会继续安装或卸载。安装失败时可用上下键查看详情。

在同一菜单打开 Model channels → + Add channel。用 `h/l` 或左右键切换预设，或选 Custom。按 Tab 和 Shift+Tab 在字段和按钮间移动，按 Enter 或 `l` 编辑或操作。输入文字时可以正常键入 `h` 和 `l`。按 Esc 结束编辑，再按 Esc 返回上页。目录字段按 Ctrl+F 补全路径。填写名称、需要的协议地址和 API Key，可用 Fetch models 获取模型，在 Choose models 下勾选，或直接输入模型 ID。Test connection 可在保存前测试连接。编辑已有渠道时留空 API Key 会保留原密钥。

DSH 自定义渠道未声明思考档位时，状态栏显示 `effort n/a`。在该对话输入 `/effort`，或在渠道编辑页打开 Advanced settings → DSH thinking effort。选择模型，只勾选服务商明确支持的档位。为当前模型保存一个档位时会直接应用，保存多个时再选一个。PUA 会在需要时按原 ID 重新加载当前对话，状态栏显示 DSH 确认的档位。如果对话正在工作或还有其他窗口连接，先等工作结束并断开其他窗口，再用 `/effort` 应用已保存的档位。

选 Save 或按 Ctrl+S 提交。校验失败可在原页修改。MCP、后台任务和蜂群任务等表单也用 Esc 返回。菜单列表中按 `h` 或 Esc 返回上级，原有筛选词和所选条目会保留。

## 桌面 GUI 篇

1. 打开 PUA，在左上角主机选择器中选本机，或进入「管理远程主机」添加 SSH 主机。Linux 上已有 `~/.ssh/config` 时可选别名 `qh01` 和 OpenSSH，测试并保存。首次连接会按需部署并启动 PUA Host。
2. 在左栏选 Agent。需要登录或设置启动参数时，打开「设置 → Agent」并选择对应的 Agent。启动参数在这台主机下一次启动该进程时生效。
3. 选项目目录后新建对话，或从左栏打开已有对话。右侧详情可查看上下文用量、执行轨迹和工作区文件。打开 Files 里的文件可以边聊边预览。
4. 在「设置 → Agent → 连接器与 MCP」添加服务并逐个授权。新增授权后新开对话。多 Agent 任务从蜂巢进入，选主代理、协作者和各自的工作目录。
5. 要让两台主机持续协作，可在主机选择器打开「蜂群后台连接」，选中当前主机能访问的 SSH 别名。断开链路或重启服务后需要重新连接。只想跟进同一条对话时可跳过这一步。

## 手机篇

- 直连服务器时，从侧栏顶部的主机选择器添加 SSH 主机。填手机能访问的地址、端口和用户名，选择密码或私钥。首次连接要核对服务器指纹。电脑里的 `qh01` 别名通常只在电脑上有效。服务器缺少 Node 时，可先从桌面端部署或使用上面的 CLI 安装包。
- 连接电脑时，在电脑上打开「连接手机」。也可以在 TUI 中选 F2 → Menu → Agents & connections → Manage SSH hosts → Paired devices → Show pairing QR code。在手机上选「扫码配对电脑」，扫描自己信任的电脑显示的二维码。
- 连接后，确认侧栏顶部显示目标主机，选择 Agent 并打开原对话。可以查看最新回复、处理审批、追加指令。长按对话可重命名、置顶或归档。离开手机应用后，远程任务仍由目标主机执行。

例如任务运行在 `qh01`，手机应选择 `qh01` 上的同一账号和对话。若找不到，先检查主机、用户名、Agent 和归档列表。要恢复某个终端内尚未发送的草稿，请重连原来的 tmux 窗口。
