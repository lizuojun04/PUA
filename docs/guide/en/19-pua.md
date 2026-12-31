# Using PUA

To start a task on your computer and follow it on your phone, choose the host that will run it. Connect to the same account on that host from each device, select the same agent and open the same chat. Messages, tool activity and approval requests are shared. Each window keeps its own draft, scroll position and panel layout.

The examples use a Linux server named `qh01`. Substitute your SSH alias and project directory.

## Terminal UI

The TUI uses English. Desktop and mobile support both English and Chinese.

### Start or reconnect

Once PUA is installed, log in and run `pua`. If the shell cannot find it, use `~/.pua/bin/pua`. You can choose a workspace from any launch directory. To use the current directory, run `pua --agent codex --cwd .`.

For a first installation, add the SSH host in the desktop app, or unpack the CLI archive on a Linux x86_64 host. Installation only writes to your user directory and requires no root privileges.

```sh
tar xzf pua-cli-*-linux-x86_64.tar.gz
./pua-cli/install.sh
~/.pua/bin/pua server status
```

Choose one of these commands in your local terminal.

| Goal | Command |
| --- | --- |
| Return to the existing server window with the same screen and draft | `ssh -t qh01 'tmux attach -t pua'` |
| Attach to the server's tmux console using the local CLI | `pua connect qh01` |
| Open an independent local view of the server's agents | `pua --host qh01` |
| Open a new view with a specific remote workspace | `pua --host qh01 --agent codex --cwd '~/project'` |
| Link two hosts through Hive until you press Ctrl+C | `pua host link qh01` |
| Leave the Hive link with the local PUA Host and return to the shell | `pua host link qh01 --background` |
| Disconnect a background Hive link | `pua host unlink qh01` |

Check that `ssh qh01` works first. PUA uses local OpenSSH settings, verified host keys and non-interactive authentication. Single quotes preserve the remote `~` for the server to expand.

Use `pua host link` only with trusted hosts for Hive status sharing. On first use, PUA uploads the runtime, installs the package and starts the remote Host as needed. A spinner marks the current step. Completed steps keep their check marks and elapsed times. The foreground command stays open after `Hive connected` appears. Run it again if the connection drops. To open the server's chat interface, use `pua --host qh01`.

### Start work

In F2, choose an agent and select New chat, or enter `/new`. Choose Workspace, Model and Effort in order. Steps without available choices are skipped. Esc goes back one step or cancels at Workspace. Switching back to an agent in the same window on the same host restores its last chat and draft. Select a chat in Recent and press Enter to resume it.

