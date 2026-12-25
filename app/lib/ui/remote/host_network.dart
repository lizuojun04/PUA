import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';

class HostNetworkAction extends StatelessWidget {
  const HostNetworkAction({super.key, required this.client, required this.label});
  final DshClient client;
  final String label;

  @override
  Widget build(BuildContext context) => GlassIconButton(
    icon: AppIcons.web,
    tooltip: context.l10n.hostNetworkTitle,
    onPressed: () => showDialog<void>(
      context: context,
      builder: (_) => HostNetworkDialog(client: client, label: label),
    ),
  );
}

class HostNetworkDialog extends StatefulWidget {
  const HostNetworkDialog({super.key, required this.client, required this.label});
  final DshClient client;
  final String label;

  @override
  State<HostNetworkDialog> createState() => _HostNetworkDialogState();
}

class _HostNetworkDialogState extends State<HostNetworkDialog> {
  final fields = {
    for (final key in ['httpProxy', 'httpsProxy', 'socksProxy', 'noProxy']) key: TextEditingController(),
  };
  String? mode;
  String? error;
  String status = '';
  bool pending = true;

  @override
  void initState() {
    super.initState();
    unawaited(run('read'));
  }

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> run(String action) async {
    setState(() {
      pending = true;
      error = null;
    });
    final channel = widget.client.openAgentChannel();
    try {
      final data = await channel.request('network', {
        'action': action,
        if (action == 'apply')
          'settings': {'mode': mode, for (final entry in fields.entries) entry.key: entry.value.text.trim()},
      }) as Map;
      if (!mounted) return;
      final settings = data['settings'] as Map;
      final state = data['status'] as Map;
      if (action == 'read') {
        mode = settings['mode'] as String;
        for (final entry in fields.entries) {
          entry.value.text = settings[entry.key] as String? ?? '';
        }
      }
      if (action == 'apply' && state['error'] == null) {
        Navigator.pop(context);
        return;
      }
      status = [
        state['error'] ?? (state['proxy'] == true ? context.l10n.hostProxyReady : context.l10n.hostDirect),
        for (final row in data['checks'] as List? ?? []) "${row['name']} · ${row['result']} · ${row['ms']} ms",
      ].join('\n');
    } catch (e) {
      error = e.toString();
    } finally {
      unawaited(channel.dispose());
      if (mounted) setState(() => pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return AlertDialog(
      title: Text('${t.hostNetworkTitle} · ${widget.label}'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (mode != null)
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'auto', label: Text(t.hostAuto)),
                  ButtonSegment(value: 'manual', label: Text(t.hostManual)),
                  ButtonSegment(value: 'direct', label: Text(t.hostDirect)),
                ],
                selected: {mode!},
                showSelectedIcon: false,
                onSelectionChanged: pending ? null : (s) => setState(() => mode = s.single),
              ),
            if (mode == 'manual')
              for (final entry in fields.entries)
                TextField(
                  enabled: !pending,
                  controller: entry.value,
                  decoration: InputDecoration(
                    labelText: switch (entry.key) {
                      'httpProxy' => 'HTTP',
                      'httpsProxy' => 'HTTPS',
                      'socksProxy' => 'SOCKS5 · ALL_PROXY',
                      _ => 'NO_PROXY',
                    },
                    hintText: switch (entry.key) {
                      'httpProxy' => 'http://127.0.0.1:7890',
                      'httpsProxy' => t.hostSameProxy,
                      'socksProxy' => 'socks5h://127.0.0.1:7890',
                      _ => 'localhost,127.0.0.1,::1',
                    },
                  ),
                ),
            const SizedBox(height: 12),
            if (pending)
              const LinearProgressIndicator()
            else if (error != null)
              Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error))
            else
              Text(status),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t.commonClose)),
        TextButton(onPressed: pending ? null : () => run(mode == null ? 'read' : 'test'), child: Text(t.hostTestSaved)),
        FilledButton(onPressed: pending || mode == null ? null : () => run('apply'), child: Text(t.commonSave)),
      ],
    );
  }
}
