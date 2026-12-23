import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/l10n.dart';
import '../../share_code/conversation_redact.dart' show redactText;
import '../../state/app_notes.dart';
import '../../state/chat_state.dart';
import '../../update/update_config.dart' show updateRepo;
import '../chat/dsh_ui/dsh_ui.dart';
import '../chat/run_info.dart' show formatSpan;

const dshGoProjectUrl = 'https://github.com/$updateRepo';

@immutable
sealed class ShareBlock {
  const ShareBlock();
}

final class ShareQuestion extends ShareBlock {
  const ShareQuestion(this.text, {this.images = const []});
  final String text;
  final List<ShareImage> images;
}

final class ShareAnswer extends ShareBlock {
  const ShareAnswer(this.markdown, {this.turn});
  final String markdown;
  final int? turn;
}

final class ShareFile extends ShareBlock {
  const ShareFile({
    required this.name,
    required this.typeLabel,
    this.description,
    this.image,
    this.excerpt,
    this.excerptLanguage,
  });

  final String name;

  final String typeLabel;
  final String? description;
  final ImageProvider? image;

  final String? excerpt;
  final String? excerptLanguage;
}

final class SharePlugin extends ShareBlock {
  const SharePlugin({
    required this.name,
    required this.title,
    this.author,
    this.description,
    this.icon,
    this.facts = const [],
  });

  final String name;
  final String title;
  final String? author;
  final String? description;

  /// `https://` or `data:` image, as in the market index.
  final String? icon;

  final List<(String, String)> facts;
}


@immutable
sealed class ShareImage {
  const ShareImage();

  double? get aspect => null;
}

final class ShareAttachmentImage extends ShareImage {
  const ShareAttachmentImage(this.attachment);

  final ImageAttachment attachment;

  String get attachmentId => attachment.attachmentId;

  @override
  double? get aspect {
    final w = attachment.width, h = attachment.height;
    return w != null && h != null && w > 0 && h > 0 ? w / h : null;
  }
}

final class ShareUrlImage extends ShareImage {
  const ShareUrlImage(this.url, {this.turn});
  final String url;
  final int? turn;
}

final class ShareProvidedImage extends ShareImage {
  const ShareProvidedImage(this.provider, {this.knownAspect});

  final ImageProvider provider;

  final double? knownAspect;

  @override
  double? get aspect => knownAspect;
}

abstract final class ShareGalleryLayout {
  static const gap = 4.0;

  static const radius = 14.0;
  static const innerRadius = 4.0;

  static const questionWidth = 240.0;

  static const answerMaxHeight = 400.0;
  static const questionMaxHeight = 240.0;

  static double frameAspect({required bool question}) => question ? 1 : 4 / 3;

  static double fallbackAspect({required bool question}) => question ? 1 : 4 / 3;

  static int cells(int count) => count > 4 ? 4 : count;

  static Size single(double width, double aspect, {required bool question}) {
    final maxHeight = question ? questionMaxHeight : answerMaxHeight;
    var w = width;
    var h = w / aspect;
    if (h > maxHeight) {
      h = maxHeight;
      w = h * aspect;
    }
    return Size(w, h);
  }

  static double height(int count, double width, {required bool question, double? aspect}) {
    if (count <= 0) return 0;
    if (count == 1) {
      return single(width, aspect ?? fallbackAspect(question: question), question: question).height;
    }
    if (count == 2) return (width - gap) / 2;
    return width / frameAspect(question: question);
  }
}


@immutable
class ShareProcessItem {
  const ShareProcessItem(this.label, this.count, {required this.tool});

  final String label;
  final int count;

  final String tool;

  @override
  bool operator ==(Object other) =>
      other is ShareProcessItem && other.label == label && other.count == count && other.tool == tool;

  @override
  int get hashCode => Object.hash(label, count, tool);

  @override
  String toString() => '$label $count';
}

@immutable
class ShareContent {
  const ShareContent({
    this.title,
    required this.blocks,
    this.model,
    this.stats,
    this.process = const [],
    this.link = dshGoProjectUrl,
    this.sessionId,
  });

  final String? title;
  final List<ShareBlock> blocks;

  final String? model;

  final String? stats;

  final List<ShareProcessItem> process;

