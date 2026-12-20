// Opening the terminal from anywhere, the same way: from a DSH chat, an
// external agent's chat, or a place that shows a command to run on the Host.

import 'dart:async';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/sessions_state.dart';
import '../../state/terminal_state.dart';
import '../../state/hosts_state.dart';
import '../common/app_dialog.dart';
import '../theme/app_icons.dart';
import 'terminal_page.dart';

/// [path] as one word for a POSIX shell.
String shellQuoted(String path) => "'${path.replaceAll("'", r"'\''")}'";

/// Opens the terminal: in [cwd] when given, with [command] typed but not run
/// (the person presses Enter). In a DSH chat ([sessionId]) it is that chat's
/// terminal. Outside one it is the Host's own, started in [cwd]; a Host
/// without those lends the terminal of the DSH chat last open on it (or of a
/// new one), and `cd` is typed to get to [cwd].
Future<void> openTerminal(
  BuildContext context,
  WidgetRef ref, {
  String? sessionId,
  String? cwd,
  String? command,
}) async {
  final navigator = Navigator.of(context);

  final folder = cwd == null || cwd.isEmpty ? null : cwd;
  final typed = command == null || command.isEmpty ? null : command;
  final host = ref.read(activeHostProvider);
  final ssh = host.kind == HostKind.ssh ? ref.read(hostsProvider).sshById(host.id) : null;
  final system = ssh?.auth == SshAuthMethod.openSsh && ssh?.dshMode == SshDshMode.pua;
  if (sessionId == null && Platform.isLinux && (host.isThisComputer || system)) {
    // AgentHub-only hosts don't have a DSH PTY. Never execute supplied text.
    if (typed != null) {
      final copy = await showAppDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(appL10n.botsTerminal),
          content: SelectableText(typed),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: Text(appL10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(appL10n.commonCopy)),
          ],
        ),
      );
      if (copy != true) return;
      await Clipboard.setData(ClipboardData(text: typed));
    }
    final opened = await launchLinuxTerminal(system ? null : folder, alias: system ? ssh!.host : null);
    if (!opened && navigator.mounted) await terminalUnavailable(navigator.context);
    return;
  }
  if (sessionId == null) {
    final onHost = await ref.read(hostTerminalsProvider.future).catchError((Object _) => false);
    if (!navigator.mounted) return;
    if (onHost) {
      unawaited(navigator.push(TerminalPage.route(hostTerminalOwner, input: typed, cwd: folder)));
      return;
    }
  }
  var owner = sessionId ?? ref.read(currentSessionProvider);
  if (owner == null) {
    try {
      owner = await ref.read(sessionsProvider.notifier).create();
    } catch (_) {
      if (navigator.mounted) await terminalUnavailable(navigator.context);
      return;
    }
  }
  if (!navigator.mounted) return;
  final input = [if (folder != null) 'cd ${shellQuoted(folder)}\n', ?typed].join();
  unawaited(navigator.push(TerminalPage.route(owner, input: input.isEmpty ? null : input)));
}

Future<bool> launchLinuxTerminal(String? cwd, {List<String>? programs, String? alias}) async {
  final env = {...Platform.environment}
    ..remove('LD_LIBRARY_PATH')
    ..remove('APPIMAGE')
    ..remove('APPDIR');
  if (cwd != null) env['PWD'] = cwd;
  final terminals =
      programs ??
      [
        ?env['TERMINAL'],
        'xdg-terminal-exec',
        'kitty',
        'x-terminal-emulator',
        'gnome-terminal',
        'konsole',
        'alacritty',
        'xfce4-terminal',
        'foot',
        'xterm',
      ];
  for (final terminal in terminals.toSet()) {
    try {
      final process = await Process.start(
        terminal,
        alias == null
            ? const []
            : [
                if (terminal.endsWith('gnome-terminal'))
                  '--'
                else if (!['kitty', 'foot', 'xdg-terminal-exec'].contains(terminal.split('/').last))
                  '-e',
                'ssh',
                '-t',
                '-oStrictHostKeyChecking=yes',
                '--',
                alias,
                r'tmux attach -t "=pua" || "$HOME/.pua/bin/pua" tui',
              ],
        workingDirectory: cwd,
        environment: env,
        includeParentEnvironment: false,
      );
      unawaited(process.stdin.close());
      unawaited(process.stdout.drain<void>());
      unawaited(process.stderr.drain<void>());
      // Some launchers hand off to another process and quit immediately.
      if (await process.exitCode.timeout(const Duration(milliseconds: 450), onTimeout: () => 0) == 0) return true;
    } on ProcessException {
      continue;
    }
  }
  return false;
}

Future<void> terminalUnavailable(BuildContext context) => showAppDialog<void>(
  context: context,
  builder: (dialog) => Dialog(
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 10, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(AppIcons.terminal, color: Theme.of(dialog).colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(child: Text(appL10n.botsTerminal, style: Theme.of(dialog).textTheme.titleMedium)),
                IconButton(
                  tooltip: appL10n.commonClose,
                  icon: const Icon(AppIcons.close, size: 19),
                  onPressed: () => Navigator.pop(dialog),
                ),
              ],
            ),
            Padding(padding: const EdgeInsets.only(right: 10, top: 4), child: Text(appL10n.terminalOpenFailed)),
          ],
        ),
      ),
    ),
  ),
);
