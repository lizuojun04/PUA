import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';

import '../../l10n/l10n.dart';
import '../common/tool_glyph.dart';
import 'dsh_ui/dsh_ui_model.dart' show DshUiParse, DshUiParsed;
import 'dsh_ui/dsh_ui_plugin.dart';
import '../../state/sessions_state.dart' show localWorkspaceDir;
import 'render/code_block.dart' show languageForPath;
import 'render/diff_view.dart';

DshUiParse? toolCardParse(ToolChatItem item) {
  if (item.status != ToolStatus.succeeded) return null;
  final meta = item.meta;
  if (meta is! Map || !meta.containsKey(toolCardViewKey)) return null;
  return parsePluginView(meta[toolCardViewKey], budget: PluginViewBudget.toolCard);
}

MediaMeta? toolMedia(ToolChatItem item) {
  final meta = item.meta;
  if (meta is! Map || !meta.containsKey(mediaMetaKey)) return null;
  final cached = _media[meta];
  if (cached != null) return cached.$1;
  final parsed = MediaMeta.fromToolMeta(meta);
  _media[meta] = (parsed,);
  return parsed;
}

final _media = Expando<(MediaMeta?,)>('media');

typedef QuestionReply = ({String id, String question, String answer});

final _questionReplies = Expando<List<QuestionReply>>('question replies');

List<QuestionReply> toolQuestionReplies(ToolChatItem item) {
  if (item.name != 'ask_user_question' || item.status != ToolStatus.succeeded) return const [];
  return _questionReplies[item] ??= _parseQuestionReplies(item);
}

List<QuestionReply> _parseQuestionReplies(ToolChatItem item) {
  final questions = ToolView._decode(item.arguments)?['questions'];
  final answers = ToolView._decode(item.resultText)?['answers'];
  if (questions is! List || answers is! List || answers.isEmpty) return const [];
  final labels = <String, String>{};
  for (final question in questions) {
    if (question is! Map) return const [];
    final id = question['id'];
    final text = question['question'];
    if (id is! String || id.isEmpty || text is! String || text.trim().isEmpty || labels.containsKey(id)) {
      return const [];
    }
    final header = question['header'];
    labels[id] = header is String && header.trim().isNotEmpty ? header : text;
  }
  final replies = <QuestionReply>[];
  final seen = <String>{};
  for (final answer in answers) {
    if (answer is! Map) return const [];
    final id = answer['id'];
    final selected = answer['selected'];
    final custom = answer['custom'];
    if (id is! String ||
        !labels.containsKey(id) ||
        !seen.add(id) ||
        selected is! List ||
        selected.any((value) => value is! String || value.trim().isEmpty) ||
        (custom != null && custom is! String)) {
      return const [];
    }
    final text = [...selected.cast<String>(), if (custom is String && custom.trim().isNotEmpty) custom].join('\n');
    if (text.isEmpty) return const [];
    replies.add((id: id, question: labels[id]!, answer: text));
  }
  return List.unmodifiable(replies);
}

bool hasToolCard(ToolChatItem item) =>
    toolCardParse(item) is DshUiParsed || toolMedia(item) != null || toolQuestionReplies(item).isNotEmpty;


enum ToolCardPlacement {
  inline,

  cardOnly,

  rowOnly,
}

const _sandboxUnavailableMarker = 'no sandbox backend is usable';

const _partialSearchMarker = '(Incomplete result: ripgrep reported an error for part of this search';

class ToolView {
  ToolView._(this.item);

  factory ToolView.of(ToolChatItem item, [ToolView? previous]) =>
      previous != null && previous.matches(item) ? previous : ToolView._(item);

  final ToolChatItem item;
  final _locale = AppLocale.current;

  late final Map<String, Object?>? args = _decode(item.arguments);

  String get name => item.name;

  bool matches(ToolChatItem other) => _locale == AppLocale.current && sameInput(item, other);

  static bool sameInput(ToolChatItem item, ToolChatItem other) =>
      identical(item, other) ||
      (other.callId == item.callId &&
          other.name == item.name &&
          other.status == item.status &&
          other.arguments == item.arguments &&
          identical(other.resultParts, item.resultParts) &&
          identical(other.meta, item.meta) &&
          other.failure == item.failure &&
          other.pendingApproval?.eventId == item.pendingApproval?.eventId);

  static Map<String, Object?>? _decode(String raw) {
    if (!raw.trimRight().endsWith('}')) return null;
    try {
      final value = jsonDecode(raw);
      return value is Map<String, Object?> ? value : null;
    } on FormatException {
      return null;
    }
  }

  static final _argPatterns = <String, RegExp>{};
  static final _escape = RegExp(r'\\(u[0-9a-fA-F]{4}|.)');
  static final _whitespace = RegExp(r'\s+');
  static final _httpScheme = RegExp(r'^https?://');
  static final _numberedLine = RegExp(r'^(\d+): ?(.*)$');
  static const _maxSummaryInput = 512;

