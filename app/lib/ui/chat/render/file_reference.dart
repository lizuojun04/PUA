import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../../../state/artifacts.dart';
import '../../../themes/client_style.dart';
import 'markdown_image.dart';
import 'picture_links.dart';

final _location = RegExp(r'^L(\d+)(?:-L?(\d+))?$');
final _pathLabel = RegExp(r'^(?:file:|sandbox:|/|\.{1,2}/|[A-Za-z]:[\\/])', caseSensitive: false);
final _controls = RegExp(r'[\x00-\x1f\x7f]');

InlineSpan markdownLink(LinkBuildDetails link, {Uri? site, bool preview = true}) {
  if (link.labelSpans.any((span) => span is WidgetSpan)) return link.defaultSpan();
  final url = site?.toString() ?? link.url;
  if (url.startsWith('https://') || url.startsWith('http://')) {
    final title = link.label.isEmpty || link.label == link.url ? url : link.label;
    return _reference(link, title, url, preview, 'link');
  }
  final path = resolveWorkspaceLink(link.url);
  if (path == null || path.endsWith('/') || _controls.hasMatch(path)) return link.defaultSpan();
  final name = baseName(path);
  final cwd = path.startsWith('/') ? MarkdownImageScope.maybeOf(link.context)?.baseDir : null;
  final root = cwd == null || cwd.isEmpty ? null : (cwd.endsWith('/') ? cwd : '$cwd/');
  final relative = root != null && path.startsWith(root) ? path.substring(root.length) : path;
  final hash = link.url.indexOf('#');
  final fragment = hash == -1 ? '' : link.url.substring(hash + 1);
  final lines = _location.firstMatch(fragment);
  final suffix = lines == null
      ? (fragment.isEmpty ? '' : '#$fragment')
      : ':${lines[1]}${lines[2] == null ? '' : '-${lines[2]}'}';
  final display = isSandboxLink(path) ? Uri.decodeComponent(path.substring('sandbox:'.length)) : relative;
  final target = '$display$suffix';
  final label = link.label;
  final short = _pathLabel.hasMatch(label) || label == path || label == relative || label == link.url;
  final text = short ? name : label;
  if (text.isEmpty) return link.defaultSpan();
  return _reference(link, text, target, preview, 'path');
}

InlineSpan _reference(LinkBuildDetails link, String text, String target, bool preview, String role) {
  final theme = Theme.of(link.context);
  final dark = theme.brightness == Brightness.dark;
  final custom = theme.clientStyle.colors;
  final image = pictureLink(link.url);
  final color =
      (image ? custom['image'] : null) ?? custom[role] ?? (dark ? const Color(0xff52bdff) : const Color(0xff0065a4));
  final style = link.style.copyWith(color: color, decorationColor: color, decoration: TextDecoration.underline);
  final title = link.defaultSpan(
    style: style.copyWith(decoration: TextDecoration.none),
    children: [
      TextSpan(text: text, style: style),
      if (text != target)
        TextSpan(
          text: ' ($target)',
          style: style.copyWith(
            color: custom['muted'] ?? (dark ? const Color(0xff8ca6b8) : const Color(0xff50677a)),
            decoration: TextDecoration.none,
            fontWeight: FontWeight.normal,
          ),
        ),
    ],
  );
  if (!preview || !image) return title;
  return TextSpan(
    children: [
      title,
      const TextSpan(text: '\n'),
      WidgetSpan(child: MarkdownImage(url: link.url)),
    ],
  );
}
