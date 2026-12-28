import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../remote/host_hive_links.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../../state/host_projection.dart';
import '../common/app_dialog.dart';
import '../theme/app_icons.dart';

Future<void> showHostHiveLinks(BuildContext context, HostRef host) =>
    showAppDialog<void>(context: context, builder: (_) => _Links(host));

class _Links extends ConsumerStatefulWidget {
  const _Links(this.host);
  final HostRef host;
  @override
  ConsumerState<_Links> createState() => _LinksState();
}

class _LinksState extends ConsumerState<_Links> {
  Map<String, HostHiveLink> links = {};
  bool busy = false, failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(refresh());
  }

  Future<void> refresh([String? alias, bool enabled = false]) async {
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final client = ref.read(remoteConnectionProvider(widget.host)).value?.client;
      if (client == null) throw StateError('disconnected');
      links = await hostHiveLinks(client.connection, alias: alias, enabled: enabled);
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(remoteConnectionProvider(widget.host)).value?.client;
    if (client != null) {
      ref.listen(
        clientProjectionProvider(client).select((v) => (v.value?.data['boot'], v.value?.data['directoryRevision'])),
        (_, next) {
          if (next.$1 != null && !busy) unawaited(refresh());
        },
      );
    }
    final l = context.l10n;
    final host = ref.watch(hostNameProvider(widget.host)) ?? widget.host.id;
    return AlertDialog(
      title: Text('${l.puaHiveLinks} · $host'),
      content: SizedBox(
        width: 460,
        child: ListView(
          shrinkWrap: true,
          children: [
            Text(l.puaHiveLinksAbout),
            const SizedBox(height: 12),
            if (busy) const LinearProgressIndicator(),
            if (failed) Text(l.puaHiveLinksFailed, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (links.isEmpty && !failed && !busy) Text(l.puaHiveLinksEmpty),
            for (final entry in links.entries)
              SwitchListTile.adaptive(
                title: Text(entry.value.name),
                subtitle: entry.key == entry.value.name ? null : Text('SSH · ${entry.key}'),
                contentPadding: EdgeInsets.zero,
                value: entry.value.linked,
                onChanged: busy ? null : (enabled) => refresh(entry.key, enabled),
              ),
          ],
        ),
      ),
      actions: [
        IconButton(onPressed: busy ? null : refresh, icon: const Icon(AppIcons.refresh), tooltip: l.commonRetry),
        TextButton(onPressed: Navigator.of(context).pop, child: Text(l.commonClose)),
      ],
    );
  }
}
