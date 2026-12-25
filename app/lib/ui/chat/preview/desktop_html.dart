import 'package:csslib/parser.dart' as css;
import 'package:csslib/visitor.dart' as css;
import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart' as html;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;

import '../../../state/artifacts.dart';
import '../../theme/app_icons.dart';
import '../render/markdown_image.dart';

String desktopHtml(String source) {
  final document = parser.parse(source);
  final body = document.body;
  if (body == null) return '';
  for (final node in document.querySelectorAll('script,dialog:not([open]),[hidden]')) {
    node.remove();
  }
  _applyStyles(document);
  _layoutGroups(body);
  for (final link in body.querySelectorAll('a[href]')) {
    final target = resolveWorkspaceLink(link.attributes['href']!);
    if (target != null && artifactKindOf(target) == ArtifactKind.video) {
      link.nodes.insert(0, dom.Text('▶ '));
    }
  }

  final root = dom.Element.tag('div')
    ..attributes.addAll(body.attributes)
    ..nodes.addAll(body.nodes.toList());
  return root.outerHtml;
}

void _applyStyles(dom.Document document) {
  final styles = <dom.Element, StringBuffer>{};
  for (final sheet in document.querySelectorAll('style')) {
    sheet.remove();
    for (final rule in css.parse(sheet.text).topLevels.whereType<css.RuleSet>()) {
      final declarations = rule.declarationGroup.declarations
          .whereType<css.Declaration>()
          .map((d) => d.span.text)
          .join(';');
      if (declarations.isEmpty) continue;
      for (final selector in rule.selectorGroup!.selectors) {
        final query = selector.span?.text;
        if (query == null) continue;
        try {
          for (final node in document.querySelectorAll(query)) {
            (styles[node] ??= StringBuffer())
              ..write(declarations)
              ..write(';');
          }
        } on UnimplementedError {
          continue;
        } on FormatException {
          continue;
        }
      }
    }
  }
  styles.forEach((node, rules) {
    node.attributes['style'] = '$rules${node.attributes['style'] ?? ''}';
  });
}

void _layoutGroups(dom.Element body) {
  for (final node in body.querySelectorAll('[style]')) {
    final style = node.attributes['style']!;
    if (_grid.hasMatch(style)) {
      node.attributes['style'] = '$style;display:flex';
    } else if (!_flex.hasMatch(style)) {
      continue;
    }
    for (final child in node.children) {
      final childStyle = child.attributes['style'] ?? '';
      if (!_flex.hasMatch(childStyle) && !_grid.hasMatch(childStyle) && !_hidden.hasMatch(childStyle)) {
        child.attributes['style'] = '$childStyle;display:block';
      }
    }
  }
}

final _grid = RegExp(r'display\s*:\s*grid\b', caseSensitive: false);
final _flex = RegExp(r'display\s*:\s*flex\b', caseSensitive: false);
final _hidden = RegExp(r'display\s*:\s*none\b', caseSensitive: false);
final _wrap = RegExp(r'flex-wrap\s*:\s*wrap\b', caseSensitive: false);
final _columns = RegExp(r'grid-template-columns\s*:\s*([\d.]+)(%|px)\s+1fr\b', caseSensitive: false);

class DesktopHtmlFactory extends html.WidgetFactory {
  @override
  String? urlFull(String url) => super.urlFull(url) ?? (resolveWorkspaceLink(url) == null ? null : url);

  @override
  Widget? customWidgetBuilder(dom.Element element) {
    if (element.localName != 'video') return super.customWidgetBuilder(element);
    final src = element.attributes['src'] ?? element.querySelector('source[src]')?.attributes['src'];
    if (src == null || src.isEmpty) return null;
    final poster = element.attributes['poster'];
    final caption = element.attributes['title'] ?? imageDisplayName(src);
    return Material(
      color: Colors.black87,
      child: InkWell(
        onTap: () => onTapUrl(src),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (poster != null && _canLoad(poster)) IgnorePointer(child: MarkdownImage(url: poster)),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(AppIcons.playVideo, color: Colors.white, size: 32),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(caption, style: const TextStyle(color: Colors.white)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _canLoad(String url) {
    final source = imageSourceOf(url);
    return source is WorkspaceImageSource || source is DataImageSource;
  }

  @override
  Widget? buildImageWidget(html.BuildTree tree, html.ImageSource src) {
    if (_canLoad(src.url)) {
      return MarkdownImage(url: src.url);
    }
    return null;
  }

  @override
  ImageProvider? imageProviderFromFileUri(String url) => null;
  @override
  ImageProvider? imageProviderFromAsset(String url) => null;
  @override
  ImageProvider? imageProviderFromNetwork(String url) => null;

  @override
  Widget? buildFlex(
    html.BuildTree tree,
    List<Widget> children, {
    CrossAxisAlignment crossAxisAlignment = CrossAxisAlignment.center,
    required Axis direction,
    MainAxisAlignment mainAxisAlignment = MainAxisAlignment.start,
    double spacing = 0,
    TextBaseline textBaseline = TextBaseline.alphabetic,
    TextDirection textDirection = TextDirection.ltr,
  }) {
    final style = tree.element.attributes['style'] ?? '';
    if (_grid.hasMatch(style)) {
      final columns = _columns.firstMatch(style);
      final width = columns == null ? null : double.tryParse(columns[1]!);
      return LayoutBuilder(
        builder: (context, box) {
          if (columns != null && width != null && children.length == 2 && box.hasBoundedWidth) {
            final first = columns[2] == '%' ? box.maxWidth * width / 100 : width;
            if (box.maxWidth - first - spacing >= 240) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: spacing,
                children: [
                  SizedBox(width: first, child: children.first),
                  Expanded(child: children.last),
                ],
              );
            }
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: spacing, children: children);
        },
      );
    }
    if (direction == Axis.horizontal && _wrap.hasMatch(style)) {
      final textLinks = tree.element.children.every((e) => e.localName == 'a' && e.children.isEmpty);
      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        textDirection: textDirection,
        children: textLinks ? [for (final child in children) IntrinsicWidth(child: child)] : children,
      );
    }
    return super.buildFlex(
      tree,
      children,
      crossAxisAlignment: crossAxisAlignment,
      direction: direction,
      mainAxisAlignment: mainAxisAlignment,
      spacing: spacing,
      textBaseline: textBaseline,
      textDirection: textDirection,
    );
  }
}
