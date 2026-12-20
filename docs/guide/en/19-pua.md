# Using PUA

To start a task on your computer and follow it on your phone, choose the host that will run it. Connect to the same account on that host from each device, select the same agent and open the same chat. Messages, tool activity and approval requests are shared. Each window keeps its own draft, scroll position and panel layout.

The examples use a Linux server named `qh01`. Substitute your SSH alias and project directory.

## Terminal UI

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

The last three commands use local OpenSSH settings. Check that `ssh qh01` works first. PUA uses verified host keys and non-interactive authentication. Single quotes preserve the remote `~` for the server to expand.

### Start work

Press F2 to choose an agent, then select Workspace and New chat. For an existing chat, press Enter on its row in Recent. You can also open Menu from F2.

| Task | Action |
| --- | --- |
| Navigate | Tab or Shift+Tab changes panels. Use j/k or Ctrl+N/P to move and g/G to jump to either end |
| Manage a chat | Press l on a chat to rename, pin, fork, hand off or archive it |
| Switch chats | Ctrl+K switches chats. Ctrl+R browses history on this host |
| Compose | Enter sends, Ctrl+J inserts a line break and Ctrl+S queues the next turn |
| Track progress and respond | F3 shows Info and Trajectory. Ctrl+T expands tool calls. Ctrl+Y answers requests |
| Read history | Use PgUp or PgDn. In tmux, press Ctrl+B followed by [ and return with q |
| Grant tool access | Menu → Agents & connections → Connectors and MCP. Choose a server, check the agents and select Save |
| Upload a local file | In a chat, choose Menu → Current session → Upload a local file. Confirm the destination to insert its path in your draft |
| Coordinate agents or run long jobs | Menu → Jobs & collaboration → Multi-agent collaboration or Run and manage jobs |

In tmux, press Ctrl+B then c to create another window and run `pua` there. Ctrl+B then d detaches and preserves the window. Type `/exit` to leave the current TUI. PUA Host keeps active tasks running on the server. Running `pua server stop` terminates the agent processes managed by that host.

## Desktop GUI

1. Open the host switcher at the top left and select this computer, or open Manage remote hosts to add an SSH host. On Linux, choose an alias such as `qh01` from `~/.ssh/config`, select OpenSSH, test and save. PUA deploys and starts the Host as needed.
2. Choose an agent on the left. To sign in or change its launch arguments, select it under Settings → Agents. Arguments take effect when the host next starts the process.
3. Choose a project directory and create a chat, or open an existing chat on the left. Use the details panel to inspect context usage, activity and the workspace. Open a file in Files to preview it alongside the chat.
4. Add services under Settings → Agents → Connectors & MCP, grant access per agent and open a new chat to use new grants. For a shared task, open Hive, select a lead agent and collaborators and choose their working directories.
5. To keep two hosts working together, open Background Hive links in the host switcher and choose an SSH alias accessible from the selected host. Reconnect if the link drops or the service restarts. You can skip this step when following the same chat from multiple devices.

## Phone

- To connect directly to a server, add an SSH host from the host switcher at the top of the drawer. Use an address reachable from the phone, the port and username, and either a password or a private key. Verify the server fingerprint on first use. An alias like `qh01` usually only exists on your computer. If the server lacks Node, deploy from the desktop app or use the CLI archive above first.
- To connect to a computer, open the phone pairing screen on that computer. You can also choose F2 → Menu → Agents & connections → Manage SSH hosts → Paired devices → Show pairing QR code in its TUI. Use the pairing scanner on your phone to scan the code on a computer you trust.
- Check the selected host at the top of the drawer, select the agent and open the original chat. Follow replies, handle approvals or send more instructions. Long-press a chat to rename, pin or archive it. Remote work continues when you leave the app.

For a task on `qh01`, open that chat under the same account on `qh01`. If it is missing, check the host, username, agent and archived chats. To recover an unsent terminal draft, return to the original tmux window.
