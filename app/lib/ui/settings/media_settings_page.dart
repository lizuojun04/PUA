import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/engine_settings_state.dart';
import '../../state/connection_state.dart';
import '../../state/media_generation.dart';
import '../../state/hosts_state.dart';
import '../../state/plugins_state.dart';
import '../common/app_sheet.dart';
import '../common/empty_view.dart';
import '../plugins/plugin_actions.dart' show installMarketEntry;
import '../plugins/plugin_detail_sheet.dart' show showMarketPluginSheet;
import '../plugins/plugin_widgets.dart' show PluginInstallProgress;
import '../plugins/plugins_screen.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'media/media_settings_home.dart';

class MediaSettingsPage extends ConsumerWidget {
  const MediaSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final namespaces = ref.watch(engineSettingsProvider.select((s) => s.value?.namespaces));
    final ns =
        (namespaces == null ? null : mediaNamespacesOf(namespaces).firstOrNull) ??
        mediaSettingsNamespaces.where((n) => namespaces?.containsKey(n) ?? false).firstOrNull;
    final plugin = ref.watch(mediaPluginProvider);
    if (ns != null) return MediaSettingsHomePage(ns: ns);
    if (namespaces == null && plugin == MediaPluginState.ready) {
      return MediaSettingsHomePage(ns: mediaSettingsNamespaces.first);
    }
    return AppPage.list(title: l10n.mediaSettingsTitle, children: const [SizedBox(height: 48), MediaInstallPrompt()]);
  }
}

class MediaInstallPrompt extends ConsumerWidget {
  const MediaInstallPrompt({super.key, this.compact = false, this.onInstalled});

  final bool compact;

  final VoidCallback? onInstalled;

  Future<void> _install(BuildContext context, WidgetRef ref, MarketEntry? entry) async {
    final listed =
        ref
            .read(installedPluginsProvider)
            .value
            ?.any((b) => isMediaPluginName(b.name) && (b.installed || b.availability == 'profile')) ??
        false;
    if (entry == null || listed) {
      await openMediaPluginMarket(context, tab: listed ? PluginsTab.installed : PluginsTab.market);
      return;
    }
    final host = ref.read(pluginHostProvider);
    if (host == null || !host.canInstall || marketNeedsApp(entry, ref.read(appVersionProvider)) != null) {
      await showMarketPluginSheet(context, entry);
      return;
    }
    final container = ProviderScope.containerOf(context, listen: false);
    final originHost = container.read(activeHostProvider);
    final route = ModalRoute.of(context);
    var retired = false;
    final hostChanges = container.listen(activeHostProvider, (_, next) {
      if (next != originHost) retired = true;
    });
    final connectionChanges = container.listen(activeConnectionProvider, (_, next) {
      final client = next.value?.client;
      if (client != null && !identical(client, host.client)) retired = true;
    });
    try {
      final job = await installMarketEntry(context, entry);
      if (job?.phase == PluginInstallPhase.succeeded &&
          context.mounted &&
          !retired &&
          container.read(activeHostProvider) == originHost &&
          identical(container.read(activeConnectionProvider).value?.client, host.client) &&
          route?.isCurrent == true) {
        onInstalled?.call();
      }
    } finally {
      hostChanges.close();
      connectionChanges.close();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final entry = ref.watch(mediaMarketEntryProvider);
    final job = entry == null ? null : ref.watch(pluginInstallsProvider.select((jobs) => jobs[entry.name]));
    final refused =
        (ref.watch(pluginHostProvider)?.installRefused ?? false) &&
        !(ref
                .watch(installedPluginsProvider)
                .value
                ?.any((b) => isMediaPluginName(b.name) && (b.installed || b.availability == 'profile')) ??
            false);
    return EmptyView(
      icon: AppIcons.generateMedia,
      compact: compact,
      title: l10n.mediaInstallTitle,
      message: refused ? l10n.marketInstallRefused : l10n.mediaInstallBody,
      action: refused
          ? null
          : job != null && job.isActive
          ? ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: PluginInstallProgress(
                job: job,
                onCancel: () => unawaited(ref.read(pluginInstallsProvider.notifier).cancel(job.request.name)),
              ),
            )
          : OutlinedButton(
              onPressed: () => unawaited(_install(context, ref, entry)),
              style: OutlinedButton.styleFrom(
                minimumSize: Size(0, compact ? 38 : 44),
                padding: const EdgeInsets.symmetric(horizontal: 20),
              ),
              child: Text(l10n.mediaInstallAction),
            ),
    );
  }
}

Future<void> openMediaPluginMarket(BuildContext context, {PluginsTab tab = PluginsTab.market}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PluginsScreen(initialTab: tab)));

Future<void> showMediaUnavailableSheet(BuildContext context) => showAppSheet<void>(
  context,
  builder: (sheet) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: EmptyView(
        icon: AppIcons.generateMedia,
        compact: true,
        title: context.l10n.mediaUnavailableTitle,
        message: context.l10n.mediaUnavailableBody,
        actionLabel: context.l10n.mediaUnavailableAction,
        onAction: () {
          Navigator.of(sheet).pop();
          openMediaPluginMarket(context, tab: PluginsTab.installed);
        },
      ),
    ),
  ),
);

Future<void> showMediaInstallSheet(BuildContext context) => showAppSheet<void>(
  context,
  builder: (sheet) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: MediaInstallPrompt(compact: true, onInstalled: () => Navigator.of(sheet).pop()),
    ),
  ),
);
