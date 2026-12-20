# PUA

[简体中文](README.md) · English

PUA connects phones, computers and servers as peers. Each host manages its own agents, sessions and workspace. Choose a lead agent for each task.

Add an SSH host in the host switcher. The app connects directly to a running PUA Host or installs and starts it as needed. Linux desktops can use OpenSSH aliases. The [host service and CLI](runtime/agent-host/README.md) install in your home directory and support reconnecting, tmux and background jobs. No root access is required.

**Choose the agent for new conversations and decide which tools each agent can use.** For example, you can ask Codex to edit a project and hand a summary to Claude Agent for review. Both can share a workspace and search tools while only one has permission to use your Feishu account through the app.

## Getting started

The [PUA user guide](docs/guide/en/19-pua.md) covers startup, remote connections and resuming a chat across the TUI, desktop GUI and phone.

1. Open **Agents**, install the engines you want, then sign in or configure a model provider. Android ships with DSH as the default. Linux first scans for installed agents. You can select Codex, Claude Agent, Antigravity, Kimi Code, ZCode or another installed agent for new chats. You can also connect a custom ACP agent.
2. Open **Connectors & MCP → Add MCP**. Choose an official connector, a featured third-party connector, a service from the MCP Registry or npm, or enter a configuration manually. Xiaohongshu requires a running `xiaohongshu-mcp` service with an authenticated account. WeChat Official Accounts search installs `weixin-search-mcp` when you save. Neither comes preinstalled.
3. Return to **Manage** and grant access to individual agents. For official connectors, sign in first and grant access per account. New grants apply to new sessions. Revoking a grant immediately blocks subsequent calls through the app.

Open an agent’s details under **Agents** to uninstall a PUA-managed installation. PUA keeps conversations, sign-ins and settings. Android also retains an offline DSH installer. System CLIs have a **Disable in PUA** action and can be enabled again in the same place. Close live sessions for the selected agent first.

## Managing conversations

Long-press a conversation in the left drawer to rename, pin, fork, migrate, archive or delete it. Long-press again to unpin or restore it. The right panel shows a read-only title. Renaming updates an open engine session when supported. PUA stores an alias otherwise. Deletion clears the PUA entry and cache. DSH also deletes the native session. Other CLIs may retain their own histories.

- **Fork** creates an independent conversation with the same agent. Tap the branch icon below a sent message or completed reply to include the dialogue text through that message. AgentHub supplies this context on the first submission. The original conversation stays intact and both sessions share workspace files.
- **Migrate** lets you preview a summary or transcript and continue with another agent. The original conversation remains available.
- **Ask another agent** in a reply’s overflow menu lets you select one or more reviewers and optionally specify a focus. AgentHub sends the dialogue text through the selected reply to each reviewer in turn and returns attributed opinions to the original conversation. The source needs delegation access. Each reviewer uses its own account and tool grants.

## Local Android architecture

```mermaid
flowchart TD
    UI["Flutter UI and Dart client"] --> Host["Local service · Android or Linux"]
    Host --> Hub["AgentHub · lifecycle, sessions and workspaces"]
    Hub --> DSH["Native DSH adapter on Android"]
    Hub --> Native["Native Codex and Claude adapters"]
    Hub --> ACP["ACP adapter · Linux DSH, AGY, Kimi Code, ZCode and others"]
    Host --> MCP["App-wide MCP management and grants"]
    Hub --> MCP
    MCP --> Connectors["Official connectors and accounts"]
    MCP --> Servers["Local packages and remote MCP servers"]
```

**AgentHub owns every local chat.** The [registry](runtime/bridge/dsh-go-bridge/lib/agents/harness-registry.js) assembles native adapters and ACP commands and defines engine-specific detection, login and installation policies. The [session library](runtime/bridge/dsh-go-bridge/lib/agents/session-library.js) stores titles, pins, archives, forks and reviews per host, agent and session. The [DSH adapter](runtime/bridge/dsh-go-bridge/lib/mobile/dsh-backend.js) starts DSH and translates its SDK events. It provides optional provider and plugin settings. Other agents and official connectors run independently.

Tap **Workspace** in a conversation sidebar to browse files. AgentHub resolves the directory by backend and session ID for every engine, including DSH. Engines can share a directory while keeping separate conversation histories.

**Adding a harness.** Register an ACP command for an ACP-compatible CLI. For a native integration, register an adapter in [harnesses.js](runtime/bridge/dsh-go-bridge/lib/mobile/harnesses.js). Provide an ID, descriptor, detection and session opening. Implement history and settings according to the engine’s capabilities. AgentHub supplies the session channel and authorized MCP tools.

