import 'package:gpt_markdown/plusparse/entities.dart' show decodeEntities;
import 'package:gpt_markdown/plusparse/plusparse.dart';

import 'markdown_image.dart';

final _picture = RegExp(r'\.(?:png|jpe?g|gif|webp|bmp|ico|svg|mp4|m4v|mov|webm|mkv|avi|3gp)$', caseSensitive: false);

bool pictureLink(String url) {
  final path = Uri.tryParse(url)?.pathSegments.lastOrNull;
  return path != null && _picture.hasMatch(path);
}

// Source offsets are needed only for automatic previews. Ask the same parser
// as the renderer which destinations are real links, and which share a paragraph.
class PictureLinks {
  PictureLinks(this.source, MarkdownHtml html) {
    if (!source.contains('](') || !_possible.hasMatch(source)) return;
    // A stable marker keeps an appended streaming tail from changing earlier spans.
    const marker = 'pua-picture-preview-';
    if (decodeEntities(source).contains(marker)) return;
    final probe = source.replaceAllMapped(_start, (m) => '${m[0]}$marker${m.end}/');
    final edits = <int, String>{};

    void paragraph(List<MdNode> children) {
      final links = <int, String>{};
      final images = <int, String>{};
      final companions = <int, int>{};
      int? lastOriginal;
      var continuationLines = 0;
      void visit(List<MdNode> nodes) {
        for (final node in nodes) {
          switch (node) {
            case MdText(:final text):
              if (links.isNotEmpty) continuationLines += '\n'.allMatches(text).length;
              if (lastOriginal != null && _words.hasMatch(text)) lastOriginal = null;
            case MdLineBreak():
              continuationLines++;
            case MdLink(:final url, :final children) when !children.any((n) => n is MdImage):
            case MdImage(:final url):
              if (!url.startsWith(marker)) continue;
              final slash = url.indexOf('/');
              final offset = int.tryParse(url.substring(marker.length, slash));
              if (offset == null) continue;
              final dest = url.substring(slash + 1);
              final previous = lastOriginal;
              lastOriginal = null;
              if (node is MdImage) {
                images[offset] = dest;
                if (previous != null && imageSourceOf(dest) is WebImageSource) {
                  companions[previous] = offset;
                }
              } else if (pictureLink(dest)) {
                links[offset] = dest;
                if (imageSourceOf(dest) is WorkspaceImageSource) lastOriginal = offset;
                continuationLines = 0;
              }
            case MdBold(:final children) ||
                MdItalic(:final children) ||
                MdStrike(:final children) ||
                MdUnderline(:final children) ||
                MdHighlight(:final children) ||
                MdSuperscript(:final children) ||
                MdSubscript(:final children):
              visit(children);
            case MdParagraph(:final children) ||
                MdHeading(:final children) ||
                MdBlockQuote(:final children) ||
                MdCheckbox(:final children) ||
                MdRadio(:final children):
              paragraph(children);
            case MdUnorderedList(:final items) || MdOrderedList(:final items):
              for (final item in items) {
                paragraph(item.children);
              }
            default:
              break;
          }
        }
      }

      visit(children);
      if (links.isEmpty) return;
      var end = source.indexOf('\n', links.keys.last);
      for (var i = 0; i < continuationLines && end >= 0; i++) {
        end = source.indexOf('\n', end + 1);
      }
      if (end < 0) end = source.length;
      final seen = <String>{};
      for (final entry in links.entries) {
        final url = entry.value;
        if (!seen.add(url)) continue;
        deferred.add(url);
        if (images.containsValue(url)) continue;
        if (companions[entry.key] case final at?) {
          final prefix = '$marker$at/';
          edits[at] = prefix;
          final web = images[at]!;
          previews[prefix + web] = (url, web);
          continue;
        }
        final key = '$marker${entry.key}';
        previews[key] = (url, null);
        edits[end] = '${edits[end] ?? ''}<br>![]($key)';
      }
    }

    paragraph(Plusparse.parse(probe, html: html).children);
    if (edits.isEmpty) return;
    final buffer = StringBuffer();
    var cursor = 0;
    for (final at in edits.keys.toList()..sort()) {
      buffer.write(source.substring(cursor, at));
      buffer.write(edits[at]);
      cursor = at;
    }
    source = (buffer..write(source.substring(cursor))).toString();
  }

  static final _words = RegExp(r'[\p{L}\p{N}]', unicode: true);
  static final _possible = RegExp(
    r'\.(?:png|jpe?g|webp|bmp|ico|gif|svg|mp4|m4v|mov|webm|mkv|avi|3gp)\b',
    caseSensitive: false,
  );
  static final _start = RegExp(r'\]\([ \t]*<?');
  String source;
  final deferred = <String>{};
  final previews = <String, (String, String?)>{};
}
