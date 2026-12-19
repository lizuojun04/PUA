import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/mobile_runtime.dart';
import '../../common/app_sheet.dart';
import '../../common/list_page_row.dart';
import '../../common/sheet_title_bar.dart';
import '../../theme/app_icons.dart';
import '../official_connectors.dart';

enum McpPreset {
  feishu('feishu', '@larksuiteoapi/lark-mcp@0.5.1', 'lark-mcp', ['APP_ID', 'APP_SECRET']),
  notion('notion', '@notionhq/notion-mcp-server@2.7.0', 'notion-mcp-server', ['NOTION_TOKEN']),
  memory('memory', '@modelcontextprotocol/server-memory@2.2.4', 'mcp-server-memory', []),
  reasoning(
    'sequential-thinking',
    '@modelcontextprotocol/server-sequential-thinking@2.2.2',
    'mcp-server-sequential-thinking',
    [],
  );

  const McpPreset(this.id, this.package, this.binary, this.fields);
  final String id;
  final String package;
  final String binary;
  final List<String> fields;

  String title(L10n l10n) => switch (this) {
    feishu => l10n.connectorFeishu,
    notion => 'Notion',
    memory => l10n.agentMcpMemory,
    reasoning => l10n.agentMcpReasoning,
  };

  Map<String, Object?> settings(Map<String, String> env) => {
    'transport': 'stdio',
    'command': 'npm',
    'args': ['exec', '--yes', '--ignore-scripts', '--package=$package', '--', binary, if (this == feishu) 'mcp'],
    'env': env,
    'startupTimeoutMs': 120000,
  };
}

class McpCatalog extends StatelessWidget {
  const McpCatalog({super.key, required this.mobile, required this.names, required this.term, required this.onSaved});
  final MobileRuntime mobile;
  final Set<String> names;
  final String term;
  final ValueChanged<String> onSaved;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final choices = McpPreset.values.where(
      (p) =>
          !names.contains(p.id) && '${p.title(l10n)} ${p.id} ${p.package}'.toLowerCase().contains(term.toLowerCase()),
    );
    if (choices.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: ListPageCard(
        title: l10n.agentMcpBrowse,
        children: [
          for (final preset in choices)
            ListPageRow(
              key: ValueKey('mcp-preset-${preset.id}'),
              leading: switch (preset) {
                McpPreset.feishu => ConnectorMark(asset: OfficialConnector.feishu.mark),
                McpPreset.notion => ConnectorMark(asset: OfficialConnector.notion.mark),
                _ => const Icon(AppIcons.plugin),
              },
              leadingWidth: 40,
              title: preset.title(l10n),
              trailing: Text(l10n.commonAdd, style: TextStyle(color: Theme.of(context).colorScheme.primary)),
              onTap: () async {
                final saved = await showAppSheet<bool>(
                  context,
                  isScrollControlled: true,
                  builder: (_) => _AddPreset(preset: preset, mobile: mobile),
                );
                if (context.mounted && saved == true) onSaved(preset.id);
              },
            ),
        ],
      ),
    );
  }
}

class _AddPreset extends StatefulWidget {
  const _AddPreset({required this.preset, required this.mobile});
  final McpPreset preset;
  final MobileRuntime mobile;

  @override
  State<_AddPreset> createState() => _AddPresetState();
}

class _AddPresetState extends State<_AddPreset> {
  final env = <String, String>{};
  bool saving = false;
  bool failed = false;

  Future<void> _save() async {
    setState(() => saving = true);
    try {
      await widget.mobile.request('mcp', {'name': widget.preset.id, 'settings': widget.preset.settings(env)});
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final preset = widget.preset;
    final ready = preset.fields.every((key) => env[key]?.isNotEmpty == true);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(preset.title(l10n)),
            Text(preset.package, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 8),
            Text(l10n.agentMcpDownload, style: Theme.of(context).textTheme.bodySmall),
            for (final field in preset.fields) ...[
              const SizedBox(height: 14),
              TextField(
                enabled: !saving,
                autocorrect: false,
                enableSuggestions: false,
                obscureText: field != 'APP_ID',
                decoration: InputDecoration(labelText: field),
                onChanged: (text) => setState(() => env[field] = text.trim()),
              ),
            ],
            if (failed) Text(l10n.commonSaveFailedRetry, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            const SizedBox(height: 18),
            FilledButton(onPressed: saving || !ready ? null : _save, child: Text(l10n.commonSave)),
          ],
        ),
      ),
    );
  }
}
