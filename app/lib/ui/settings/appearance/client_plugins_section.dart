import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/client_plugins.dart';
import '../../../state/appearance_state.dart';
import '../../common/app_dialog.dart';
import '../../common/brief_notice.dart';
import '../../common/list_page_row.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../settings_widgets.dart';

final clientPluginPickerProvider = Provider<Future<String?> Function()>(
  (ref) => () async {
    final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['json']);
    if (file == null) return null;
    return utf8.decoder.bind(file.readAsByteStream()).join();
  },
);

class ClientPluginsSection extends ConsumerStatefulWidget {
  const ClientPluginsSection({super.key});

  @override
  ConsumerState<ClientPluginsSection> createState() => _ClientPluginsSectionState();
}

class _ClientPluginsSectionState extends ConsumerState<ClientPluginsSection> {
  bool _busy = false;

  Future<void> _remove(ClientPlugin plugin) async {
    final l = context.l10n;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.clientPluginsRemove),
        content: Text('${plugin.name} (${plugin.id})\n\n${l.clientPluginsRemoveHint}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l.commonCancel)),
          TextButton(
            key: const ValueKey('client-remove-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.commonDelete, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _update((_) => ref.read(appearanceProvider.notifier).removeClientPlugin(plugin), refresh: false);
  }

  Future<void> _update(Future<void> Function(ClientPluginStore) action, {bool refresh = true}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(ref.read(clientPluginStoreProvider));
      if (mounted && refresh) ref.invalidate(clientPluginCatalogProvider);
    } catch (error) {
      if (!mounted) return;
      final l = context.l10n;
      showBriefNotice(context, switch (error) {
        ClientPluginProblem.duplicate => l.clientPluginsDuplicate,
        ClientPluginProblem.changed => l.clientPluginsChanged,
        ClientPluginProblem.invalid || FormatException() => l.clientPluginsInvalid,
        _ => l.clientPluginsStorage,
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final catalog = ref.watch(clientPluginCatalogProvider);
    final plugins = ref.watch(clientPluginsProvider);
    final appearance = ref.watch(appearanceProvider);
    final controller = ref.read(appearanceProvider.notifier);
    return SettingsSection(
      title: l.clientPluginsTitle,
      footer: Text(l.clientPluginsHint),
      children: [
        ListPageRow(
          icon: AppIcons.download,
          title: l.clientPluginsImport,
          subtitle: catalog.hasError ? l.clientPluginsStorage : null,
          onTap: _busy
              ? null
              : () => _update((store) async {
                  final source = await ref.read(clientPluginPickerProvider)();
                  if (source != null) await store.install(source);
                }),
          trailing: IconButton(
            key: const ValueKey('client-plugins-refresh'),
            tooltip: l.pluginsRefresh,
            icon: const Icon(AppIcons.refresh),
            onPressed: _busy ? null : () => ref.invalidate(clientPluginCatalogProvider),
          ),
        ),
        for (final plugin in [...plugins.installed.values, ...plugins.pending.values])
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(plugin.name, style: settingsTitleStyle(context)),
                          Text(plugin.id, style: Theme.of(context).textTheme.bodySmall),
                        ],
                      ),
                    ),
                    if (plugins.removable.contains(plugin.id))
                      IconButton(
                        key: ValueKey('client-remove-${plugin.id}'),
                        tooltip: l.clientPluginsRemove,
                        icon: const Icon(AppIcons.delete),
                        onPressed: _busy ? null : () => _remove(plugin),
                      ),
                  ],
                ),
                if (plugins.pending.containsKey(plugin.id))
                  Text(
                    [
                      l.botsWaitingDependencies,
                      ...plugin.dependencies.where((id) => !plugins.installed.containsKey(id)),
                    ].join(' · '),
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                else
                  Wrap(
                    spacing: 8,
                    children: [
                      if (plugin.colors.isNotEmpty)
                        FilterChip(
                          key: ValueKey('client-theme-${plugin.id}'),
                          label: Text(l.pluginsTheme),
                          selected: appearance.themePackId == plugin.themeId,
                          onSelected: (on) => ThemeRevealHost.run(
                            context,
                            () => controller.selectThemePack(on ? plugin.themeId : null),
                          ),
                        ),
                      if (plugin.hasIcons)
                        FilterChip(
                          key: ValueKey('client-icons-${plugin.id}'),
                          label: Text(l.clientPluginsIcons),
                          selected: appearance.iconPluginId == plugin.id,
                          onSelected: (on) => controller.selectIconPlugin(on ? plugin.id : null),
                        ),
                      if (plugin.hasMarkdown)
                        FilterChip(
                          key: ValueKey('client-markdown-${plugin.id}'),
                          label: const Text('Markdown'),
                          tooltip: [
                            for (final e in plugin.fences.entries) '${e.key} → ${e.value}',
                            for (final e in plugin.renderers.entries) '${e.key} → ${e.value['target']}',
                          ].join('\n'),
                          selected: !plugins.disabledFences.contains(plugin.id),
                          onSelected: _busy ? null : (on) => _update((store) => store.setFencesEnabled(plugin.id, on)),
                        ),
                    ],
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
