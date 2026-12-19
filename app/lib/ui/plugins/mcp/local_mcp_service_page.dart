import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/agent_mcp_access.dart';
import '../../../state/mobile_runtime.dart';
import '../../providers/provider_widgets.dart' show FormFieldBlock, FormFieldGroup;
import '../../settings/settings_widgets.dart';
import '../../shell/page_frame.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

class LocalMcpServicePage extends StatefulWidget {
  const LocalMcpServicePage({super.key, required this.runtime, required this.server, required this.onSaved});
  final MobileRuntime runtime;
  final AgentMcpAccess server;
  final ValueChanged<bool> onSaved;

  @override
  State<LocalMcpServicePage> createState() => _LocalMcpServicePageState();
}

class _LocalMcpServicePageState extends State<LocalMcpServicePage> {
  final command = TextEditingController();
  final cwd = TextEditingController();
  final args = TextEditingController();
  final env = TextEditingController();
  bool busy = true;
  bool enabled = false;
  bool? listening;
  String? message;
  bool failed = false;

  Map<String, Object?> get target => {'name': widget.server.name, 'revision': widget.server.revision};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final field in [command, cwd, args, env]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await widget.runtime.request('mcp-service', target);
      if (!mounted) return;
      command.text = data['command'] as String;
      cwd.text = data['cwd'] as String;
      args.text = (data['args'] as List).join('\n');
      env.text = (data['env'] as Map).entries.map((e) => '${e.key}=${e.value}').join('\n');
      enabled = data['enabled'] == true;
      listening = data['online'] == true;
    } catch (error) {
      if (mounted) _error(error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _error(Object error) {
    final l10n = context.l10n;
    failed = true;
    message = switch (error) {
      StateError(message: 'mcp-conflict') => l10n.mcpChangedElsewhere,
      StateError(message: 'mcp-launch-failed') => l10n.mcpLocalLaunchError,
      StateError(message: 'mcp-invalid') || FormatException() => l10n.mcpLocalInvalid,
      _ => l10n.commonFailedTryAgain,
    };
  }

  Map<String, Object> _launch() {
    final values = <String, String>{};
    for (final line in const LineSplitter().convert(env.text)) {
      if (line.trim().isEmpty) continue;
      final split = line.indexOf('=');
      if (split < 1) throw const FormatException();
      final key = line.substring(0, split).trim();
      if (values.containsKey(key)) throw const FormatException();
      values[key] = line.substring(split + 1);
    }
    return {
      'command': command.text.trim(),
      'cwd': cwd.text.trim(),
      'args': const LineSplitter().convert(args.text),
      'env': values,
    };
  }

  Future<void> _save() async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final data = await widget.runtime.request('mcp-service', {...target, 'launch': enabled ? _launch() : null});
      if (!mounted) return;
      widget.onSaved(data['enabled'] == true);
      final l10n = context.l10n;
      failed = enabled && !const {'online', 'unassigned'}.contains(data['status']);
      message = !enabled
          ? l10n.commonSaved
          : switch (data['status']) {
              'online' => '${l10n.mcpLocalReady} · ${data['count']}',
              'unassigned' => l10n.mcpLocalUnassigned,
              _ => '${l10n.mcpLocalCheckFailed} (${data['status']})',
            };
    } catch (error) {
      if (mounted) _error(error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    Widget field(String label, TextEditingController controller, [String? helper]) => FormFieldBlock(
      label: label,
      helper: helper,
      child: TextField(
        controller: controller,
        enabled: !busy,
        autocorrect: false,
        enableSuggestions: false,
        maxLines: null,
        textInputAction: helper == null ? TextInputAction.next : TextInputAction.newline,
        style: AppType.mono(size: 15, color: colors.onSurface, height: 1.4),
      ),
    );
    return AppPage.list(
      title: l10n.mcpLocalService,
      subtitle: Text(widget.server.name),
      children: [
        if (listening != null) ...[
          SettingsSection(
            footer: Text(l10n.mcpLocalHint),
            children: [
              SettingsSwitchTile(
                icon: AppIcons.power,
                title: l10n.mcpLocalEnabled,
                value: enabled,
                onChanged: busy
                    ? null
                    : (value) => setState(() {
                        enabled = value;
                        message = null;
                      }),
              ),
            ],
          ),
          if (enabled)
            SettingsSection(
              footer: Text(l10n.mcpLocalTrust),
              children: [
                FormFieldGroup(
                  children: [
                    field(l10n.mcpLocalCommand, command),
                    field(l10n.mcpCwd, cwd),
                    field(l10n.mcpArgs, args, l10n.mcpArgLines),
                    field(l10n.mcpEnv, env, l10n.mcpEnvLines),
                  ],
                ),
              ],
            ),
        ],
        if (busy)
          const Center(child: CircularProgressIndicator())
        else ...[
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              message ?? (listening == true ? l10n.mcpLocalPortOpen : l10n.mcpLocalPortClosed),
              textAlign: TextAlign.center,
              style: TextStyle(color: message != null && failed ? colors.error : colors.onSurfaceVariant),
            ),
          ),
          FilledButton(
            onPressed: listening == null
                ? () {
                    setState(() => busy = true);
                    _load();
                  }
                : _save,
            child: Text(
              listening == null
                  ? l10n.commonRetry
                  : enabled
                  ? l10n.mcpLocalSave
                  : l10n.commonSave,
            ),
          ),
        ],
      ],
    );
  }
}