  final String link;

  final String? sessionId;

  bool get hasQuestion => blocks.any((b) => b is ShareQuestion);
  bool get hasMeta => model != null || stats != null || process.isNotEmpty;
  bool get isConversation => blocks.any((b) => b is ShareAnswer || b is ShareQuestion);

  List<String> get metaPills => [
    ?model,
    if (stats case final s?)
      for (final part in s.split(' · '))
        if (part.trim().isNotEmpty) part.trim(),
  ];

  ShareContent copyWith({List<ShareBlock>? blocks, String? sessionId}) => ShareContent(
    title: title,
    blocks: blocks ?? this.blocks,
    model: model,
    stats: stats,
    process: process,
    link: link,
    sessionId: sessionId ?? this.sessionId,
  );
}


String shareQuestionText(String text) => redactText(text).replaceAll(RegExp(r'\n\s*\n+'), '\n').trim();

String? shareTitleText(String? title) {
  final t = title?.trim();
  if (t == null || t.isEmpty) return null;
  return redactText(t);
}

final _image = RegExp(
  r'\[!\[([^\]\n]*)\]\(((?:[^()\n]|\([^()\n]*\))*)\)\]\([^)\n]*\)|!\[([^\]\n]*)\]\(((?:[^()\n]|\([^()\n]*\))*)\)',
);
final _fence = RegExp(r'^\s{0,3}(`{3,}|~{3,})(.*)$');

String _imageUrl(Match m) {
  final raw = (m.group(2) ?? m.group(4) ?? '').trim();
  final titled = RegExp(r'''^(\S+)\s+["'(].*$''').firstMatch(raw);
  return titled?.group(1) ?? raw;
}

bool _closes(String line, String fence) {
  final close = _fence.firstMatch(line);
  return close != null &&
      close.group(1)![0] == fence[0] &&
      close.group(1)!.length >= fence.length &&
      close.group(2)!.trim().isEmpty;
}

String shareMarkdown(String markdown, {bool images = false}) {
  final plain = dshUiPlainText(markdown);
  final kept = <String>[];
  final guarded = images
      ? plain.replaceAllMapped(_image, (m) {
          kept.add('![](${_imageUrl(m)})');
          return '${kept.length - 1}';
        })
      : plain;
  final masked = redactText(guarded);
  final out = <String>[];
  String? fence;
  for (final line in masked.split('\n')) {
    if (fence != null) {
      if (_closes(line, fence)) fence = null;
      out.add(line);
      continue;
    }
    if (_fence.firstMatch(line) case final open?) {
      fence = open.group(1);
      out.add(line);
      continue;
    }
    out.add(
      images
          ? line
          : line.replaceAllMapped(_image, (m) {
              final alt = (m.group(1) ?? m.group(3) ?? '').trim();
              return alt.isEmpty ? '' : appL10n.viewShareAltMarker(alt);
            }),
    );
  }
  final text = out.join('\n').trim();
  if (!images) return text;
  return text.replaceAllMapped(RegExp('(\\d+)'), (m) => kept[int.parse(m.group(1)!)]);
}

@immutable
class ShareSegment {
  const ShareSegment.text(this.text) : code = false, language = null, images = const [];
  const ShareSegment.code(this.text, this.language) : images = const [], code = true;
  const ShareSegment.images(this.images) : text = '', code = false, language = null;

  final String text;
  final bool code;

  final String? language;

  final List<String> images;

  bool get isImages => images.isNotEmpty;
}

final _bareMarker = RegExp(r'^\s*(?:(?:[-*+]|\d+[.)])\s*)?$');

(List<String>, List<String>) _splitImages(List<String> lines) {
  final urls = <String>[];
  final text = <String>[];
  for (final line in lines) {
    if (!line.contains('![')) {
      text.add(line);
      continue;
    }
    final rest = line.replaceAllMapped(_image, (m) {
      final url = _imageUrl(m);
      if (url.isNotEmpty) urls.add(url);
      return '';
    });
    if (!_bareMarker.hasMatch(rest)) text.add(rest.trimRight());
  }
  return (text, urls);
}

