# PUA 主机服务与命令行

手机、电脑、服务器各自拥有 Agent、工作区和授权。每个任务都有自己的主代理，同一台主机在另一个任务里可以承担协作角色。普通 SSH 连接只接入选中的主机，跨主机合作需要单独启用蜂巢或显式建立连接。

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

`host add` 安装或更新远端主机服务，自动创建名为 `pua` 的 tmux 会话。也可以登录服务器后执行 `tmux attach -t =pua`。按 Ctrl+B 再按 D 分离终端。TUI 内输入 `/help` 查看切换、提问、审批、停止和退出命令。退出只取消本次订阅。工作中的 Agent 继续执行，空闲会话的历史由各自的 Agent 保存。

## 跨主机协作

在蜂巢中启用跨设备协作，选择参与者和任务主代理。无界面时可在两台可信机器之间通过 SSH 建立同样的协作通道。CLI 只用已验证的 OpenSSH 配置。前台连接在退出时关闭，添加 `--background` 后可用 `pua job stop JOB_ID` 单独断开该连接。

```sh
pua host link qh01 --background
pua task list
pua task create --lead codex --with acp:agy@HOST_ID '检查实验结果并给出建议'
pua task show ROOM_ID
pua task say ROOM_ID '补充对比第二组样本'
pua task stop ROOM_ID
```

将示例 ID 替换成 `task list` 中列出的完整标识。主代理可以带 `@HOST_ID`。建议从工作区所在的服务器创建任务，指定 `--cwd`，其他机器在各自的目录中工作。协作通道只传输蜂巢协议允许的内容。文件系统、模型凭据和个人会话不自动同步。跨机交接期间需要保持连接，SSH 中断后可重新建立。

## 长任务

```sh
pua --host qh01 job run --name train --cwd /path/to/project -- python train.py
pua --host qh01 job list
pua --host qh01 job logs JOB_ID
pua --host qh01 job stop JOB_ID
pua --host qh01 job run --slurm -- ./batch.sh
```

任务按参数执行，管道等 shell 语法请显式使用 `sh -c`。日志预览为末尾 64 KiB，完整文件在服务器 `~/.pua/agents/jobs/JOB_ID.log`。后台进程独立于终端和 AgentHub。系统重启或集群退出时清理进程会终止普通后台任务。使用 Slurm 时须提供 sbatch 脚本，作业生命周期由集群管理。用户级 systemd 可用时可通过 `pua server autostart on` 配置主机服务自启。

## 服务

默认只监听 `127.0.0.1`，端口由系统分配，数据存放在 `~/.pua/agents`。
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

接口为 `/dsh-go/v1/agent-backends`，会话目录与图片分别在 `/sessions`、`/image`，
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

每次打开新的 agent 进程时，host 读取 `$DSH_HOME/pua/ask.json`；未设置
`DSH_HOME` 时使用 `~/.dsh/pua/ask.json`。描述文件由 DSH 的桥发布，只有
`url` 和 `token`。读取不到可用描述时，会话仍正常打开。

读到描述的新会话获得 stdio MCP 服务 `dsh`，工具为 `ask_dsh`。DSH 可以晚于
agent-host 启动；之后新开的会话会发现它，已经运行的会话保持原来的工具配置。
同一 Hub 会话的调用依次执行，并默认续用 DSH 会话。关闭后在同一个 host
进程中恢复该会话，会保留这项关联和未完成问题的等待位置。MCP 使用提前
分配、随后绑定到公开 hub key 的稳定标识；它不随每次恢复更换。host 重启
后不保留这张内存映射。

每次调用默认等待 150 秒；仍在执行时返回 `still-running`，使用返回的
`session_id` 和空 prompt 继续等待。真正取消工具或关闭 MCP 输入才撤回工作。
发现文件对应一个 DSH 主机；同一 `DSH_HOME` 中多个 DSH 进程的并发更替
没有协调协议。

## 后端来源

`lib/vendor/agent-backends` 来自
[dsh-TUI](https://github.com/ccch1mneyyy/dsh-TUI) 的打包产物，来源提交与摘要在
随包的 `manifest.json` 中。更新通过仓库的 `runtime/lib/vendor-agent-backends.mjs`
生成；Claude SDK 由安装操作独立安装到数据目录。
