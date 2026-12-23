import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/plugins_state.dart';
import '../common/brief_notice.dart';
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../theme/theme.dart';
import 'connector_accounts.dart';
import 'plugin_actions.dart';
import 'plugin_detail_sheet.dart';

enum OfficialConnector {
  feishu('feishu'),
  wecom('wecom'),
  dingtalk('dingtalk'),
  tencentMeeting('tencent-meeting'),
  notion('notion'),
  tencentDocs('tencent-docs'),
  linear('linear');

  const OfficialConnector(this.id);

  final String id;

  String get packageName => '@deepseek-ai/dsh-$id';

  String get mark => 'assets/connectors/$id.png';

  String title(L10n l10n) => switch (this) {
    feishu => l10n.connectorFeishu,
    wecom => l10n.connectorWecom,
    dingtalk => l10n.connectorDingtalk,
    tencentMeeting => l10n.connectorTencentMeeting,
    notion => 'Notion',
    tencentDocs => l10n.connectorTencentDocs,
    linear => 'Linear',
  };

  String blurb(L10n l10n) => switch (this) {
    feishu => l10n.connectorFeishuHint,
    wecom => l10n.connectorWecomHint,
    dingtalk => l10n.connectorDingtalkHint,
    tencentMeeting => l10n.connectorTencentMeetingHint,
    notion => l10n.connectorNotionHint,
    tencentDocs => l10n.connectorTencentDocsHint,
    linear => l10n.connectorLinearHint,
  };
}

bool isOfficialConnectorPackage(String? name) => OfficialConnector.values.any((c) => c.packageName == name);

class OfficialConnectorsCard extends ConsumerStatefulWidget {
  const OfficialConnectorsCard({super.key});

  @override
  ConsumerState<OfficialConnectorsCard> createState() => _OfficialConnectorsCardState();
}

class _OfficialConnectorsCardState extends ConsumerState<OfficialConnectorsCard> {
  final _switching = <String>{};
  final _gone = Completer<void>();

  @override
  void dispose() {
    _gone.complete();
    super.dispose();
  }

  Future<void> _switch(PluginBundle bundle, bool on) async {
    Feel.toggle(on);
    setState(() => _switching.add(bundle.name));
    await togglePluginBundle(context, bundle, on);
    if (!mounted) return;
    setState(() => _switching.remove(bundle.name));
    if (on) unawaited(_offerConnect(bundle.name));
  }

  Future<void> _offerConnect(String name) =>
      offerConnectorActivation(context, name, onOpen: () => _open(name), until: _gone.future);

  void _open(String name) {
    final bundle = ref.read(installedPluginsProvider).value?.where((b) => b.name == name).firstOrNull;
    if (bundle != null && mounted) unawaited(showBundleSheet(context, bundle));
  }

  Future<void> _install(OfficialConnector connector, String version) async {
    Feel.tick();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final title = connector.title(context.l10n);
    final request = PluginInstallRequest(
      name: connector.packageName,
      spec: '${connector.packageName}@$version',
      title: title,
    );
    try {
      final job = await runPluginInstall(context, request);
      if (mounted && job.phase == PluginInstallPhase.succeeded && !job.needsRestart) {
        unawaited(_offerConnect(connector.packageName));
      }
    } on StateError {
      messenger?.showBriefNotice(appL10n.connectorStillRemoving(title));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final host = ref.watch(pluginHostProvider);
    final bundles = ref.watch(installedPluginsProvider).value;
    final version = bundles?.where((b) => b.name == connectorsBundle).firstOrNull?.version;
    if (host == null || bundles == null || version == null) {
      return const SizedBox.shrink();
    }
    final installs = ref.watch(pluginInstallsProvider);
    final accounts = ref.watch(connectorAccountsProvider).value ?? const <ConnectorAccount>[];
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: ListPageCard(
        title: l10n.connectorsOfficial,
        children: [
          ...FadeInList.wrap([
            for (final connector in OfficialConnector.values)
              _row(
                context,
                connector,
                bundles.where((b) => b.name == connector.packageName && b.installed).firstOrNull,
                account: accounts.where((a) => a.packageName == connector.packageName).firstOrNull,
                installing: installs[connector.packageName]?.isActive ?? false,
                host: host,
                version: version,
              ),
          ]),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    OfficialConnector connector,
    PluginBundle? bundle, {
    required ConnectorAccount? account,
    required bool installing,
    required PluginHost host,
    required String version,
  }) {
    final l10n = context.l10n;
    final title = connector.title(l10n);
    final spec = '${connector.packageName}@$version';
    final Widget? trailing;
    if (installing || (bundle != null && _switching.contains(bundle.name))) {
      trailing = const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8));
    } else if (bundle != null) {
      trailing = Switch.adaptive(value: bundle.enabled, onChanged: (on) => _switch(bundle, on));
    } else if (!host.safeMode && !host.installRefused) {
      trailing = OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          visualDensity: VisualDensity.compact,
        ),
        onPressed: host.canInstall
            ? () => unawaited(_install(connector, version))
            : () => unawaited(
                showPluginCommandSheet(
                  context,
                  title: l10n.hubPluginInstallComputer,
                  command: pluginInstallCommand(spec),
                  hostLabel: host.label,
                ),
              ),
        child: Text(l10n.commonInstall),
      );
    } else {
      trailing = null;
    }
    final status = bundle != null && bundle.enabled && account != null ? connectorAccountStatus(account) : '';
    final phase = account?.display['phase'];
    return ListPageRow(
      key: ValueKey('connector-${connector.id}'),
      leading: ConnectorMark(asset: connector.mark),
      leadingWidth: 40,
      title: title,
      subtitle: status.isEmpty ? connector.blurb(l10n) : status,
      subtitleColor: status.isNotEmpty && (phase == 'unavailable' || phase == 'failed')
          ? DshColors.of(context).warning
          : null,
      subtitleMaxLines: 2,
      trailing: trailing,
      trailingSemanticLabel: bundle == null ? null : title,
      onTap: bundle == null ? null : () => showBundleSheet(context, bundle),
    );
  }
}

class ConnectorMark extends StatelessWidget {
  const ConnectorMark({super.key, required this.asset});

  final String asset;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: Colors.white,
          shape: Squircle.border(9, side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
        ),
        child: Image.asset(asset, width: 36, height: 36, filterQuality: FilterQuality.medium),
      ),
    );
  }
}
