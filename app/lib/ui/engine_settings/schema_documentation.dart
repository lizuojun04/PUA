import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'field_sheets.dart';
import 'schema_fields.dart' show commonKeyLabels, humanizeKey;

String get schemaDocumentationLabel => appL10n.schemaDocumentationTitle;

class SchemaDocumentationStep {
  const SchemaDocumentationStep.key(String this.key) : position = null, option = null;
  const SchemaDocumentationStep.each() : key = null, position = null, option = null;
  const SchemaDocumentationStep.position(int this.position) : key = null, option = null;
  const SchemaDocumentationStep.option(int this.option) : key = null, position = null;

  final String? key;

  final int? position;

  final int? option;

  String get label {
    if (key case final key?) return commonKeyLabels[key] ?? humanizeKey(key);
    if (position case final position?) return appL10n.schemaDocumentationPosition(position);
    if (option case final option?) return appL10n.schemaDocumentationOption(option);
    return appL10n.schemaDocumentationEach;
  }
}

class SchemaDocumentationEntry {
  const SchemaDocumentationEntry(this.path, this.description, this.comment, this.link, {this.steps = const []});

  final String path;
  final String? description;
  final String? comment;
  final String? link;

  final List<SchemaDocumentationStep> steps;

  String get heading => steps.isEmpty ? appL10n.schemaDocumentationOverview : steps.map((s) => s.label).join(' › ');
}

List<SchemaDocumentationEntry> schemaDocumentation(SchemaNode root, String locale) {
  final result = <SchemaDocumentationEntry>[];
  bool exhausted(SchemaNode node, Set<SchemaNode> seen) => seen.contains(node) || seen.length >= 32;
  bool wrapper(SchemaNode node) => node.type == 'transform' || node.type == 'lazy';

  Map<String, (SchemaNode, bool)> fields(SchemaNode node, Set<SchemaNode> seen, [bool hidden = false]) {
    if (exhausted(node, seen)) return {};
    final next = {...seen, node};
    hidden = hidden || node.meta.hidden;
    if (wrapper(node) && node.inner != null) return fields(node.inner!, next, hidden);
    if (node.type == 'object') return {for (final entry in node.dict.entries) entry.key: (entry.value, hidden)};
    if (node.type != 'intersect') return {};
    return {for (final member in node.list) ...fields(member, next, hidden)};
  }

  void add(SchemaMeta meta, String path, List<SchemaDocumentationStep> steps) {
    final description = meta.description?.resolve(locale).trim();
    final comment = meta.comment?.trim();
    final link = meta.link?.trim();
    if ([description, comment, link].any((s) => s != null && s.isNotEmpty)) {
      final entry = SchemaDocumentationEntry(path, description, comment, link, steps: steps);
      if (!result.any(
        (e) => e.path == path && e.description == description && e.comment == comment && e.link == link,
      )) {
        result.add(entry);
      }
    }
  }

  void structure(SchemaNode node, String path, List<SchemaDocumentationStep> steps, Set<SchemaNode> seen) {
    if (node.meta.hidden || exhausted(node, seen)) return;
    final next = {...seen, node};
    add(node.meta, path, steps);
    if (wrapper(node) && node.inner != null) {
      structure(node.inner!, path, steps, next);
    } else if (node.type == 'intersect') {
      for (final member in node.list) {
        structure(member, path, steps, next);
      }
    }
  }

  void visit(SchemaNode node, String path, List<SchemaDocumentationStep> steps, Set<SchemaNode> ancestors) {
    if (node.meta.hidden || exhausted(node, ancestors)) return;
    final next = {...ancestors, node};
    add(node.meta, path, steps);
    if (wrapper(node) && node.inner != null) {
      visit(node.inner!, path, steps, next);
    } else if (node.type == 'object') {
      for (final entry in node.dict.entries) {
        visit(entry.value, '$path.${entry.key}', [...steps, SchemaDocumentationStep.key(entry.key)], next);
      }
    } else if (node.type == 'intersect') {
      for (final member in node.list) {
        structure(member, path, steps, next);
      }
      for (final entry in fields(node, {}).entries) {
        if (!entry.value.$2) {
          visit(entry.value.$1, '$path.${entry.key}', [...steps, SchemaDocumentationStep.key(entry.key)], next);
        }
      }
    } else if (node.inner case final inner?) {
      visit(inner, node.type == 'dict' ? '$path{key}' : '$path[]', [
        ...steps,
        const SchemaDocumentationStep.each(),
      ], next);
    } else {
      for (final (index, member) in node.list.indexed) {
        final tuple = node.type == 'tuple';
        visit(member, tuple ? '$path[$index]' : '$path (variant ${index + 1})', [
          ...steps,
          tuple ? SchemaDocumentationStep.position(index + 1) : SchemaDocumentationStep.option(index + 1),
        ], next);
      }
    }
  }

  visit(root, r'$', const [], {});
  return result;
}

