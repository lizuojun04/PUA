import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_settings_state.dart';
import '../../state/connection_state.dart';
import '../bots/bot_sheets.dart' show confirmDelete;
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../features/feature_widgets.dart';
import '../features/schedule_editor/schedule_pickers.dart' show SelectedMark;
import '../providers/provider_widgets.dart' show Monogram;
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'agent_api_key_form_page.dart';
import 'agent_providers_page.dart' show agentSignsInPerService;
import 'agent_sign_in_page.dart' show AgentRowSpinner, agentApiKeyHint;

class AgentApiKeysPage extends ConsumerStatefulWidget {
  const AgentApiKeysPage({super.key, required this.backendId});

  static Route<void> route(String backendId) =>
      MaterialPageRoute<void>(builder: (_) => AgentApiKeysPage(backendId: backendId));

  final String backendId;

  @override
  ConsumerState<AgentApiKeysPage> createState() => _AgentApiKeysPageState();
}

class _AgentApiKeysPageState extends ConsumerState<AgentApiKeysPage> {
  String? _busy;

  String get _id => widget.backendId;

  late final _endpoints = agentSignsInPerService(_id);

  Future<bool> _run(String busy, Future<void> Function(AgentChannel channel) change) async {
    final connection = ref.read(activeConnectionProvider).value;
    if (connection == null || _busy != null) return false;
    setState(() => _busy = busy);
    final channel = connection.client.openAgentChannel();
    try {
      await change(channel);
    } on DshException catch (error) {
      if (mounted) {
        setState(() => _busy = null);
        _say(context.l10n.agentApiKeySwitchFailed(error.message));
      }
      return false;
    } finally {
      unawaited(channel.dispose());
    }
    await _reload();
    if (!mounted) return false;
    setState(() => _busy = null);
    return true;
  }

  Future<void> _reload() async {
    ref.read(agentBackendsRefreshProvider.notifier).refresh();
    ref.invalidate(agentApiKeysProvider(_id));
    try {
      await ref.read(agentApiKeysProvider(_id).future);
    } catch (_) {
    }
  }

  void _say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _use(AgentApiKey key) async {
    if (!await _run(key.id, (channel) => channel.useApiKey(_id, key.id)) || !mounted) return;
    Feel.finished();
    _say(context.l10n.agentApiKeySwitched(key.name));
  }

  Future<void> _useAccount() async {
    if (!await _run('', (channel) => channel.useApiKey(_id, null)) || !mounted) return;
    Feel.finished();
    _say(context.l10n.agentSignInUsesAccount);
  }

  Future<void> _remove(AgentApiKey key) async {
    final l10n = context.l10n;
    final sure = await confirmDelete(
      context,
      title: l10n.agentApiKeyRemoveTitle(key.name),
      body: l10n.agentApiKeyRemoveBody,
    );
    if (!sure || !mounted) return;
    if (await _run(key.id, (channel) => channel.removeApiKey(_id, key.id))) Feel.thud();
  }

  Future<void> _edit(AgentApiKeys keys, [AgentApiKey? existing]) async {
    final saved = await Navigator.of(context).push(
      MaterialPageRoute<AgentApiKeys>(
        builder: (_) => AgentApiKeyFormPage(backend: _id, saved: keys, existing: existing),
      ),
    );
    if (saved == null || !mounted) return;
    await _reload();
    if (!mounted) return;
    _say(_endpoints ? context.l10n.agentEndpointsNote : context.l10n.agentApiKeySwitched(saved.current?.name ?? ''));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label =
        ref.watch(
          agentBackendsProvider.select((s) => s.value?.backends.where((b) => b.id == _id).firstOrNull?.label),
        ) ??
        _id;
    final async = ref.watch(agentApiKeysProvider(_id));
    final keys = async.value;
    final connected = ref.watch(activeConnectionProvider.select((c) => c.value != null));
    return AppPage.list(
      title: _endpoints ? l10n.agentEndpointsTitle : l10n.agentSettingsApi,
      subtitle: keys == null || _endpoints
          ? Text(label)
          : Text(
              [
                label,
                if (keys.current case final key?)
                  l10n.agentApiKeysUses(key.name)
                else
                  l10n.agentSignInBackToAccountHint(label),
              ].join(' · '),
            ),
      children: [
        switch (async) {
          AsyncValue(value: final keys?) => _list(context, keys, label),
          AsyncError(:final error) => FeatureMessage.error(
            title: l10n.agentApiKeysLoadFailed,
            error: error,
            onRetry: () => ref.invalidate(agentApiKeysProvider(_id)),
          ),
          AsyncData() when !connected => const FeatureOffline(),
          AsyncData() => FeatureMessage(icon: AppIcons.unsupported, title: l10n.agentApiKeysUnsupported),
          _ => const FeatureLoading(),
        },
      ],
    );
  }

