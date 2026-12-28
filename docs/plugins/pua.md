# PUA 的 Harness 与客户端插件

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

## Host 插件

**只安装可信来源的 Host 插件。** 启动命令使用 Host 用户的权限，`adapter.mjs` 在 Host 进程内执行，没有沙箱。安装位置为 Host 数据目录下的 `plugins/`，默认是 `~/.pua/agents/plugins/`。不要把模型输出、其他用户上传的文件或项目检出的内容自动放到该目录。客户端导入仅处理展示字段。

遵循 ACP 的 CLI 可以只提供清单。例如下面的包注册为 `acp:plugin-lab`，需要在目标主机安装 `lab-agent`。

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

可选的 `harness.install` 接受 `{"kind":"npm-global","packages":[{"name":"lab-agent","version":"1.2.3"}]}`。只填写实际可安装的包和确定的版本。用 `defaultModes` 声明模式列表，`loginHint` 给出登录提示。

自有协议使用 `harness.entry` 指定 `adapter.mjs`，注册为 `plugin:<id>`。导出 `create({id, name, root})`，返回包含原样的 `id`、`descriptor.label`、`detect` 和 `open` 的适配器。示例演示了订阅、提交和销毁。可导出 `policy` 提供命令、用量等能力，或导出 `auth` 处理认证。ACP 包也可加入口文件提供钩子，仍由 Host 创建 ACP 连接。参见[双端契约测试](../../runtime/tests/pua-plugins.test.mjs)。

## 客户端插件

Linux 默认从 `~/.pua/plugins/` 读取。三个字段可以独立使用。

| 字段 | 支持的内容 |
|---|---|
| `theme` | `base` 选择终端基础主题，Flutter 保留本机 Material 基础样式。`colors` 用 `#RRGGBB` 指定 `h1` 到 `h6`、`bold`、`code`、`link`、`path`、`image`、`text`、`muted`、`accent`、`success`、`error`、`border`、`background`。不设背景色可沿用终端背景。 |
| `icons` | `agents` 按后端 ID、`sessions` 按 `active`、`running`、`idle` 指定字符。`code` 按语言设置 `glyph` 与 `color`。TUI 合并已启用的图标包，当前主题包优先。Flutter 单独选择一个图标包。 |
| `markdown.fences` | 按代码围栏语言分派到 `code`、`code:python` 等语言、`table`、`math`、`mermaid` 或 `render:<名称>`。表格用制表符分列。 |
| `markdown.renderers` | 自定义有名模板，`target` 必须是内置渲染目标。`line` 逐行转换，`header`、`footer` 和字面分隔符 `split` 可省略。 |

模板中 `$0` 为原行，`$1` 到 `$9` 为分隔后的字段，缺失字段为空。不设分隔符时 `$1` 是整行。`$$` 输出一个美元符号。替换只执行一遍。客户端不执行脚本，也不把模板生成的展示内容写回会话。复制代码保留原文。