  String? arg(String key) {
    final value = args?[key];
    if (value is String) return value;
    if (args != null) return null;
    final pos = item.arguments.indexOf('"$key"');
    if (pos < 0) return null;
    final pattern = _argPatterns[key] ??= RegExp('"${RegExp.escape(key)}"\\s*:\\s*"((?:[^"\\\\]|\\\\.)*)');
    final match = pattern.matchAsPrefix(item.arguments, pos) ?? pattern.allMatches(item.arguments, pos).firstOrNull;
    if (match == null) return null;
    return _unescape(match.group(1)!);
  }

  static String _unescape(String s) {
    if (!s.contains(r'\')) return s;
    return s.replaceAllMapped(_escape, (m) {
      final e = m.group(1)!;
      return switch (e[0]) {
        'n' => '\n',
        't' => '\t',
        'r' => '',
        'u' when e.length == 5 => String.fromCharCode(int.parse(e.substring(1), radix: 16)),
        _ => e,
      };
    });
  }

  bool get isTerminal => const {'bash', 'pwsh', 'job_output'}.contains(name);

  bool get isActive => switch (item.status) {
    ToolStatus.streaming || ToolStatus.running || ToolStatus.awaitingApproval => true,
    _ => false,
  };

  late final bool sandboxBlocked =
      item.status == ToolStatus.failed &&
      ((item.resultText.contains(_sandboxUnavailableMarker)) ||
          (item.failure?.reason?.contains(_sandboxUnavailableMarker) ?? false));

  late final bool searchIncomplete =
      (name == 'grep' || name == 'glob') &&
      item.status == ToolStatus.succeeded &&
      item.resultText.contains(_partialSearchMarker);

  String get shownResultText {
    if (!searchIncomplete) return item.resultText;
    final at = item.resultText.indexOf(_partialSearchMarker);
    final end = item.resultText.indexOf(')', at);
    return (item.resultText.substring(0, at) + (end < 0 ? '' : item.resultText.substring(end + 1))).trimRight();
  }

  String get verb {
    if (name == 'str_replace_editor') {
      return switch (arg('command')) {
        'view' => appL10n.activityToolRead,
        'create' => appL10n.activityToolWrite,
        _ => appL10n.commonEdit,
      };
    }
    if (name.isEmpty) return appL10n.activityToolCall;
    return ToolGlyphs.labelFor(name);
  }

  bool get isFileTool => const {'read', 'write', 'edit', 'str_replace_editor', 'read_image'}.contains(name);

  String? get path => arg('file_path') ?? arg('path');

  String? get command => isTerminal ? arg('command') : null;

  bool get summaryIsCode => switch (name) {
    'bash' ||
    'pwsh' ||
    'read' ||
    'write' ||
    'edit' ||
    'str_replace_editor' ||
    'read_image' ||
    'grep' ||
    'glob' ||
    'job_output' ||
    'job_kill' => true,
    _ => false,
  };

  String get summary => _summary();

  DshUiParse? get pluginView => toolCardParse(item);

  late final MediaMeta? media = toolMedia(item);

  late final List<QuestionReply> questionReplies = toolQuestionReplies(item);

  String? get pluginTitle => switch (pluginView) {
    DshUiParsed(:final view) => view.title,
    _ => null,
  };

  String _summary() {
    String oneLine(String s) {
      final trimmed = s.trimLeft();
      if (trimmed.isEmpty) return '';
      var end = trimmed.length;
      if (end > _maxSummaryInput) {
        end = _maxSummaryInput;
        if ((trimmed.codeUnitAt(end - 1) & 0xFC00) == 0xD800) end--;
      }
      final truncated = end < trimmed.length;
      final prefix = truncated ? trimmed.substring(0, end) : trimmed;
      final normalized = prefix.trimRight().replaceAll(_whitespace, ' ');
      return truncated ? '$normalized…' : normalized;
    }

    switch (name) {
      case 'bash' || 'pwsh':
        return oneLine(arg('command') ?? arg('description') ?? '');
      case 'present' when args?['files'] is List:
        return [
          for (final file in args!['files'] as List)
            if (file is Map && file['path'] is String) (file['path'] as String).split('/').last,
        ].join(appL10n.activityToolListSeparator);
      case 'read' || 'write' || 'edit' || 'read_image' || 'str_replace_editor' || 'present':
        final p = path;
        return p == null ? '' : displayPath(p);
      case 'grep':
        final pattern = arg('pattern') ?? '';
        final where = arg('path');
        return where == null || where.isEmpty ? pattern : '$pattern · ${displayPath(where)}';
      case 'glob':
        return arg('pattern') ?? '';
      case 'web_fetch':
        return (arg('url') ?? '').replaceFirst(_httpScheme, '');
      case 'web_search':
        return arg('query') ?? '';
      case 'todo_write':
        final todos = args?['todos'];
        return todos is List ? appL10n.commonItemCount(todos.length) : '';
      case 'job_output' || 'job_kill':
        return arg('job_id') ?? arg('id') ?? '';
      case 'ask_user_question':
        final questions = args?['questions'];
        if (questions is List && questions.isNotEmpty) {
          final first = questions.first;
          if (first is Map && first['question'] is String) {
            return oneLine(first['question'] as String);
          }
        }
        return '';
      case 'subagent' || 'send_message' || 'workflow' || 'ralph':
        return oneLine(arg('description') ?? arg('prompt') ?? '');
      case 'skill':
        return arg('name') ?? arg('skill') ?? '';
    }
    for (final key in const [
      'command',
      'file_path',
      'path',
      'pattern',
      'query',
      'url',
      'description',
      'prompt',
      'name',
    ]) {
      final value = arg(key);
      if (value != null && value.trim().isNotEmpty) return oneLine(value);
    }
    final map = args;
    if (map != null) {
      for (final value in map.values) {
        if (value is String && value.trim().isNotEmpty) return oneLine(value);
      }
    }
    return '';
  }

  late final String prettyArguments = _pretty();

  String _pretty() {
    final map = args;
    if (map == null) return item.arguments;
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  late final List<ImageAttachment> images = item.status == ToolStatus.succeeded
      ? item.resultParts.whereType<ImagePart>().map((part) => part.attachment).toList(growable: false)
      : const [];

  String? get imagePath {
    if (item.status != ToolStatus.succeeded || images.isNotEmpty || name != 'read_image') return null;
    final meta = item.meta;
    return meta is Map && meta['path'] is String ? meta['path'] as String : path;
  }

  bool get hasImages => images.isNotEmpty || imagePath != null;

  bool get hasInlineImagePreview =>
      hasImages &&
      media == null &&
      pluginView is! DshUiParsed &&
      (name == 'read_image' || (name == 'read' && images.isNotEmpty));

  String get resultText => item.resultText;

  late final DshPhoneResult? phoneResult = _phoneResult();

  DshPhoneResult? _phoneResult() {
    if (!name.startsWith('mcp__phone__') || isActive) return null;
    final text = item.resultText;
    final start = text.indexOf('{');
    if (start < 0) return null;
    try {
      return DshPhoneResult.fromJson(jsonDecode(text.substring(start)));
    } catch (_) {
      return null;
    }
  }

  String? get failureText {
    if (item.status != ToolStatus.failed) return null;
    final text = item.resultText.trim();
    if (text.isNotEmpty) return text;
    return item.failure?.reason ?? item.failure?.code;
  }


  late final List<DiffLine>? diff = _diff();

  late final List<({String? oldText, String newText})>? changeBlocks = _changeBlocks();

  List<({String? oldText, String newText})>? _changeBlocks() {
    final fromMeta = _diffsFromMeta(item.meta);
    if (fromMeta != null) return fromMeta;
    if (name == 'edit') {
      final from = arg('old_string');
      final to = arg('new_string');
      if (from != null && to != null) return [(oldText: from, newText: to)];
    }
    if (name == 'str_replace_editor' && arg('command') == 'str_replace') {
      final from = arg('old_str');
      final to = arg('new_str');
      if (from != null && to != null) return [(oldText: from, newText: to)];
    }
    return null;
  }

  late final List<List<DiffLine>>? blockDiffs = changeBlocks == null
      ? null
      : [for (final block in changeBlocks!) computeLineDiff(block.oldText ?? '', block.newText)];

  List<DiffLine>? _diff() {
    final blocks = blockDiffs;
    if (blocks != null && blocks.isNotEmpty) return _merge(blocks);
    if (looksLikeUnifiedDiff(item.resultText)) {
      return parseUnifiedDiff(item.resultText);
    }
    return null;
  }

  static List<DiffLine> _merge(List<List<DiffLine>> blocks) {
    if (blocks.length == 1) return blocks.single;
    return [
      for (var i = 0; i < blocks.length; i++) ...[
        DiffLine(DiffLineKind.hunk, appL10n.activityDiffBlockMarker(i + 1, blocks.length)),
        ...blocks[i],
      ],
    ];
  }

  static List<({String? oldText, String newText})>? _diffsFromMeta(Object? meta) {
    if (meta is! Map) return null;
    final diffs = meta['diffs'];
    if (diffs is! List || diffs.isEmpty) return null;
    final out = <({String? oldText, String newText})>[];
    for (final d in diffs) {
      if (d is! Map) continue;
      final newText = d['newText'];
      if (newText is! String) continue;
      final oldText = d['oldText'];
      out.add((oldText: oldText is String ? oldText : null, newText: newText));
    }
    return out.isEmpty ? null : out;
  }

  String? get writtenContent {
    if (name == 'write') return arg('content');
    if (name == 'str_replace_editor' && arg('command') == 'create') {
      return arg('file_text');
    }
    return null;
  }

  late final ({int added, int removed})? diffCounts = _counts();

  ({int added, int removed})? _counts() {
    if (item.status != ToolStatus.succeeded) return null;
    final lines = diff;
    if (lines != null) return diffStats(lines);
    final content = writtenContent;
    if (content != null && content.isNotEmpty) {
      return (added: '\n'.allMatches(content.trimRight()).length + 1, removed: 0);
    }
    return null;
  }

  late final ({String code, int firstLine, String? language})? readWindow = readFresh();

  ({String code, int firstLine, String? language})? readFresh() {
    if (name != 'read' || item.status != ToolStatus.succeeded) return null;
    final meta = item.meta;
    final p = path;
    String? language = p == null ? null : languageForPath(p);
    if (meta is Map && meta['lines'] is List) {
      final lines = <String>[];
      int? first;
      for (final line in meta['lines'] as List) {
        if (line is! Map) continue;
        final number = line['number'];
        final text = line['text'];
        if (number is! int || text is! String) continue;
        first ??= number;
        lines.add(text);
      }
      if (meta['lang'] is String) language ??= meta['lang'] as String;
      if (first != null) {
        return (code: lines.join('\n'), firstLine: first, language: language);
      }
    }
    final lines = <String>[];
    int? first;
    for (final raw in item.resultText.split('\n')) {
      final m = _numberedLine.firstMatch(raw);
      if (m == null) {
        if (first != null) break;
        continue;
      }
      first ??= int.parse(m.group(1)!);
      lines.add(m.group(2)!);
    }
    if (first == null) return null;
    return (code: lines.join('\n'), firstLine: first, language: language);
  }
}

String displayPath(String path) {
  final prefix = '$localWorkspaceDir/';
  if (path.startsWith(prefix)) return path.substring(prefix.length);
  if (path == localWorkspaceDir) return '.';
  return path;
}

extension PhoneResultText on DshPhoneResult {
  bool get _unsupported => code == 'unsupported';

  bool get isFault => switch (status) {
    DshPhoneStatus.failed => !_unsupported,
    DshPhoneStatus.timedOut => true,
    _ => false,
  };

  String get word => switch (status) {
    DshPhoneStatus.succeeded when evidence == DshPhoneEvidence.openedUi => appL10n.systemActionsOpenedUi,
    DshPhoneStatus.succeeded when evidence == DshPhoneEvidence.userConfirmed => appL10n.phoneDecisionContinued,
    DshPhoneStatus.succeeded when effect == DshPhoneEffect.reminderScheduled => appL10n.harmonyReminderSet,
    DshPhoneStatus.succeeded => appL10n.phoneDecisionDone,
    DshPhoneStatus.unknown => appL10n.systemActionsResultUnknown,
    DshPhoneStatus.cancelled => appL10n.commonStopped,
    DshPhoneStatus.timedOut => appL10n.phoneDecisionTimeout,
    DshPhoneStatus.failed when _unsupported => appL10n.systemActionsNotSupported,
    DshPhoneStatus.failed => appL10n.systemActionsNotRun,
  };

  String get sentence => switch (status) {
    DshPhoneStatus.succeeded => switch (effect) {
      DshPhoneEffect.openedUi => appL10n.systemActionsResultOpened,
      DshPhoneEffect.notificationPublished => appL10n.systemActionsResultNotified,
      DshPhoneEffect.clipboardWritten => appL10n.systemActionsResultClipboard,
      DshPhoneEffect.reminderScheduled => appL10n.systemActionsResultReminder,
      DshPhoneEffect.none => appL10n.systemActionsResultContinued,
    },
    DshPhoneStatus.unknown => appL10n.systemActionsResultUnknownDetail,
    DshPhoneStatus.cancelled => appL10n.systemActionsResultStopped,
    DshPhoneStatus.timedOut => appL10n.systemActionsResultTimeout,
    DshPhoneStatus.failed => switch (code) {
      'unsupported' => appL10n.systemActionsResultUnsupported,
      'not_foreground' => appL10n.systemActionsResultOffScreen,
      'native_unavailable' || 'owner_retired' || 'closed' => appL10n.systemActionsResultUnavailable,
      'reminder_refused' when !AppLocale.isChinese => appL10n.harmonyReminderRefused,
      _ => !AppLocale.isChinese ? appL10n.systemActionsResultNotRun : message,
    },
  };
}
