import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../plugins/client_plugins.dart';
import '../../theme/theme.dart';
import 'code_block.dart';
import 'markdown_math.dart';

final _placeholder = RegExp(r'\$([$0-9])');

String expandFence(String source, Map<String, String> rule) {
  final split = rule['split'];
  final template = rule['line']!;
  String expand(String line) {
    final fields = split == null ? [line] : line.split(split);
    // Substitutions are literal, even if a field contains another placeholder.
    return template.replaceAllMapped(_placeholder, (match) {
      final token = match[1]!;
      if (token == r'$') return r'$';
      if (token == '0') return line;
      return fields.elementAtOrNull(int.parse(token) - 1) ?? '';
    });
  }

  return [?rule['header'], ...CodeBlock.trimNewline(source).split('\n').map(expand), ?rule['footer']].join('\n');
}

Widget? pluginFence(BuildContext context, WidgetRef ref, String language, String source, bool closed) {
  final tag = language.toLowerCase();
  final name = ref.watch(clientPluginsProvider.select((p) => p.fences[tag]));
  if (name == null) return null;

  Map<String, String>? rule;
  if (name.startsWith('render:')) {
    final id = name.substring(7);
    rule = ref.watch(clientPluginsProvider.select((p) => p.renderers[id]));
    if (rule == null) return null;
    if (!closed) return CodeBlock(code: source, language: language, replyActions: true, mode: CodeBlockMode.code);
  }

  final target = rule?['target'] ?? name;
  late final rendered = rule == null ? null : expandFence(source, rule);
  CodeBlock block(String label, CodeBlockMode mode) =>
      CodeBlock(code: source, renderedCode: rendered, language: label, replyActions: true, mode: mode);

  // Only terminal renderers are valid. In particular code:html stays a highlighter.
  return switch (target) {
    'math' when closed => MathFormula(
      tex: rendered ?? source.trim(),
      source: CodeBlock.trimNewline(source),
      style: AppType.chatBody(context),
      display: true,
    ),
    'mermaid' => block('mermaid', CodeBlockMode.mermaid),
    'table' when closed => block(language, CodeBlockMode.table),
    'code' || 'math' || 'table' => block(language, CodeBlockMode.code),
    _ when target.startsWith('code:') => block(target.substring(5), CodeBlockMode.code),
    _ => null,
  };
}
