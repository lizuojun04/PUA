import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../workspace/text_prompt.dart';

Future<void> showNativePlugins(BuildContext context, DshClient client, AgentBackendInfo backend) async {
  final title = '${backend.label} · ${context.l10n.agentNativePlugins}';
  final l10n = context.l10n;
  String label(String action) => switch (action) {
    'list' => l10n.agentPluginList,
    'install' => l10n.commonInstall,
    'uninstall' => l10n.pluginsUninstall,
    'enable' => l10n.commonEnable,
    'disable' => l10n.agentPluginDisable,
    'update' => l10n.commonUpdate,
    'validate' => l10n.agentPluginValidate,
    'import' => l10n.agentPluginImport,
    'marketplace-add' => l10n.agentPluginAddMarket,
    'marketplace-remove' => l10n.agentPluginRemoveMarket,
    'marketplace-list' => l10n.agentPluginListMarkets,
    'marketplace-update' => l10n.agentPluginUpdateMarket,
    _ => action,
  };
  final action = await showDialog<({String id, bool needsTarget})>(
    context: context,
    builder: (sheet) => SimpleDialog(
      title: Text(title),
      children: [
        for (final verb in backend.features.nativePlugins)
          SimpleDialogOption(onPressed: () => Navigator.pop(sheet, verb), child: Text(label(verb.id))),
      ],
    ),
  );
  if (action == null || !context.mounted) return;
  final name = label(action.id);
  String? target;
  if (action.needsTarget) {
    target = (await showTextPrompt(context, title: '$title · $name', mono: true, confirm: name))?.trim();
    if (target == null || target.isEmpty || !context.mounted) return;
  }
  final result = client.nativePlugin(backend.id, action.id, target: target);
  await showDialog<void>(
    context: context,
    builder: (sheet) => AlertDialog(
      title: Text('$title · $name'),
      content: FutureBuilder<String>(
        future: result,
        builder: (_, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) return const LinearProgressIndicator();
          final text = snapshot.hasError ? snapshot.error.toString() : snapshot.data!;
          return SingleChildScrollView(child: SelectableText(text.isEmpty ? '✓' : text));
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(sheet),
          child: Text(MaterialLocalizations.of(sheet).closeButtonLabel),
        ),
      ],
    ),
  );
}