List<ShareSegment> shareSegments(String markdown) {
  final out = <ShareSegment>[];
  final text = <String>[];
  void flush() {
    final joined = text.join('\n\n').trim();
    if (joined.isNotEmpty) out.add(ShareSegment.text(joined));
    text.clear();
  }

  for (final chunk in _chunks(markdown)) {
    if (!chunk.code) {
      final (lines, urls) = _splitImages(chunk.lines);
      if (lines.isNotEmpty) text.add(lines.join('\n'));
      if (urls.isEmpty) continue;
      flush();
      if (out.lastOrNull case final last? when last.isImages) {
        out[out.length - 1] = ShareSegment.images([...last.images, ...urls]);
      } else {
        out.add(ShareSegment.images(urls));
      }
      continue;
    }
    flush();
    final open = _fence.firstMatch(chunk.lines.first)!;
    final info = open.group(2)!.trim();
    final closed = chunk.lines.length > 1 && _closes(chunk.lines.last, open.group(1)!);
    final body = chunk.lines.sublist(1, closed ? chunk.lines.length - 1 : chunk.lines.length);
    out.add(ShareSegment.code(body.join('\n'), info.isEmpty ? null : info.split(RegExp(r'\s+')).first));
  }
  flush();
  return out;
}

class _Chunk {
  _Chunk(this.lines, {this.code = false});
  final List<String> lines;
  final bool code;
}

List<_Chunk> _chunks(String markdown) {
  final chunks = <_Chunk>[];
  var current = <String>[];
  void flush() {
    if (current.isNotEmpty) chunks.add(_Chunk(current));
    current = <String>[];
  }

  final lines = markdown.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final open = _fence.firstMatch(line);
    if (open != null) {
      flush();
      final marker = open.group(1)!;
      final code = <String>[line];
      i++;
      while (i < lines.length) {
        code.add(lines[i]);
        if (_closes(lines[i], marker)) break;
        i++;
      }
      chunks.add(_Chunk(code, code: true));
      continue;
    }
    if (line.trim().isEmpty) {
      flush();
    } else {
      current.add(line);
    }
  }
  flush();
  return chunks;
}


String? shareStats(TurnTrace? trace) {
  if (trace == null) return null;
  final parts = [
    if (trace.duration case final d?) formatSpan(d),
    if (trace.steps > 0) appL10n.viewShareSteps(trace.steps),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

String? shareStatsOf(Iterable<TurnTrace?> traces) {
  final list = traces.toSet().toList();
  if (list.isEmpty || list.contains(null)) return null;
  if (list.length == 1) return shareStats(list.single);
  final turns = list.cast<TurnTrace>();
  var time = Duration.zero;
  var timed = true;
  var steps = 0;
  for (final t in turns) {
    final d = t.duration;
    if (d == null) {
      timed = false;
    } else {
      time += d;
    }
    steps += t.steps;
  }
  final parts = [if (timed) formatSpan(time), if (steps > 0) appL10n.viewShareSteps(steps)];
  return parts.isEmpty ? null : parts.join(' · ');
}

String? shareProcessLabel(String tool) => switch (tool) {
  'web_search' => appL10n.viewShareWebSearch,
  'web_fetch' => appL10n.viewShareOpenPage,
  'bash' || 'pwsh' => appL10n.viewShareRunCommand,
  'read' || 'read_image' || 'grep' || 'glob' => appL10n.viewShareReadFile,
  'write' || 'edit' || 'str_replace_editor' => appL10n.viewShareEditFile,
  'subagent' => appL10n.viewShareSubagent,
  'skill' => appL10n.viewShareSkill,
  'present' => appL10n.viewSharePresentFiles,
  'workflow' || 'ralph' => appL10n.viewShareWorkflow,
  _ when tool.startsWith('mcp__') => appL10n.viewSharePlugin,
  _ => null,
};

List<ShareProcessItem> shareProcess(Iterable<TurnTrace?> traces, {int limit = 3}) {
  final counts = <String, int>{};
  final tools = <String, String>{};
  for (final trace in traces.toSet()) {
    if (trace == null) continue;
    for (final span in trace.spans) {
      if (span.kind != TraceKind.tool) continue;
      final tool = span.toolName;
      if (tool == null) continue;
      final label = shareProcessLabel(tool);
      if (label == null) continue;
      counts[label] = (counts[label] ?? 0) + 1;
      tools.putIfAbsent(label, () => tool);
    }
  }
  final order = counts.keys.toList();
  final ranked = [...order]
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0 ? byCount : order.indexOf(a).compareTo(order.indexOf(b));
    });
  return [for (final label in ranked.take(limit)) ShareProcessItem(label, counts[label]!, tool: tools[label]!)];
}

