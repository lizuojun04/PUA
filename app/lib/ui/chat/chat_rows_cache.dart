import 'dart:collection';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';

import '../../state/artifacts.dart';
import '../../state/chat_state.dart';
import 'chat_rows.dart';
import 'tool_view.dart' show ToolCardPlacement;

class ChatRowsCache {
  ChatState? _state;
  bool _foldTurns = false;
  bool _compactTools = false;
  List<TurnArtifacts> _artifacts = const [];
  List<ChatRow> _rows = const [];
  Map<String, int> _index = const {};

  Map<String, int> get index => _index;

  bool get onlyDraftChanged => _unchangedPrefix != null;

  int? get unchangedPrefix => _unchangedPrefix;
  int? _unchangedPrefix;

  List<ChatRow> update(
    ChatState state, {
    required bool foldTurns,
    List<TurnArtifacts> artifacts = const [],
    bool compactTools = false,
  }) {
    final previous = _state;
    List<ChatRow>? reused;
    if (previous != null &&
        foldTurns == _foldTurns &&
        compactTools == _compactTools &&
        listEquals(artifacts, _artifacts) &&
        state.running == previous.running &&
        listEquals(state.approvals, previous.approvals) &&
        listEquals(state.questions, previous.questions) &&
        listEquals(state.pending, previous.pending) &&
        setEquals(state.answeredApprovals, previous.answeredApprovals) &&
        listEquals(state.commands, previous.commands) &&
        listEquals(state.turns, previous.turns)) {
      reused = _reuseTail(previous.items, state.items, running: state.running);
    }
    _state = state;
    _foldTurns = foldTurns;
    _compactTools = compactTools;
    _artifacts = artifacts;
    if (reused != null) {
      _rows = reused;
    } else {
      _unchangedPrefix = null;
      _rows = deriveRows(
        items: state.items,
        approvals: state.approvals,
        questions: state.questions,
        pending: state.pending,
        running: state.running,
        answeredApprovals: state.answeredApprovals,
        commands: state.commands,
        turns: state.turns,
        foldTurns: foldTurns,
        artifacts: artifacts,
        compactTools: compactTools,
      );
      _index = {for (var i = 0; i < _rows.length; i++) _rows[i].key: i};
    }
    return _rows;
  }

  List<ChatRow>? _reuseTail(List<ChatItem> previous, List<ChatItem> items, {required bool running}) {
    if (identical(previous, items)) {
      _unchangedPrefix = running && items.isNotEmpty && _isDraft(items.last) ? _rows.length : null;
      return _rows;
    }
    if (previous.length != items.length) return null;
    var start = 0;
    if (previous is LiveChatItems && items is LiveChatItems && previous.sharesDurablePrefix(items)) {
      start = previous.durableLength;
    } else {
      while (start < items.length && identical(previous[start], items[start])) {
        start++;
      }
    }
    if (start == items.length) {
      _unchangedPrefix = null;
      return _rows;
    }
    if (!running) return null;
    var rows = _rows;
    _unchangedPrefix = rows.length;
    for (var i = start; i < items.length; i++) {
      final before = previous[i];
      final after = items[i];
      if (!_isDraft(before) || !_isDraft(after) || before.key != after.key) return null;
      if (_sameDraft(before, after)) continue;
      final next = _replaceDraft(rows, before, after);
      if (next == null) return null;
      rows = next;
    }
    return rows;
  }

  static bool isLiveDraft(ChatItem item) => _isDraft(item);

  static bool _isDraft(ChatItem item) => switch (item) {
    AssistantChatItem(:final seq, :final streaming) => seq == null && streaming,
    ToolChatItem(:final seq, :final status) =>
      seq == null &&
          (status == ToolStatus.streaming || status == ToolStatus.running) &&
          item.resultParts.isEmpty &&
          item.meta == null &&
          item.pendingApproval == null,
    _ => false,
  };

  static bool _sameDraft(ChatItem a, ChatItem b) => switch ((a, b)) {
    (final AssistantChatItem a, final AssistantChatItem b) =>
      a.id == b.id && a.key == b.key && a.text == b.text && a.reasoning == b.reasoning && a.streaming == b.streaming,
    (final ToolChatItem a, final ToolChatItem b) =>
      a.callId == b.callId && a.name == b.name && a.arguments == b.arguments && a.status == b.status,
    _ => false,
  };

  List<ChatRow>? _replaceDraft(List<ChatRow> rows, ChatItem before, ChatItem after) {
    final at = _index[before.key];
    if (at != null) {
      if (at < _unchangedPrefix!) _unchangedPrefix = at;
      switch ((rows[at], after)) {
        case (final AssistantRow row, final AssistantChatItem after)
            when !row.showActions && row.footnote == null && _sameDraft(row.item, before):
          return _patchRow(rows, at, AssistantRow(after));
        case (final ToolCallRow row, final ToolChatItem after)
            when row.card == ToolCardPlacement.inline && _sameDraft(row.item, before):
          return _patchRow(rows, at, ToolCallRow(after));
        default:
          return null;
      }
    }
    if (after is! ToolChatItem) return null;
    for (var i = rows.length - 1; i >= 0; i--) {
      if (rows[i] case final ToolGroupRow group) {
        final j = group.tools.indexWhere((tool) => tool.key == before.key);
        if (j < 0) continue;
        if (!_sameDraft(group.tools[j], before)) return null;
        if (i < _unchangedPrefix!) _unchangedPrefix = i;
        final tools = [...group.tools]..[j] = after;
        return _patchRow(rows, i, ToolGroupRow(tools, live: group.live));
      }
    }
    return null;
  }

  static List<ChatRow> _patchRow(List<ChatRow> rows, int index, ChatRow replacement) => switch (rows) {
    final _SinglePatchedRows single when single._index == index => _SinglePatchedRows(single._base, index, replacement),
    final _SinglePatchedRows single => _MultiPatchedRows(single._base, {
      single._index: single._row,
      index: replacement,
    }),
    final _MultiPatchedRows multi => _MultiPatchedRows(multi._base, {...multi._patches, index: replacement}),
    _ => _SinglePatchedRows(rows, index, replacement),
  };
}

final class _SinglePatchedRows extends ListBase<ChatRow> {
  _SinglePatchedRows(this._base, this._index, this._row);

  final List<ChatRow> _base;
  final int _index;
  final ChatRow _row;

  @override
  int get length => _base.length;

  @override
  set length(int value) => throw UnsupportedError('read-only');

  @override
  ChatRow operator [](int index) => index == _index ? _row : _base[index];

  @override
  void operator []=(int index, ChatRow value) => throw UnsupportedError('read-only');
}

final class _MultiPatchedRows extends ListBase<ChatRow> {
  _MultiPatchedRows(this._base, this._patches);

  final List<ChatRow> _base;
  final Map<int, ChatRow> _patches;

  @override
  int get length => _base.length;

  @override
  set length(int value) => throw UnsupportedError('read-only');

  @override
  ChatRow operator [](int index) => _patches[index] ?? _base[index];

  @override
  void operator []=(int index, ChatRow value) => throw UnsupportedError('read-only');
}
