import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/connection_state.dart';
import '../../state/host_projection.dart';
import '../../state/hosts_state.dart';
import '../common/app_dialog.dart';
import '../theme/app_icons.dart';

final currentHostNameProvider = Provider.autoDispose<String?>((ref) {
  return ref.watch(hostNameProvider(ref.watch(activeHostProvider)));
});

class HostNameAction extends ConsumerWidget {
  const HostNameAction({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final client = ref.watch(chatConnectionProvider.select((c) => c?.client));
    final data = ref.watch(hostProjectionProvider).value?.data;
    final name = data?['hostName'];
    final system = data?['hostname'];
    if (client == null || name is! String || system is! String) return const SizedBox.shrink();
    final host = ref.watch(activeHostProvider);
    final ssh = host.kind == HostKind.ssh ? ref.watch(hostsProvider).sshById(host.id) : null;
    return IconButton(
      key: const ValueKey('host-name'),
      icon: const Icon(AppIcons.rename),
      tooltip: context.l10n.puaHostName,
      onPressed: () => showAppDialog<void>(
        context: context,
        builder: (_) => _HostNameDialog(
          name: name,
          system: system,
          alias: ssh?.auth == SshAuthMethod.openSsh ? ssh?.host : ssh?.name,
          client: client,
        ),
      ),
    );
  }
}

class _HostNameDialog extends StatefulWidget {
  const _HostNameDialog({required this.name, required this.system, required this.alias, required this.client});

  final String name;
  final String system;
  final String? alias;
  final DshClient client;

  @override
  State<_HostNameDialog> createState() => _HostNameDialogState();
}

class _HostNameDialogState extends State<_HostNameDialog> {
  late final _text = TextEditingController(text: widget.name == widget.system ? '' : widget.name);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final channel = widget.client.openAgentChannel();
      try {
        await channel.request('host-name', {'name': _text.text.trim()});
      } finally {
        await channel.dispose();
      }
      if (mounted) Navigator.pop(context);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.puaHostName),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${l10n.hostSystemName} · ${widget.system}'),
          if (widget.alias case final alias?) Text('${l10n.sshConnectionAlias} · $alias'),
          const SizedBox(height: 16),
          TextField(
            controller: _text,
            enabled: !_saving,
            autofocus: true,
            maxLength: 64,
            decoration: InputDecoration(
              hintText: widget.system,
              helperText: l10n.hostNameHint,
              helperMaxLines: 4,
              errorText: _error,
              errorMaxLines: 4,
              suffixIcon: IconButton(
                icon: const Icon(AppIcons.history),
                tooltip: l10n.hostNameReset,
                onPressed: _saving ? null : _text.clear,
              ),
            ),
            onSubmitted: (_) => _save(),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(l10n.commonCancel)),
        FilledButton(onPressed: _saving ? null : _save, child: Text(l10n.commonSave)),
      ],
    );
  }
}