TurnTrace? turnOf(List<TurnTrace> turns, int? seq) {
  if (seq == null) return null;
  for (final trace in turns.reversed) {
    if (trace.startSeq <= seq && (trace.endSeq == null || seq <= trace.endSeq!)) return trace;
  }
  return null;
}

bool _isPrompt(ChatItem item) =>
    item is UserChatItem &&
    (item.text.trim().isNotEmpty || item.images.isNotEmpty) &&
    dshUiReplyChip(item.text) == null;

UserChatItem? questionFor(List<ChatItem> items, ChatItem reply) {
  final index = items.indexWhere((i) => i.key == reply.key);
  for (var i = (index < 0 ? items.length : index) - 1; i >= 0; i--) {
    final item = items[i];
    if (_isPrompt(item)) return item as UserChatItem;
  }
  return null;
}

ShareQuestion shareQuestionOf(UserChatItem item, {bool images = true}) => ShareQuestion(
  shareQuestionText(withoutAppNotes(item.text)),
  images: [
    if (images)
      for (final image in item.images)
        if (image.attachmentId.isNotEmpty) ShareAttachmentImage(image),
  ],
);

int? _imageTurn(ChatState state, AssistantChatItem reply) {
  final key = reply.rowKey;
  final match = key == null ? null : RegExp(r'^m([0-9]+)[.]').firstMatch(key);
  return match == null ? turnOf(state.turns, reply.seq)?.turn : int.tryParse(match.group(1)!);
}

ShareContent shareContentForReply(
  ChatState state,
  AssistantChatItem message, {
  String? sessionId,
  bool images = true,
  bool tools = true,
}) {
  final reply = state.items.whereType<AssistantChatItem>().where((i) => i.key == message.key).firstOrNull ?? message;
  final question = questionFor(state.items, reply);
  final trace = turnOf(state.turns, reply.seq);
  return ShareContent(
    title: shareTitleText(state.title),
    blocks: [
      if (question != null) shareQuestionOf(question, images: images),
      ShareAnswer(shareMarkdown(reply.text, images: images), turn: _imageTurn(state, reply)),
    ],
    model: reply.model ?? trace?.lastModel.model ?? state.model?.model,
    stats: shareStats(trace),
    process: tools ? shareProcess([trace]) : const [],
    sessionId: sessionId,
  );
}

List<ChatItem> shareableItems(List<ChatItem> items) => [
  for (final item in items)
    if (_isPrompt(item))
      item
    else if (item is AssistantChatItem && !item.streaming && item.text.trim().isNotEmpty)
      item,
];

ShareContent shareContentForItems(
  ChatState state,
  Set<String> keys, {
  String? sessionId,
  bool images = true,
  bool tools = true,
}) {
  final picked = [
    for (final item in shareableItems(state.items))
      if (keys.contains(item.key)) item,
  ];
  final replies = picked.whereType<AssistantChatItem>().toList();
  final traces = [for (final r in replies) turnOf(state.turns, r.seq)];
  final models = {for (final r in replies) r.model}..remove(null);
  return ShareContent(
    title: shareTitleText(state.title),
    blocks: [
      for (final item in picked)
        switch (item) {
          final UserChatItem prompt => shareQuestionOf(prompt, images: images),
          final AssistantChatItem reply => ShareAnswer(
            shareMarkdown(reply.text, images: images),
            turn: _imageTurn(state, reply),
          ),
          _ => throw StateError('not shareable'),
        },
    ],
    model: models.length == 1 ? models.single : (models.isEmpty ? state.model?.model : null),
    stats: shareStatsOf(traces),
    process: tools ? shareProcess(traces) : const [],
    sessionId: sessionId,
  );
}

Set<String> initialSelection(List<ChatItem> items, AssistantChatItem reply) => {
  ?questionFor(items, reply)?.key,
  reply.key,
};
