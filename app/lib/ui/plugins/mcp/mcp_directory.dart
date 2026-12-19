import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/agent_mcp_access.dart';
import '../../../state/mcp_host_servers_state.dart';
import '../../../state/mcp_registry.dart';
import '../../../state/mobile_runtime.dart';
import '../../common/app_sheet.dart';
import '../../common/list_page_row.dart';
import '../../common/search_capsule.dart';
import '../../common/sheet_title_bar.dart';
import '../../theme/app_icons.dart';
import 'agent_mcp_access_card.dart';
import 'mcp_catalog.dart';
import 'mcp_host_server_form_page.dart';

class McpDirectory extends ConsumerStatefulWidget {
  const McpDirectory({super.key, required this.mobile, required this.hostActions});
  final List<Widget> hostActions;
  final MobileRuntime mobile;

  @override
  ConsumerState<McpDirectory> createState() => _McpDirectoryState();
}

class _McpDirectoryState extends ConsumerState<McpDirectory> {
  final _search = TextEditingController();
  final _pages = <Map<McpSource, String?>>[
    {for (final source in McpSource.values) source: null},
  ];
  String _term = '';
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _changed(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      setState(() {
        _term = value.trim();
        _pages.length = 1;
      });
    });
  }

  void _page(Map<McpSource, String?>? next) {
    setState(() => next == null ? _pages.removeLast() : _pages.add(next));
    Scrollable.of(context).position.jumpTo(0);
  }

  Future<void> _show(McpListing listing) async {
    final names = {for (final row in ref.read(agentMcpAccessProvider).value ?? const <AgentMcpAccess>[]) row.name};
    final result = await showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (_) => _Setup(listing: listing, name: listing.suggestedName(names), mobile: widget.mobile),
    );
    if (mounted && result != null) await editNewAccess(context, ref, result);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final names = {for (final row in ref.watch(agentMcpAccessProvider).value ?? const <AgentMcpAccess>[]) row.name};
    final next = <McpSource, String?>{};
    final errors = <Widget>[];
    final pages = <McpSource, McpPage>{};
    var loading = false;
    for (final cursor in _pages.last.entries) {
      final provider = mcpDirectoryProvider((source: cursor.key, search: _term, cursor: cursor.value));
      final result = ref.watch(provider);
      loading |= result.isLoading;
      if (result.hasError) {
        errors.add(
          ListPageCard(
            children: [
              ListPageRow(
                icon: AppIcons.refresh,
                title: cursor.key == McpSource.npm ? 'npm' : 'MCP Registry',
                subtitle: l10n.commonFailedTryAgain,
                onTap: () => ref.invalidate(provider),
              ),
            ],
          ),
        );
      }
      if (result.value case final data?) {
        pages[cursor.key] = data;
        if (data.next != null) next[cursor.key] = data.next;
      }
    }
    final entries = mergeMcpListings(pages);
    Widget navigation() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          TextButton(onPressed: _pages.length > 1 ? () => _page(null) : null, child: Text(l10n.mcpPrevious)),
          Text('${_pages.length}', style: Theme.of(context).textTheme.labelMedium),
          TextButton(onPressed: loading || next.isEmpty ? null : () => _page(next), child: Text(l10n.mcpNext)),
        ],
      ),
    );
    final paged = _pages.length > 1 || next.isNotEmpty;
    return SliverList.list(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SearchCapsule(
            controller: _search,
            hint: l10n.mcpDirectoryHint,
            onChanged: _changed,
            onClear: () {
              _search.clear();
              _changed('');
            },
          ),
        ),
        if (_pages.length == 1) ...[
          if (_term.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: ListPageCard(
                children: [
                  ListPageRow(
                    icon: AppIcons.add,
                    title: l10n.mcpManualAdd,
                    subtitle: l10n.mcpManualHint,
                    onTap: () async {
                      String? added;
                      final saved = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(
                          builder: (_) => McpHostServerFormPage(mobile: widget.mobile, onAdded: (name) => added = name),
                        ),
                      );
                      if (mounted && saved == true && added != null) await editNewAccess(this.context, ref, added!);
                    },
                  ),
                  if (widget.hostActions.isNotEmpty)
                    ExpansionTile(
                      leading: const Icon(AppIcons.configure, size: 20),
                      title: Text('${l10n.connectorsServers} · DSH', style: Theme.of(context).textTheme.bodyMedium),
                      shape: const Border(),
                      children: widget.hostActions,
                    ),
                ],
              ),
            ),
          const SizedBox(height: 18),
          McpCatalog(
            mobile: widget.mobile,
            names: names,
            term: _term,
            onSaved: (name) => editNewAccess(context, ref, name),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 6, 24, 10),
          child: Text(l10n.mcpOnlineDirectory, style: groupTitleStyle(context)),
        ),
        if (loading) const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
        ...errors,
        if (paged) navigation(),
        if (!loading && entries.isEmpty && errors.isEmpty) Center(child: Text(l10n.botsNoResults)),
        for (final entry in entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ListPageCard(
              children: [
                ListPageRow(
                  title: entry.title,
                  subtitle: [entry.id, entry.description].where((s) => s.isNotEmpty && s != entry.title).join('\n'),
                  subtitleMaxLines: 3,
                  meta: entry.variants
                      .where((v) => v.supported)
                      .map((v) => v.isRemote ? 'HTTP' : v.kind)
                      .toSet()
                      .join(' · ')
                      .ifEmpty(l10n.mcpUnavailableHere),
                  onTap: () => _show(entry),
                ),
              ],
            ),
          ),
        if (paged && entries.isNotEmpty) navigation(),
      ],
    );
  }
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}

