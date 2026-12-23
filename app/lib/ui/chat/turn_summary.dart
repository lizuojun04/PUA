import 'dart:collection';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../l10n/l10n.dart';
import 'render/diff_view.dart';
import 'tool_view.dart';

enum ToolKind { command, edit, read, search, web, agent, todo, other }

ToolKind toolKindOf(ToolChatItem tool) {
  switch (tool.name) {
    case 'bash' || 'pwsh':
      return ToolKind.command;
    case 'write' || 'edit':
      return ToolKind.edit;
    case 'str_replace_editor':
      return _cachedView(tool).arg('command') == 'view' ? ToolKind.read : ToolKind.edit;
    case 'read' || 'read_image':
      return ToolKind.read;
    case 'grep' || 'glob':
      return ToolKind.search;
    case 'web_fetch' || 'web_search':
      return ToolKind.web;
    case 'subagent' || 'subagent_fork' || 'send_message' || 'interrupt_agent' || 'workflow' || 'ralph':
      return ToolKind.agent;
    case 'todo_write':
      return ToolKind.todo;
    default:
      return ToolKind.other;
  }
}

class ToolSummary {
  const ToolSummary({
    this.commands = 0,
    this.editedFiles = 0,
    this.readFiles = 0,
    this.searches = 0,
    this.web = 0,
    this.agents = 0,
    this.todos = 0,
    this.other = 0,
    this.failed = 0,
    this.total = 0,
  });

  final int commands;
  final int editedFiles;
  final int readFiles;
  final int searches;
  final int web;
  final int agents;
  final int todos;
  final int other;

  final int failed;
  final int total;

  List<String> get segments => [
    if (commands > 0) appL10n.activitySummaryCommands(commands),
    if (editedFiles > 0) appL10n.activitySummaryEditedFiles(editedFiles),
    if (readFiles > 0) appL10n.activitySummaryReadFiles(readFiles),
    if (searches > 0) appL10n.activitySummarySearches(searches),
    if (web > 0) appL10n.activitySummaryWeb(web),
    if (agents > 0) appL10n.activitySummarySubagents(agents),
    if (todos > 0) appL10n.activitySummaryTodo,
    if (other > 0) appL10n.activitySummaryOther(other),
  ];

  String get label {
    final parts = segments;
    return parts.isEmpty ? appL10n.activitySummaryTotal(total) : parts.join(' · ');
  }
}

ToolSummary summarizeTools(Iterable<ToolChatItem> tools) {
  var commands = 0, searches = 0, web = 0, agents = 0, todos = 0, other = 0;
  var failed = 0, total = 0;
  final edited = <String>{};
  final read = <String>{};
  for (final tool in tools) {
    total++;
    final view = _cachedView(tool);
    if (view.sandboxBlocked) continue;
    if (tool.status == ToolStatus.failed && (view.phoneResult?.isFault ?? true)) failed++;
    final fileKey = _normalisePath(view.path) ?? '#${tool.callId}';
    final happened = switch (tool.status) {
      ToolStatus.failed || ToolStatus.denied || ToolStatus.cancelled => false,
      _ => true,
    };
    switch (toolKindOf(tool)) {
      case ToolKind.command:
        commands++;
      case ToolKind.edit:
        if (happened) edited.add(fileKey);
      case ToolKind.read:
        if (happened) read.add(fileKey);
      case ToolKind.search:
        searches++;
      case ToolKind.web:
        web++;
      case ToolKind.agent:
        agents++;
      case ToolKind.todo:
        todos++;
      case ToolKind.other:
        other++;
    }
  }
  return ToolSummary(
    commands: commands,
    editedFiles: edited.length,
    readFiles: read.length,
    searches: searches,
    web: web,
    agents: agents,
    todos: todos,
    other: other,
    failed: failed,
    total: total,
  );
}


class DiffHunk {
  const DiffHunk({required this.lines, required this.edit, this.oldStart, this.newStart});

  final List<DiffLine> lines;

  final int edit;

  final int? oldStart;

  final int? newStart;

  bool get numbered => newStart != null;

  int get oldCount => lines.where((l) => l.kind != DiffLineKind.add).length;
  int get newCount => lines.where((l) => l.kind != DiffLineKind.del).length;
}

class FileChange {
  const FileChange({
    required this.path,
    required this.created,
    required this.added,
    required this.removed,
    required this.lines,
    required this.edits,
    this.hunks = const [],
    this.lastCallId,
  });

  final String path;

  final bool created;
  final int added;
  final int removed;

  final List<DiffLine> lines;

  final int edits;

  final List<DiffHunk> hunks;

  final String? lastCallId;