[Session adapters](app/lib/state/session_hub.dart) share the interface for regular messages, queueing, stopping and reading turn traces. Tap the metrics below a reply to inspect that turn or a workspace image link to preview its latest version. The composer shows only the active turn’s plan. Progress keeps the latest status reported by the agent. Extensions, background tasks and context details depend on the capabilities of each engine.

| Component | Responsibility |
| --- | --- |
| [Flutter app](app/lib) and [Dart client](packages/dsh_client) | Manage conversations, model providers and the default agent. A handoff can bring a summary or transcript into a new session with another agent. |
| [Mobile host](runtime/bridge/dsh-go-bridge/lib/mobile/host.js) | Runs AgentHub and the MCP service inside Android’s PRoot environment. |
| [AgentHub](runtime/bridge/dsh-go-bridge/lib/agents/hub.js) | Manages sessions through native adapters and the Agent Client Protocol (ACP). Delegation between agents and phone control have separate permissions. |
| [MCP management](runtime/bridge/dsh-go-bridge/lib/mobile/mcp-manager.js) | Handles installation requests from the UI and chat, reuses installed files by package and version, and checks access by agent and account. |
| [Remote host](runtime/agent-host) | Optionally runs AgentHub on a computer. The phone connects through the [SSH client](app/lib/remote/ssh/agent_host_link.dart). |

### Tool sharing and permission boundaries

- **Install from chat.** Tools installed through `dsh_go_mcp` appear in **Manage**. Only the requesting agent has access initially. It can update or remove its own private packages. You control sharing and account sign-in in the app.
- **Import existing configurations.** Review supported CLI entries under **Discovered MCP servers**. When you confirm a migration, the app backs up the original file and removes the imported entry to prevent duplicate loading.
- **Share a workspace.** MCP permissions cover calls routed through the app. Agents share a filesystem and can read accessible workspace and CLI files, which makes session migration possible. There is no per-agent filesystem sandbox. Install only trusted engines and tools, and enter credentials in settings.

See the [architecture and source map](docs/architecture.md) for details. The diagram covers the normal Android APK startup path. [iOS](app/ios/README.md) and [native HarmonyOS](app/ohos/README.md) use separate runtimes.

## Linux desktop

The x86_64 packages target Ubuntu 22.04 and later, Debian 13, Mint 22, Arch Linux and Manjaro with Wayland or X11. Both include Node.js and the local AgentHub. On first launch, choose an existing agent or follow the installation prompts. Phone pairing is optional.

Choose one method from the download directory. Use the AppImage if your system allows FUSE mounts.

```sh
chmod +x PUA-2.1.0-linux-x86_64.AppImage
./PUA-2.1.0-linux-x86_64.AppImage
```

For a launch without FUSE, extract the archive and keep the directory intact.

```sh
tar -xzf PUA-2.1.0-linux-x86_64.tar.gz
./PUA/pua
```

To build from source, prepare the [desktop build environment](docs/design/desktop.md) and run `bash tooling/build-linux.sh` from the repository root. The two packages and their SHA-256 checksums appear in `dist/`.

## Build the Android APK

On Linux x86_64, prepare the [build prerequisites](CONTRIBUTING.en.md) and run these commands from the repository root.

```bash
bash tooling/setup-toolchain.sh
source tooling/env.sh
bash runtime/build-runtime.sh arm64-v8a
bash tooling/build-apk.sh --release -f arm64
```

The ARM64 APK is written to `app/build/app/outputs/flutter-apk/app-arm64-release.apk`. Local builds use a debug signing key when `app/android/key.properties` is absent. For an x86_64 emulator, replace `arm64-v8a` with `x86_64` and `arm64` with `x64` in the last two commands.

## License and credits

Thanks to the contributors of [DSH-Go](https://github.com/ccch1mneyyy/dsh-Go), [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness), [DSH-TUI](https://github.com/ccch1mneyyy/dsh-TUI) and [ds-harness-remote](https://github.com/liguobao/ds-harness-remote). PUA is an independently maintained community project with no affiliation to DeepSeek.

The core uses [AGPL-3.0](LICENSE). The `sdk/` and `examples/` directories use MIT. See [third-party notices](THIRD_PARTY_NOTICES.md) and the [separate terms for DSH Go branding and mascots](ASSETS.md). When distributing a derivative, use your own name and assets, credit the upstream project and [contact the original maintainer](https://github.com/ccch1mneyyy/dsh-Go/issues) in advance as requested.