  Widget _list(BuildContext context, AgentApiKeys keys, String label) {
    final l10n = context.l10n;
    final idle = _busy == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListPageCard(
          title: keys.keys.isEmpty
              ? null
              : _endpoints
              ? l10n.agentEndpointsSaved
              : l10n.agentApiKeysSaved,
          children: [
            for (final (index, key) in keys.keys.indexed)
              FadeSlideIn(
                key: ValueKey(key.id),
                index: index,
                child: _KeyRow(
                  apiKey: key,
                  active: key.id == keys.active,
                  busy: _busy == key.id,
                  onTap: !idle
                      ? null
                      : _endpoints
                      ? () => unawaited(_edit(keys, key))
                      : key.id != keys.active
                      ? () => unawaited(_use(key))
                      : null,
                  onEdit: idle ? () => unawaited(_edit(keys, key)) : null,
                  onRemove: idle ? () => unawaited(_remove(key)) : null,
                ),
              ),
            ListPageRow(
              icon: AppIcons.add,
              iconColor: idle ? Theme.of(context).colorScheme.primary : null,
              title: _endpoints ? l10n.agentEndpointsAdd : l10n.agentApiKeysAdd,
              subtitle: keys.keys.isNotEmpty
                  ? null
                  : _endpoints
                  ? l10n.agentEndpointsHint
                  : agentApiKeyHint(l10n, _id),
              subtitleMaxLines: 2,
              chevron: false,
              onTap: idle ? () => unawaited(_edit(keys)) : null,
            ),
          ],
        ),
        FeatureNote(_endpoints ? l10n.agentEndpointsNote : l10n.agentApiKeyNewChatsOnly),
        if (keys.active != null) ...[
          const SizedBox(height: 24),
          ListPageCard(
            children: [
              ListPageRow(
                icon: AppIcons.account,
                title: l10n.agentSignInBackToAccount,
                subtitle: l10n.agentSignInBackToAccountHint(label),
                chevron: false,
                trailing: _busy == '' ? const AgentRowSpinner() : null,
                onTap: idle ? () => unawaited(_useAccount()) : null,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _KeyRow extends StatelessWidget {
  const _KeyRow({
    required this.apiKey,
    required this.active,
    required this.busy,
    required this.onTap,
    required this.onEdit,
    required this.onRemove,
  });

  final AgentApiKey apiKey;
  final bool active;
  final bool busy;
  final VoidCallback? onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final menu = PopupMenuButton<VoidCallback>(
      enabled: onEdit != null,
      padding: EdgeInsets.zero,
      icon: Icon(AppIcons.more, size: 18, color: DshColors.of(context).textTertiary),
      tooltip: l10n.commonMore,
      onSelected: (run) => run(),
      itemBuilder: (_) => [
        PopupMenuItem(value: onEdit, child: Text(l10n.commonEdit)),
        PopupMenuItem(value: onRemove, child: Text(l10n.commonDelete)),
      ],
    );
    return Semantics(
      selected: active,
      child: ListPageRow(
        leading: Monogram(apiKey.name),
        title: apiKey.name,
        subtitle: [
          'API Key${apiKey.keyTail == null ? '' : ' …${apiKey.keyTail}'}',
          ?apiKey.model?.replaceFirst(RegExp(r'\[[^\]]*\]$'), ''),
        ].join(' · '),
        chevron: false,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (active) const SelectedMark(),
            Transform.translate(
              offset: const Offset(9, 0),
              child: SizedBox.square(dimension: 36, child: busy ? const Center(child: AgentRowSpinner()) : menu),
            ),
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}