class _Setup extends ConsumerStatefulWidget {
  const _Setup({required this.listing, required this.name, required this.mobile});
  final McpListing listing;
  final String name;
  final MobileRuntime mobile;

  @override
  ConsumerState<_Setup> createState() => _SetupState();
}

class _SetupState extends ConsumerState<_Setup> {
  late McpVariant? choice = widget.listing.variants.where((v) => v.supported).firstOrNull;
  late String name = widget.name;
  final values = <String, String>{};
  bool saving = false;
  bool failed = false;

  Future<void> _save(McpVariant selected) async {
    setState(() => saving = true);
    try {
      await widget.mobile.request('mcp', {'name': name, 'settings': selected.settings(values)});
      if (mounted) Navigator.pop(context, name);
    } catch (_) {
      if (mounted) {
        setState(() {
          failed = true;
          saving = false;
        });
      }
    }
  }

  Future<void> _edit(McpVariant selected) async {
    String? saved;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => McpHostServerFormPage(
          mobile: widget.mobile,
          initial: McpHostServer(name, selected.settings({}), own: true),
          onAdded: (value) => saved = value,
        ),
      ),
    );
    if (mounted && saved != null) Navigator.pop(context, saved);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final listing = widget.listing;
    final selected = choice;
    final check = selected?.kind == 'npm' ? npmMcpSupportProvider(selected!) : null;
    final support = check == null ? const AsyncData(true) : ref.watch(check);
    final fields = selected?.fields ?? const <String, Map>{};
    final ready =
        !saving &&
        mcpServerNamePattern.hasMatch(name) &&
        fields.entries.every((e) => e.value['isRequired'] != true || values[e.key]?.isNotEmpty == true);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(listing.title),
            if (listing.id != listing.title) SelectableText(listing.id, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Text(listing.description),
            for (final v in listing.variants)
              ListPageRow(
                title: v.kind,
                subtitle: v.label,
                subtitleMaxLines: 4,
                trailing: v == selected ? const Icon(Icons.check_rounded) : null,
                onTap: v.supported && v != selected && !saving
                    ? () => setState(() {
                        choice = v;
                        values.clear();
                        failed = false;
                      })
                    : null,
              ),
            if (support.hasError && check != null)
              TextButton(onPressed: () => ref.invalidate(check), child: Text(l10n.commonFailedTryAgain))
            else if (support.isLoading)
              const LinearProgressIndicator()
            else if (selected == null || support.value != true)
              Text(l10n.mcpUnavailableHere)
            else ...[
              if (!selected.isRemote)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SelectableText(
                    [selected.settings({})['command'], ...selected.settings({})['args'] as List].join(' '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              Text(l10n.mcpCommunityNotice, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: widget.name,
                enabled: !saving,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: l10n.commonName,
                  errorText: mcpServerNamePattern.hasMatch(name) ? null : l10n.mcpProblemNameInvalid,
                ),
                onChanged: (s) => setState(() => name = s.trim()),
              ),
              for (final field in fields.entries)
                Padding(
                  key: ValueKey((selected, field.key)),
                  padding: const EdgeInsets.only(top: 12),
                  child: TextField(
                    enabled: !saving,
                    enableSuggestions: false,
                    autocorrect: false,
                    obscureText:
                        field.value['isSecret'] == true ||
                        RegExp('secret|password|token|key|authorization', caseSensitive: false).hasMatch(field.key),
                    decoration: InputDecoration(
                      labelText: field.key + (field.value['isRequired'] == true ? ' *' : ''),
                      hintText: field.value['placeholder']?.toString(),
                      helperText: field.value['description']?.toString(),
                      helperMaxLines: 3,
                    ),
                    onChanged: (s) => setState(() => values[field.key] = s.trim()),
                  ),
                ),
              if (failed)
                Text(l10n.commonSaveFailedRetry, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 14),
              if (fields.isEmpty)
                TextButton(onPressed: saving ? null : () => _edit(selected), child: Text(l10n.commonEdit)),
              FilledButton(onPressed: ready ? () => _save(selected) : null, child: Text(l10n.commonSave)),
            ],
          ],
        ),
      ),
    );
  }
}