  String get patch {
    final shown = shownPath;
    final out = StringBuffer()
      ..writeln(created ? '--- /dev/null' : '--- a/$shown')
      ..writeln('+++ b/$shown');
    for (final hunk in hunks) {
      final oldCount = hunk.oldCount;
      final newCount = hunk.newCount;
      final oldStart = oldCount == 0 ? 0 : (hunk.oldStart ?? 1);
      final newStart = newCount == 0 ? 0 : (hunk.newStart ?? 1);
      out.writeln('@@ -$oldStart,$oldCount +$newStart,$newCount @@');
      for (final line in hunk.lines) {
        out.writeln(line.text.isEmpty ? ' ' : line.text);
      }
    }
    return out.toString();
  }

  String get shownPath => displayPath(path);

  String get fileName {
    final shown = shownPath;
    final slash = shown.lastIndexOf('/');
    return slash < 0 ? shown : shown.substring(slash + 1);
  }

  String get directory {
    final shown = shownPath;
    final slash = shown.lastIndexOf('/');
    return slash <= 0 ? '' : shown.substring(0, slash);
  }
}

class TurnChanges {
  const TurnChanges({required this.afterKey, required this.files});

  final String afterKey;
  final List<FileChange> files;

  int get added => files.fold(0, (sum, f) => sum + f.added);
  int get removed => files.fold(0, (sum, f) => sum + f.removed);
}

List<FileChange> fileChangesOf(Iterable<ToolChatItem> tools) {
  final list = [
    for (final tool in tools)
      if (tool.status == ToolStatus.succeeded) tool,
  ];
  if (list.isEmpty) return const [];
  final language = AppLocale.current.languageCode;
  final last = list.last;
  final attached = _turnChangesByLast[last];
  if (attached != null && attached.language == language && _sameTools(attached.tools, list)) {
    return attached.changes;
  }
  final key = '$language|${list.first.callId}|${last.callId}|${list.length}';
  final hit = _changeCache[key];
  if (hit != null && _sameTools(hit.tools, list)) {
    _turnChangesByLast[last] = (language: language, tools: hit.tools, changes: hit.changes);
    return hit.changes;
  }
  final changes = _computeChanges(list);
  final stored = List<ToolChatItem>.of(list, growable: false);
  _turnChangesByLast[last] = (language: language, tools: stored, changes: changes);
  _changeCache.remove(key);
  _changeCache[key] = (tools: stored, changes: changes);
  if (_changeCache.length > _maxCachedTurns) {
    _changeCache.remove(_changeCache.keys.first);
  }
  return changes;
}

final _turnChangesByLast = Expando<({String language, List<ToolChatItem> tools, List<FileChange> changes})>(
  'turnChanges',
);
final _changeCache = <String, ({List<ToolChatItem> tools, List<FileChange> changes})>{};
const _maxCachedTurns = 200;

List<FileChange> sessionChangesOf(Iterable<ToolChatItem> tools) {
  final list = tools.where((tool) => tool.status == ToolStatus.succeeded).toList();
  final language = AppLocale.current.languageCode;
  final hit = _sessionChanges;
  if (hit != null && hit.language == language && _sameTools(hit.tools, list)) return hit.changes;
  final changes = _computeChanges(list);
  _sessionChanges = (language: language, tools: list, changes: changes);
  return changes;
}

({String language, List<ToolChatItem> tools, List<FileChange> changes})? _sessionChanges;

bool _sameTools(List<ToolChatItem> a, List<ToolChatItem> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!ToolView.sameInput(a[i], b[i])) return false;
  }
  return true;
}

List<FileChange> _computeChanges(List<ToolChatItem> tools) {
  if (!tools.any((tool) => toolKindOf(tool) == ToolKind.edit)) return [];
  final byPath = <String, _FileAccumulator>{};
  final known = <String, _KnownLines>{};
  for (final tool in tools) {
    if (tool.status != ToolStatus.succeeded) continue;
    final kind = toolKindOf(tool);
    if (kind == ToolKind.command) {
      known.clear();
      continue;
    }
    final view = _cachedView(tool);
    final path = _normalisePath(view.path);
    if (path == null) continue;
    if (kind == ToolKind.read) {
      if (view.readFresh() case final window?) {
        known[path] = _KnownLines(window.firstLine, () => window.code.split('\n'));
      }
      continue;
    }
    if (kind != ToolKind.edit) continue;
    final after = _writtenOf(view);
    final change = _changeOf(view, known[path], after);
    if (after != null) {
      known[path] = _KnownLines(1, () => _contentLines(after()));
    } else if (change != null && !change.tracked) {
      known.remove(path);
    }
    if (change == null) continue;
    byPath
        .putIfAbsent(path, () => _FileAccumulator(view.path!, created: change.created))
        .add(change.hunks, tool.callId);
  }
  return [for (final acc in byPath.values) acc.build()];
}

