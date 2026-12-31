# Plugins

To add MCP servers or grant access, see Connectors & MCP below. For an agent’s own plugins in the TUI, choose F2 → Menu → Agents → agent → Native plugins. On desktop open Agents in the sidebar. On Android open Settings → Agents. Select the agent and choose **Native plugins**. This entry appears only for agents that expose plugin management.

## DSH plugin market

Add abilities to DSH from the plugin market, and turn installed plugins on or off, change their settings or uninstall them. Plugins with a native UI appear above the composer, in the message menu and in panels.

Plugins install on the current host. The top of the page says **Install to: This phone** or the host's name; check it before you go ahead. In Safe mode, over DSH Remote or when not connected, it says why instead.

## Plugins page

<!-- nav: commonSettings,hubPlugins -->
`Settings › Plugins` · [Open](pua://open/plugins)

Two tabs: **Installed** and **Plugin market**. Installed shows your plugins and **DSH official** components; some official components need **Get** to install first. Pull down or tap refresh at the top right.

The first time you open the plugin market, **Plugin marketplace risks and disclaimer** comes up: third-party plugins are submitted and maintained by their developers, and being listed or passing automated checks is no official endorsement or guarantee of safety. **I’ve read this. Continue** goes in and is not asked again; **Not now** stays out, and it asks again next time.

## Install

<!-- nav: commonSettings,hubPlugins,pluginsMarketTitle -->
`Settings › Plugins › Plugin market`

1. Search in **PUA Market** or **Community**, **Sort** by **Default**, **Trending**, **Most installed**, **Most liked**, or **Newest**, or filter by category and **Tags**, then tap a plugin for its description, **PUA features**, source, and required DSH version.
2. Tap the install button at the bottom; it names the target host.
3. If a restart is needed, choose **Restart engine** or **Later** on this phone. Restarting interrupts replies in progress. For a remote host, restart DSH there as prompted.

If build scripts block the install, **Allow scripts and retry** appears. The scripts run on the target host; review the package list, then tap **Allow and retry**.

Web-only plugins in **Community** are hidden by default; use the button in the market to show them (tap **Hide Web plugins** to hide them again), or tap **Reset filters** if no results match.

If you’re asking AI in a chat on the Android local engine to make a native plugin, say “Build it, check it, and install it on this phone.” AI can install it from the folder it creates, without packaging it or asking you to import a file.

### Import from a local file (Android only)

**Import from local file** appears at the top of the **Installed** tab when you’re connected to the local engine on Android and plugin installation is allowed.

1. Tap the button and choose a `.tgz` file made with `npm pack`. The package’s `package.json` must declare `dsh.bundle`. ZIP files and folders aren’t supported. The limit is 32 MB compressed and 128 MB unpacked.
2. Check the package name, version, and source. Tap **Install** only if you trust the package. The plugin code will run in the local engine on this phone. If a plugin with the same name is already installed, the import is rejected rather than overwriting it.

When connected to a remote host, the app doesn’t upload plugin packages from your phone. If the host can access the file, you can install it there using DSH tools.

## Turn on or off, settings, update and uninstall

- **Enable**: use the switch in the Installed list, or in the plugin's details. Some plugins need an engine restart.
- **Settings**: if a plugin has settings, open them from its details once it's enabled; see Edit plugin settings in the app below. Some plugins also add rows under Plugins on the Settings page.
- **Update**: in the plugin's market details, tap the update button. Updating uninstalls the old version first; if the new one fails to install, the plugin is left uninstalled and you can retry. The running engine keeps the old version until it restarts: on the local engine, a finished update shows **Engine restart needed**, where you can tap **Restart engine** right away or **Later**; on a remote host, you're told to restart DSH on that computer.
- **Uninstall**: in the details, tap **Uninstall** and confirm; you can tap **Undo** on the notice within 4 seconds, and leaving the app uninstalls it at once. The plugin is removed from the host; its data and settings are kept. Sometimes an engine restart is needed to remove it fully.
- **DSH official** components can be turned on or off but not uninstalled, and the switch applies to every chat on that host.

Over DSH Remote, plugins can only be turned on or off. To install or uninstall, tap **Get install command** or **Get uninstall command** and run it on that computer. Plugins can't be installed or uninstalled in Safe mode.

## Connectors & MCP

Select the Host running the chat. It stores the MCP configuration and agent grants.

- In the TUI, type `/pua:mcp` or choose F2 → Menu → MCP. Under Servers and agent access, pick a service marked PUA, check the agent and select Save. To add a server, choose + Add MCP server → Online directory or enter the configuration manually.
<!-- nav: desktopAgents -->
- On desktop, open `Agents` in the sidebar.
<!-- nav: commonSettings,agentsTitle -->
- On Android, open `Settings › Agents`.

<!-- nav: connectorsTitle,mcpManageAll -->
On the Agents page, choose `Connectors & MCP › Manage`.

On desktop and Android, choose a server in **MCP access**, check the agent and select **Save**. To add a server, switch to **Add MCP** on the same page. For **Official connectors**, select the connector under Manage, enable it, sign in and grant access. In the TUI choose Official connectors → connector → Agent access.

Once a server is installed and granted, the current chat can use `pua_mcp` immediately. Ask the agent to use `mcp_list`, `mcp_tools` and `mcp_call`. Revocation blocks subsequent calls. If the native list needs refreshing, choose ↻ Reload or **Reload native tools** when the chat is idle. This reconnects the same chat and preserves its history. Dedicated tools such as phone control require the native list.

To delegate an access change, specify the server, recipients and action. For example, “Use `pua_mcp` to grant Codex and Antigravity access to notes.” Both `mcp_grant` and `mcp_revoke` affect all workspaces on the current Host. Open **Agent grant policy** under Servers and agent access in the TUI or Manage on desktop and Android. Ask confirms each request by default. Off reserves changes for users. Allow lets any agent grant or revoke access without confirmation, including granting itself access to private servers. This setting is independent of Full Access.

Process sharing only controls whether authorized chats reuse one instance. TUI entries marked Native come from a CLI. Confirming a move backs up the file, removes the original entry and grants the source agent access across all workspaces on this Host.

You can ask an agent to “Use `pua_mcp` to check for this server, then search for and install it if missing.” `mcp_list` only lists servers granted to that agent. Check offline services before taking further action. For loopback HTTP endpoints, check **Local service** on that Host. Enter credentials only in PUA and keep them out of chat.

## Edit plugin settings in the app

Enable the plugin, then open **Settings** in its details. When the plugin supplies supported settings, the app shows switches, choices, text or number inputs directly, without switching to the web. Some changes take effect at once. If the page shows **Unsaved**, tap **Save** at the bottom and wait for **Applied**. For fields that need typing, tap **Done** in the sheet, then check whether the page still shows **Unsaved**. These changes apply to the plugin on the current host.

Some items can only be edited on the web. Their rows say **Edit this item on the web**; tap one to open the plugin's web settings. Other supported items on the same page remain editable in the app. If the plugin has no usable native settings page, follow its entry to the web interface.

Locked settings, read-only hosts and disconnected hosts can't be edited. If a save fails, check the reason shown on the page and try again. If DSH Web can't be opened over DSH Remote, make the change in DSH Web on that computer.

## Native UI

Plugins with a native UI can appear in these places:

- **Composer buttons**: capsules above the composer. Tapping one fills in the composer or runs an action; it never sends on its own.
- **Status line**: a live line above the capsules; several plugins take turns. Tap it to open the plugin's panel or run its action.
- **Message menu**: touch and hold an AI reply; plugin actions are below, grouped by plugin.
- **Panels**: on the **Plugins** tab of chat details, and in the Plugins group of All features.
- **Plus panel tools**: a plugin's tools in the composer's plus panel.
- **Chat actions**: actions on this chat in the side panel's **Info**, with the plugin's name on the right.
- **Turn notes**: a few words at the end of a reply's footnote.

Turn off any of these places in the plugin's details. To turn off the whole plugin, use **Enable**. Tap **Native UI** to see how it's running and any problems.

The first time a plugin reads your draft, clipboard or a reply, it asks first. It reads only after you tap **Allow**, and only when you tap it. Once allowed, it can't be revoked separately; turn off that place or the plugin instead.

The native UI needs the PUA bridge on the host: this phone's engine has it built in, remote hosts usually don't, and it never shows over DSH Remote.

## PUA market

The plugin market has two independent views that load without blocking each other: **PUA Market** and **Community**. Both support search, **Sort** (**Default**, **Trending**, **Most installed**, **Most liked**, **Newest**), category filtering, and multi-select **Tags**:

- **PUA Market** (default): lists every plugin in the official index, with **All**, **Official**, and **Made for PUA** scope filters and **Submit a plugin** at the bottom. The official index is cached locally for 6 hours; pull down to revalidate immediately.
- **Community**: uses **DSH Market Pro** by default (an open-source MIT third-party catalog maintained by Bruce Van — not affiliated with DeepSeek or PUA, and listing does not imply a security review). It offers clear categories, CDN mirror fallbacks, local caching, and both npm and Git sources (Git-sourced installs require GitHub access). You can switch to **dshfind** with one tap (broader npm coverage, though direct access from mainland China may be blocked); if a community source fails to load, **PUA Market** stays usable and you can tap **Switch source**.

When a package appears in both views, the official index's checked, pinned version takes precedence. Cards show install and like counts once available. Details let you tap **Like** at the top, and display installs, **Tags**, **PUA features** (such as **Native slots**, **Native cards**, **Media generation**, and **Native settings**), risk flags, **Community impressions**, minimum app version, screenshots, and localized descriptions. Liking and picking up to 2 tags under **Community impressions** (**Reliable**, **Well adapted**, **Useful**, **Polished**, **Fun**, **Great look**) need no sign-in—they are signed with an anonymous key generated on this device. Risk flags describe capabilities rather than a guarantee of safety; medium- and high-risk installations ask for confirmation.

Before installation or an update, the app compares the declared digest with npm registry metadata. An unavailable or mismatching digest stops the operation before removing an old version. This does not verify the bytes eventually downloaded by the host; that requires host protocol support. Changing host or connection invalidates pending consent. Withdrawn installed versions show a warning. When **Send anonymous usage stats** is on, a finished install reports one anonymous, deduplicated install count in the background without blocking the install.

Share a plugin page from its details (the web landing page also displays install and like counts when available). Opening a shared link leads to the matching details so you can choose the installation host.

To generate images or videos, connect to the target host and install and configure a suitable plugin in the plugin manager.