List<SchemaDocumentationEntry> cachedSchemaDocumentation(SchemaNode root, String locale) =>
    (_documentation[root] ??= {})[locale] ??= schemaDocumentation(root, locale);

final _documentation = Expando<Map<String, List<SchemaDocumentationEntry>>>('schemaDocumentation');

Uri? schemaDocumentationUri(String value) {
  final uri = Uri.tryParse(value.trim());
  return uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty && uri.userInfo.isEmpty
      ? uri
      : null;
}

typedef SchemaDocumentationLauncher = Future<bool> Function(Uri uri);
Future<bool> _launch(Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

class SchemaDocumentationButton extends StatelessWidget {
  const SchemaDocumentationButton({super.key, required this.schema, required this.title});
  final SchemaNode schema;
  final String title;

  @override
  Widget build(BuildContext context) {
    final entries = cachedSchemaDocumentation(schema, AppLocale.current.toLanguageTag());
    if (entries.isEmpty) return const SizedBox.shrink();
    return IconButton(
      tooltip: schemaDocumentationLabel,
      icon: const Icon(AppIcons.info),
      onPressed: () =>
          unawaited(showFieldSheet<void>(context, (_) => SchemaDocumentationSheet(title: title, entries: entries))),
    );
  }
}

class SchemaDocumentationSheet extends StatelessWidget {
  const SchemaDocumentationSheet({super.key, required this.title, required this.entries, this.launcher = _launch});
  final String title;
  final List<SchemaDocumentationEntry> entries;
  final SchemaDocumentationLauncher launcher;

  Future<void> _open(BuildContext context, String text) async {
    final uri = schemaDocumentationUri(text);
    if (uri == null) return;
    var opened = false;
    try {
      opened = await launcher(uri);
    } catch (_) {
    }
    if (!opened && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.l10n.stateLinkOpenFailed)));
    }
  }

  Widget _markdown(BuildContext context, String text) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    return GptMarkdownTheme(
      gptThemeData: GptMarkdownThemeData(
        brightness: theme.brightness,
        linkColor: theme.colorScheme.primary,
        linkHoverColor: theme.colorScheme.primary,
        inlineCode: InlineCodeStyle(
          fontFamily: AppType.monoFamily,
          fontFamilyFallback: AppType.monoFallback,
          fontSizeFactor: 0.875,
          color: dsh.codeWellFg,
          backgroundColor: dsh.codeWellBg,
          borderColor: dsh.codeWellBorder,
          borderWidth: 0.5,
          borderRadius: const Radius.circular(AppShape.xs),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        ),
      ),
      child: GptMarkdown(
        text,
        isStreaming: false,
        html: false,
        style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
        textScaler: MediaQuery.textScalerOf(context),
        onLinkTap: (url, _) => unawaited(_open(context, url)),
        imageBuilder: (_, url, _, _) => Text(url),
        codeBuilder: (_, _, code, _) => Text(code, style: theme.textTheme.bodyMedium),
        styleSheet: const GptMarkdownStyleSheet(
          table: TableStyle(borderColor: DshPalette.tableRule, overflow: TableOverflow.scroll),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FieldSheetFrame(
      title: schemaDocumentationLabel,
      actions: EditorSheetActions(busy: false, onDone: () => Navigator.of(context).maybePop()),
      children: [
        SelectionArea(
          selectionControls: glassSelectionControls,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              for (final entry in entries)
                Padding(
                  padding: const EdgeInsets.only(top: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(header: true, child: Text(entry.heading, style: theme.textTheme.titleSmall)),
                      for (final text in [entry.description, entry.comment])
                        if (text != null && text.isNotEmpty)
                          Padding(padding: const EdgeInsets.only(top: 6), child: _markdown(context, text)),
                      if (entry.link case final link? when link.isNotEmpty)
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 40),
                            alignment: AlignmentDirectional.centerStart,
                            textStyle: theme.textTheme.bodyMedium?.copyWith(decoration: TextDecoration.underline),
                          ),
                          onPressed: schemaDocumentationUri(link) == null
                              ? null
                              : () => unawaited(_open(context, link)),
                          child: Text(link),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ],
    );
  }
}