List<String> _contentLines(String text) {
  final body = text.endsWith('\n') ? text.substring(0, text.length - 1) : text;
  return body.split('\n');
}

class _KnownLines {
  _KnownLines(this.start, this._split);
  final int start;
  final List<String> Function() _split;
  late final List<String> lines = _split();

  int? find(List<String> needle, {int from = 0}) {
    if (needle.isEmpty || needle.length > lines.length) return null;
    int? found;
    for (var i = from; i + needle.length <= lines.length; i++) {
      var match = true;
      for (var j = 0; j < needle.length; j++) {
        if (lines[i + j] != needle[j]) {
          match = false;
          break;
        }
      }
      if (!match) continue;
      if (found != null) return null;
      found = i;
    }
    return found;
  }
}

List<TurnChanges> turnChanges(List<ChatItem> items, {bool running = false}) {
  final out = <TurnChanges>[];
  var tools = <ToolChatItem>[];
  String? lastKey;

  void close() {
    final key = lastKey;
    if (key != null && tools.isNotEmpty) {
      final files = fileChangesOf(tools);
      if (files.isNotEmpty) out.add(TurnChanges(afterKey: key, files: files));
    }
    tools = <ToolChatItem>[];
    lastKey = null;
  }

  for (final item in items) {
    if (item is UserChatItem) close();
    if (item is ToolChatItem) tools.add(item);
    lastKey = item.key;
  }
  if (!running) close();
  return out;
}

({bool created, List<DiffHunk> hunks, bool tracked})? _changeOf(
  ToolView view,
  _KnownLines? known,
  String Function()? after,
) {
  final name = view.name;
  final command = name == 'str_replace_editor' ? view.arg('command') : null;
  final meta = view.item.meta;
  final created = (name == 'write' && meta is Map && meta['operation'] == 'create') || command == 'create';
  if (!created) {
    if (view.changeBlocks case final blocks? when blocks.isNotEmpty) {
      final hunks = <DiffHunk>[];
      var tracked = known != null;
      var delta = 0;
      for (final (i, block) in blocks.indexed) {
        final lines = view.blockDiffs![i];
        final oldLines = block.oldText == null ? const <String>[] : block.oldText!.split('\n');
        final at = tracked ? known!.find(oldLines) : null;
        if (at == null) {
          tracked = false;
          hunks.add(DiffHunk(lines: lines, edit: 0));
          continue;
        }
        final newLines = block.newText.split('\n');
        known!.lines.replaceRange(at, at + oldLines.length, newLines);
        final newStart = known.start + at;
        hunks.add(DiffHunk(lines: lines, edit: 0, oldStart: newStart - delta, newStart: newStart));
        delta += newLines.length - oldLines.length;
      }
      if (!tracked && after != null) {
        final known = _KnownLines(1, () => _contentLines(after()));
        var from = 0;
        var shift = 0;
        final placed = <DiffHunk>[];
        for (final (i, block) in blocks.indexed) {
          final newLines = block.newText.split('\n');
          final oldLength = block.oldText == null ? 0 : block.oldText!.split('\n').length;
          final at = known.find(newLines, from: from);
          if (at == null) break;
          placed.add(DiffHunk(lines: hunks[i].lines, edit: 0, oldStart: at + 1 - shift, newStart: at + 1));
          from = at + newLines.length;
          shift += newLines.length - oldLength;
        }
        if (placed.length == blocks.length) {
          return (created: false, hunks: placed, tracked: false);
        }
      }
      return (created: false, hunks: hunks, tracked: tracked);
    }
    if (command == 'insert') {
      final text = view.arg('new_str');
      if (text != null) {
        final after = view.args?['insert_line'];
        final line = after is int ? after : null;
        final added = _contentLines(text);
        var tracked = false;
        if (known != null && line != null) {
          final index = line - known.start + 1;
          if (index >= 0 && index <= known.lines.length) {
            known.lines.insertAll(index, added);
            tracked = true;
          }
        }
        return (
          created: false,
          hunks: [DiffHunk(lines: _allAdded(text), edit: 0, newStart: line == null ? null : line + 1)],
          tracked: tracked,
        );
      }
    }
  }
  if (after != null) {
    final lines = _wholeWrites[view] ??= _WholeWriteLines.of(view, after());
    return (created: created, hunks: [DiffHunk(lines: lines, edit: 0, newStart: created ? 1 : null)], tracked: true);
  }
  return null;
}

String Function()? _writtenOf(ToolView view) {
  if (_wholeWrites[view] case final lines?) return lines.read;
  final text = view.writtenContent;
  return text == null ? null : () => text;
}

final _wholeWrites = Expando<_WholeWriteLines>();

class _WholeWriteLines extends ListBase<DiffLine> {
  _WholeWriteLines(this._length, this.read);

