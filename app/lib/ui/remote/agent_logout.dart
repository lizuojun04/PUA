import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/model_channels_state.dart';
import '../common/list_page_row.dart';
import '../theme/app_icons.dart';
import 'agent_sign_in_page.dart' show AgentRowSpinner;

class AgentLogoutRow extends ConsumerStatefulWidget {
  const AgentLogoutRow({super.key, required this.backend});
  final AgentBackendInfo backend;

  @override
  ConsumerState<AgentLogoutRow> createState() => _AgentLogoutRowState();
}

class _AgentLogoutRowState extends ConsumerState<AgentLogoutRow> {
  bool _busy = false;

  Future<void> _logout() async {
    final connection = ref.read(chatConnectionProvider);
    if (connection == null) return;
    final backend = widget.backend;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    bool current() => mounted && identical(connection, ref.read(chatConnectionProvider));
    setState(() => _busy = true);
    final channel = connection.client.openAgentChannel();
    try {
      AgentAuthProvider? provider;
      if (backend.features.logout == 'provider') {
        final view = await channel.backendAuthStatus(backend.id);
        if (!current()) return;
        final accounts = view.providers.where((p) => p.ready && p.via == 'oauth');
        if (accounts.isEmpty) {
          messenger.showSnackBar(SnackBar(content: Text(l10n.agentNoAccount)));
          return;
        }
        if (!mounted) return;
        provider = await showDialog<AgentAuthProvider>(
          context: context,
          builder: (dialog) => SimpleDialog(
            title: Text(l10n.agentLogout),
            children: [
              for (final account in accounts)
                SimpleDialogOption(onPressed: () => Navigator.pop(dialog, account), child: Text(account.name)),
            ],
          ),
        );
        if (provider == null) return;
      }
      if (!mounted || !current()) return;
      final target = provider?.name ?? backend.label;
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text('${l10n.agentLogout} · $target'),
          content: Text(
            [
              l10n.agentLogoutHint,
              if (backend.features.logoutNotice == 'sharedSecrets') l10n.agentLogoutSecrets,
            ].join('\n\n'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.agentLogout)),
          ],
        ),
      );
      if (ok != true || !current()) return;
      await channel.logoutBackend(backend.id, provider: provider?.id);
      if (!current()) return;
      ref.read(agentBackendsRefreshProvider.notifier).refresh();
      ref.invalidate(modelChannelsProvider);
      messenger.showSnackBar(SnackBar(content: Text('${l10n.agentSignedOut} · $target')));
    } on DshException catch (error) {
      if (current()) messenger.showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      unawaited(channel.dispose());
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListPageRow(
    key: const ValueKey('agent-logout'),
    icon: AppIcons.logout,
    title: context.l10n.agentLogout,
    trailing: _busy ? const AgentRowSpinner() : null,
    chevron: false,
    onTap: _busy ? null : () => unawaited(_logout()),
  );
}