| Task | Action |
| --- | --- |
| Navigate | Tab or Shift+Tab changes panels. Use j/k or Ctrl+N/P to move and g/G to jump to either end |
| Browse the F2 menu | Press Enter or `l` to open, `h` to go back one level and `/` to filter. Select Save to apply MCP access changes |
| Manage a chat | Press l on a chat to rename, pin, fork, hand off or archive it |
| Switch or manage hosts | Press Enter or `l` on the F2 host row to switch. Open `/hosts` or Settings → Manage hosts for management. Settings → Host name changes the current host’s name across clients. Clear it to use the system hostname. SSH aliases stay unchanged. Select the current host for session limits and live sessions. Keep Hive connected maintains a background SSH link until disconnected or the local Host restarts |
| Check or switch models | Open `/model`. A check mark shows the current model. The menu stays open after selection so you can choose Thinking effort when available or press Esc to return |
| Switch chats | Alt+A chooses an agent. Ctrl+K switches chats. Ctrl+R browses history on this host |
| Compose | Enter sends, Ctrl+J inserts a line break and Ctrl+S queues the next turn |
| Move the cursor | Ctrl+B/F moves one character, Alt+B/F moves one word. Home moves to the start of the line. Ctrl+E or End moves to the end. With the default tmux prefix, press Ctrl+B twice to send it to PUA |
| View shortcuts | Open `/help` for the shortcut and command tables. Use j/k to scroll or g/G to jump to the first or last row |
| Choose a command | Type `/` and part of the command. The left column shows the source. Enter runs the selection and Ctrl+L completes it. Agent commands take precedence on name collisions. Use `/pua:mcp` or `/pua:new` to select PUA explicitly |
| Manage a session | Press F2, highlight a session and press `l`. Choose Model & effort or Permission mode, or open More for usage, search and export. PUA asks before loading a saved session or switching prompts |
| Adjust thinking effort | Use `/effort` or F2 → select a session → `l` → Model & effort → Thinking effort. A selected radio button marks the current level. Available levels depend on the agent and model |
| Track progress and respond | F3 shows Info and Trajectory. Ctrl+T expands tool calls with syntax highlighting for shell commands. Ctrl+Y answers requests |
| Reference a Codex skill | Type `$` at the start or after a space, select a skill and press Ctrl+L. Use `/` for commands. |
| Read history | Press F1, then j/k for lines, b/f for pages, u/d for half pages, or gg/G for the start and end. F2 and F3 toggle the sidebars. Tab switches focus. Press F1 again or use q or Esc in the chat to return to the input |
| Jump to a prompt | Press `[` or `]` for the previous or next prompt. READ aligns it with the top of the conversation. BLOCK selects it. VISUAL keeps the starting block and extends or shrinks the range to the prompt |
| Select and copy blocks | Press i to select near the center, j/k to move by block, and v to toggle a range. From reading mode, v starts a range at the first visible block. Use zz to center, m to preview and y to copy. A single code block copies only the code. Multiple blocks retain Markdown. Press q or Esc to go back one level |
| Work with a prompt | Use `[` or `]` to locate a prompt, v to select it, then Enter for actions. Fork includes the completed reply. Press y to copy the prompt with its images and Ctrl+V to paste into PUA. Use m to preview prompt images, p or n to navigate, c to copy the current image and q or m to exit |
| Image storage | The harness stores the originals. Missing images appear as a red `[Image not found]` in place. Kitty supports mixed clipboard content. Allow passthrough in tmux. Other apps choose which clipboard format to paste |
| Copy an assistant reply | Enter `/copy` for the latest reply. For an earlier reply, press F1, choose the prompt with `[` or `]`, then press `c`. Copying preserves the original Markdown and skips tool output |
| Copy text | Scroll to the text first. In tmux use Ctrl+B then `[` for native copy mode. In kitty use Shift and drag |
| Attach images | Paste a clipboard image with Ctrl+V. Delete its highlighted `[Image #1]` marker to remove it. Previews wrap and follow the cursor. The TUI fits images to the session’s dimension and byte limits before sending |
| Check weekly limits | The status bar and F3 → Info show the percentage remaining when the agent supplies weekly usage |
| Close an idle session | In F2, select an open idle chat and press `l` → Close idle session. Confirming disconnects all clients from that chat. Saved history can be reopened |
| Grant tool access | F2 → Menu → MCP → Servers and agent access. Choose a PUA server, check the agent, select Save and use `pua_mcp` in the same chat. See [Connectors & MCP](08-plugins.md) |
| Upload a local file | In F2, select a session and choose `l` → More → Upload a local file. Confirm the destination to insert its path in your draft |
| See agent activity on connected hosts | F2 → Hive. Press `v` to cycle layouts |

Each tool call shows its name and whether it is running, finished or failed. When the agent resumes its reply or ends the turn, the group collapses into a summary. Press Ctrl+T to view arguments and output or to collapse them again.

In reading mode, `c` copies the last assistant message for the current prompt. If the prompt has no reply, the clipboard stays unchanged. Over SSH, allow OSC 52 clipboard writes in your local terminal. In tmux you can also press Ctrl+B then `]` to paste from its buffer.

If the connection drops, the TUI tries to reconnect and reopen the same chat without resending input. If the agent cannot restore it, use `/resume` to browse saved chats.

In tmux, press Ctrl+B then c to create another window and run `pua` there. Ctrl+B then d detaches and preserves the window. Type `/exit` to leave the current TUI. PUA Host keeps active tasks running on the server. Running `pua server stop` terminates the agent processes managed by that host.

### Installing agents and configuring channels

From F2, open Menu → Agents. Select an agent and choose an available installation option such as Install latest or Install. For updates, choose Update package. After confirmation the page shows the stage, elapsed time and installer output. Downloads with a known size show a percentage. If an installer such as npm reports no total, the bar tracks completed stages alongside a spinner. Esc hides the page while the Host continues installing or uninstalling. If installation fails, scroll through the details with the arrow keys.

An ↑ marks an available update. Choose Check for updates to refresh the list, then confirm the current and target versions. PUA uses one active version per agent. It can update its own packages and supported standalone installations. If prompted to use the original installer, update on the host and then choose Reload runtime.

Before an update or sign-in, finish tasks, approvals and queued messages for that agent on the selected host. Close any separate Codex client detected for that installation. Other agents remain available. Idle chats reconnect automatically and PUA synchronizes the running Codex daemon. After signing in outside PUA, choose Reload runtime to apply the new account.