  factory _WholeWriteLines.of(ToolView view, String text) {
    var length = text.isEmpty ? 0 : 1;
    for (var end = text.indexOf('\n'); end >= 0 && end + 1 < text.length; end = text.indexOf('\n', end + 1)) {
      length++;
    }
    final args = view.args;
    if (args == null) return _WholeWriteLines(length, () => text);
    final key = view.name == 'write' ? 'content' : 'file_text';
    args.remove(key);
    return _WholeWriteLines(length, _jsonField(view.item.arguments, key));
  }

  static String Function() _jsonField(String raw, String key) =>
      () => (jsonDecode(raw) as Map<String, Object?>)[key]! as String;

  final int _length;
  final String Function() read;
  late final List<DiffLine> _lines = _allAdded(read());

  @override
  int get length => _length;

  @override
  set length(int value) => throw UnsupportedError('read-only');

  @override
  DiffLine operator [](int index) => _lines[index];

  @override
  void operator []=(int index, DiffLine value) => throw UnsupportedError('read-only');
}

List<DiffLine> _allAdded(String text) {
  if (text.isEmpty) return const [];
  final lines = <DiffLine>[_AddedLine(text, 0)];
  for (var end = text.indexOf('\n'); end >= 0 && end + 1 < text.length; end = text.indexOf('\n', end + 1)) {
    lines.add(_AddedLine(text, end + 1));
  }
  return lines;
}

class _AddedLine implements DiffLine {
  _AddedLine(this._text, int start) : _start = start;
  String _text;
  int? _start;

  @override
  DiffLineKind get kind => DiffLineKind.add;

  @override
  String get text {
    final start = _start;
    if (start != null) {
      final end = _text.indexOf('\n', start);
      _text = '+${_text.substring(start, end < 0 ? null : end)}';
      _start = null;
    }
    return _text;
  }
}

class _FileAccumulator {
  _FileAccumulator(this.path, {required this.created});

  final String path;
  final bool created;
  final List<List<DiffHunk>> blocks = [];

  String? lastCallId;

  void add(List<DiffHunk> hunks, String callId) {
    blocks.add(hunks);
    lastCallId = callId;
  }

  FileChange build() {
    final edits = blocks.length;
    final hunks = [
      for (final (i, block) in blocks.indexed)
        for (final hunk in block)
          DiffHunk(lines: hunk.lines, edit: i + 1, oldStart: hunk.oldStart, newStart: hunk.newStart),
    ];
    List<DiffLine> flat(List<DiffHunk> block) {
      if (block.length == 1) return block.single.lines;
      return [
        for (var i = 0; i < block.length; i++) ...[
          DiffLine(DiffLineKind.hunk, appL10n.activityDiffBlockMarker(i + 1, block.length)),
          ...block[i].lines,
        ],
      ];
    }

    final lines = edits == 1
        ? flat(blocks.single)
        : [
            for (var i = 0; i < edits; i++) ...[
              DiffLine(DiffLineKind.hunk, appL10n.activityDiffEditMarker(i + 1, edits)),
              ...flat(blocks[i]),
            ],
          ];
    var added = 0, removed = 0;
    for (final hunk in hunks) {
      final stats = hunk.lines is _WholeWriteLines ? (added: hunk.lines.length, removed: 0) : diffStats(hunk.lines);
      added += stats.added;
      removed += stats.removed;
    }
    return FileChange(
      path: path,
      created: created,
      added: added,
      removed: removed,
      lines: lines,
      edits: edits,
      hunks: hunks,
      lastCallId: lastCallId,
    );
  }
}

String? _normalisePath(String? path) {
  if (path == null) return null;
  var p = path.trim();
  if (p.isEmpty) return null;
  while (p.startsWith('./')) {
    p = p.substring(2);
  }
  return displayPath(p);
}

final _views = <String, ToolView>{};
const _maxCachedViews = 600;

void forgetToolSummaries(Set<String> callIds) {
  if (callIds.isEmpty) return;
  _views.removeWhere((callId, _) => callIds.contains(callId));
  _changeCache.removeWhere((_, entry) => entry.tools.any((tool) => callIds.contains(tool.callId)));
  if (_sessionChanges?.tools.any((tool) => callIds.contains(tool.callId)) ?? false) _sessionChanges = null;
}

@visibleForTesting
({int views, int turns}) get debugToolSummaryCaches => (views: _views.length, turns: _changeCache.length);

final _itemViews = Expando<ToolView>('toolView');

ToolView _cachedView(ToolChatItem tool) {
  final attached = _itemViews[tool];
  if (attached != null && attached.matches(tool)) return attached;
  final previous = _views.remove(tool.callId);
  final view = ToolView.of(tool, previous);
  _views[tool.callId] = view;
  if (_views.length > _maxCachedViews) _views.remove(_views.keys.first);
  return _itemViews[tool] = view;
}