Choose Menu → Model channels → + Add channel. Use `h/l` or the arrow keys to select a preset or Custom. Tab and Shift+Tab move between fields and buttons. Press Enter or `l` to edit or activate a control. While editing, `h` and `l` enter text. Press Esc to finish editing and Esc again to go back. Ctrl+F completes directory paths. Enter a name, one or more protocol URLs and an API key. Use Fetch models and select entries under Choose models, or type the model IDs. When editing a channel, leave the API key blank to retain the saved key.

In Choose models, move with the arrow keys and press Space or Enter to toggle a cell. Select all and Clear all apply to the listed candidates. Use Default model to pick a chat model. Providers may also list embedding and reranking models. Test chat sends a short request to the default model. Without a model, Test connection only checks the model list. In a DSH session, use `/model` to change that session’s model.

Open Saved models to scroll through the complete table. For one agent, press `l` on its F2 row and choose Channel binding. In Assign to agent, press Enter to toggle each binding. Changes take effect immediately. Press `h` or Esc to go back.

If a custom DSH channel has no declared effort levels, the status bar shows `effort n/a`. Type `/effort` in that session or open Advanced settings → Channel thinking effort in the channel editor. Choose the model and enable only levels supported by your provider. Saving a single level for the current model applies it immediately. If you save several, choose one. PUA reloads the same chat if necessary and displays the level confirmed by DSH. If the chat is busy or shared, wait for it to finish, disconnect the other windows and use `/effort` to apply a saved level.

Choose Save or press Ctrl+S to submit. Validation errors keep the draft in place. Use Esc to leave forms, including MCP, background job and Hive forms. In menu lists, `h` or Esc takes you back with the selection and filter intact.

### Official sign-in and custom channels

Run these commands on the host that runs the agent. Append a native session ID to select an existing conversation.

| Command | Connection |
|---|---|
| `pua native codex` | Open an official Codex chat in PUA first, then connect to the same Codex daemon. Custom channels and separate credentials use private App Servers. PUA also preserves launch arguments in a private server if the daemon is unavailable, SQLite directories differ, or a flag cannot be applied per thread. |
| `pua native opencode` | Open an official OpenCode chat in PUA first. Native attach connects to that server without copying a password. Custom channels use separate persistent data. Older conversations remain in the native data directory. |
| `pua native agy` | Open Antigravity’s shared interactive server in the native terminal. The current AGY ACP interface cannot attach to this server. Official PUA chats share one ACP process. API keys and custom channels use private processes. |

To continue the same PUA chat on desktop, terminal or phone, connect to the same host and select the same session. Open a new chat after switching sign-in methods.

## Desktop GUI

1. Open the host switcher at the top left and select this computer, or open Manage remote hosts to add an SSH host. On Linux, choose an alias such as `qh01` from `~/.ssh/config`, select OpenSSH, test and save. PUA deploys and starts the Host as needed.
2. Choose an agent on the left. To sign in or change its launch arguments, open Agents in the sidebar and select the agent. Arguments take effect when the host next starts the process.
3. Choose a project directory and create a chat, or open an existing chat on the left. Use the details panel to inspect context usage, activity and the workspace. Open a file in Files to preview it alongside the chat.
4. From the sidebar open Agents → Connectors & MCP. Use Add MCP to add services and Manage to grant agent access. Use new grants immediately through `pua_mcp`.
5. Open Hive to check which agents are working or waiting for input. Manage persistent SSH connections in the host switcher.

Open Agents in the sidebar and select the agent. The version section shows the installation source and lets you check for updates, confirm an update or reload the runtime on the selected host.

## Phone

Open Settings → Agents and select an agent to check for updates or reload its runtime. Check the selected host first. When connected to a computer or server, the update runs there. To manage MCPs, open Settings → Agents → Connectors & MCP.

- To connect directly to a server, add an SSH host from the host switcher at the top of the drawer. Use an address reachable from the phone, the port and username, and either a password or a private key. Verify the server fingerprint on first use. An alias like `qh01` usually only exists on your computer. If the server lacks Node, deploy from the desktop app or use the CLI archive above first.
- To connect to a computer, open the phone pairing screen on that computer. You can also choose `/pua:hosts` → Paired devices → Show pairing QR code in its TUI. Use the pairing scanner on your phone to scan the code on a computer you trust.
- Check the selected host at the top of the drawer, select the agent and open the original chat. Follow replies, handle approvals or send more instructions. Long-press a chat to rename, pin or archive it. Remote work continues when you leave the app.

For a task on `qh01`, open that chat under the same account on `qh01`. If it is missing, check the host, username, agent and archived chats. To recover an unsent terminal draft, return to the original tmux window.
