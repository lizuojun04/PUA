// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../pets/pet_signals.dart' show petHeadroomProvider;
import '../../plugins/native/native_surface.dart' show nativeTurnNoteProvider;
import '../../state/agents_state.dart' show hostSessionsProvider, selectConversation;
import '../../state/app_notes.dart';
import '../../state/artifacts.dart';
import '../../state/attachments.dart' show DraftAttachment;
import '../../state/chat_reveal.dart';
import '../../state/chat_state.dart';
import '../../state/connection_state.dart';
import '../../state/fork_prompt_receipt.dart' show firstOwnForkPrompt;
import '../../state/hosts_state.dart' show HostKind, HostRef, activeHostProvider;
import '../../state/regenerate.dart';
import '../../state/reply_versions_state.dart';
import '../../state/sessions_state.dart';
import '../../state/settings_state.dart';
import '../../ui_config/ui_config.dart' show UiHideItem, uiHiddenProvider;
import '../common/app_dialog.dart';
import '../common/bleed.dart';
import '../common/fluid_bits.dart';
import '../common/smooth_size.dart';
import '../common/ui_trace.dart';
import '../features/feature_format.dart' show formatWhen;
import '../pets/pet_perch.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../update/update_sheet.dart' show checkForUpdates;
import 'chat_rows.dart';
import 'chat_rows_cache.dart';
import 'media/media_paths.dart';
import 'composer_toast.dart';
import 'dsh_ui/dsh_ui.dart';
import 'model_sheet.dart' show shortModelName;
import 'render/markdown_image.dart';
import 'trajectory_sheet.dart';
import 'turn_summary.dart' show forgetToolSummaries;
import 'widgets/approval_card.dart';
import 'widgets/artifact_card.dart';
import 'widgets/assistant_message.dart';
import 'widgets/attachments.dart';
import 'widgets/background_task_notice.dart';
import 'widgets/change_card.dart';
import 'widgets/command_row.dart';
import 'widgets/message_stamp.dart';
import 'widgets/notice_row.dart';
import 'widgets/question_card.dart';
import 'widgets/stream_motion.dart';
import 'widgets/tool_row.dart';
import 'widgets/turn_failure_text.dart' show modelRefusalCodes;
import 'widgets/turn_footnote.dart';
import 'widgets/turn_process.dart';
import 'widgets/user_bubble.dart';

part 'chat_list_follow.dart';
part 'chat_list_landing.dart';
part 'chat_row_list.dart';

typedef ResendPrompt = Future<void> Function(String sessionId, String text, List<DraftAttachment> images, {bool send});

class ChatList extends ConsumerStatefulWidget {
  const ChatList({
    super.key,
    required this.sessionId,
    required this.topInset,
    this.scrolledUnder,
    required this.bottomInset,
    this.onWithdraw,
    this.onSendNow,
    this.onEditPrompt,
    this.onResend,
    this.onQuote,
    this.onToast,
    this.onSwitchModel,
    this.toTop,
  });

  final String sessionId;

  final StatusBarTop? toTop;

  final double topInset;

  final double bottomInset;

  final ValueNotifier<double>? scrolledUnder;

  final ValueChanged<PendingPrompt>? onWithdraw;

  final ValueChanged<PendingPrompt>? onSendNow;

  final ValueChanged<String>? onEditPrompt;

  final ResendPrompt? onResend;

  final ValueChanged<String>? onQuote;

  final ComposerToast? onToast;

  final VoidCallback? onSwitchModel;

  @override
  ConsumerState<ChatList> createState() => _ChatListState();
}

class _ChatListState extends ConsumerState<ChatList> with TickerProviderStateMixin, _Landing, _Following<ChatList> {
  bool _rerunning = false;

  @override
  late final _scroll = _TopBoundedScrollController(_leadingBoundary, _prependCorrection);
  @override
  final _centerKey = GlobalKey();
  @override
  final _beforeKey = GlobalKey();
  final _historyKey = GlobalKey();
  @override
  double _anchorPixels = 0;

  double? _leadingBoundary() {
    final before = _beforeKey.currentContext?.findRenderObject();
    final header = _historyKey.currentContext?.findRenderObject();
    if (before is! RenderSliver || header is! RenderSliver) return null;
    final rows = before.geometry?.scrollExtent;
    final history = header.geometry?.scrollExtent;
    if (rows == null || history == null) return null;
    return _anchorPixels - rows - history - widget.topInset - AppSpace.sm;
  }

  void _goToTop() {
    _openingVersion = null;
    unawaited(_runToTop());
  }

  _JumpToBottom _jumpButton(ChatState state) => _jumpButtonFor(
    state.questions.length + state.approvals.where((a) => !state.autoAnswered.contains(a.eventId)).length,
  );

  String? _splitKey;
  bool _splitChosen = false;
  int? _oldestRowSeq;
  ({String key, double offset})? _prependAnchor;
  String? _snapPaddingKey;

  @override
  List<ChatRow> _rows = const [];
  final _rowCache = ChatRowsCache();
  @override
  Map<String, int> _index = const {};
  Object? _rowsInputs;
  Set<String> _autoAnswered = const {};

  static const _maxBuiltRows = 128;
  final Map<String, ({ChatRow row, double gap, bool divided, int? slot, Widget widget})> _built = {};
  SliverList? _historySliver;
  Duration? _builtMotion;
  Locale? _builtLocale;
  ThemeShapeSpec _builtShapes = const ThemeShapeSpec();

  ThemeTurnDivider _builtDivider = ThemeTurnDivider.none;
  Color? _builtDividerColor;
  ChatState? _builtState;

  bool _draftSays = false;

  double? _lastViewport;
  int _lastPendingCount = 0;

  bool _running = false;
  bool _hasVersions = false;
  ChatReveal? _openingVersion;
  bool _readingVersionHistory = false;
  int? _versionReadCursor;
  int? _bindingVersionSeq;

  String? _forkingId;

  String? _regeneratingId;

  final Set<String> _settling = {};

  final Map<String, int> _fresh = {};

  Future<void> _respond(ApprovalRequest request, ApprovalDecision decision) =>
      ref.read(chatProvider(widget.sessionId).notifier).respond(request, decision);

  Future<void> _allowAll(ApprovalRequest request) =>
      ref.read(chatProvider(widget.sessionId).notifier).allowAll(request);

  Future<void> _answer(UserQuestionRequest request, List<QuestionAnswer> answers) =>
      ref.read(chatProvider(widget.sessionId).notifier).answer(request, answers);

  Future<void> _rejectQuestion(UserQuestionRequest request) =>
      ref.read(chatProvider(widget.sessionId).notifier).rejectQuestion(request);

  @override
  void initState() {
    super.initState();
    widget.toTop?.onTap = _goToTop;
    final reveal = ref.read(chatRevealProvider);
    if (reveal != null && reveal.sessionId == widget.sessionId && reveal.promptSeq != null) {
      if (reveal.host == ref.read(activeHostProvider)) _openingVersion = reveal;
      _afterFrame(() => ref.read(chatRevealProvider.notifier).consumeVersion(reveal));
    }
  }

  @override
  void dispose() {
    if (widget.toTop?.onTap == _goToTop) widget.toTop?.onTap = null;
    forgetToolSummaries({
      for (final item in _builtState?.items ?? const <ChatItem>[])
        if (item is ToolChatItem) item.callId,
    });
    _glide.dispose();
    _scroll.dispose();
    _showJump.dispose();
    _hasNew.dispose();
    _newCount.dispose();
    _disposeLanding();
    super.dispose();
  }

  @override
  void didUpdateWidget(ChatList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.toTop != widget.toTop) {
      if (oldWidget.toTop?.onTap == _goToTop) oldWidget.toTop?.onTap = null;
      widget.toTop?.onTap = _goToTop;
    }
    if (oldWidget.bottomInset != widget.bottomInset && _pinned) _follow();
    bool same(Object? a, Object? b) => (a == null) == (b == null);
    if (oldWidget.sessionId != widget.sessionId ||
        !same(oldWidget.onWithdraw, widget.onWithdraw) ||
        !same(oldWidget.onSendNow, widget.onSendNow) ||
        !same(oldWidget.onEditPrompt, widget.onEditPrompt) ||
        !same(oldWidget.onResend, widget.onResend) ||
        !same(oldWidget.onQuote, widget.onQuote) ||
        !same(oldWidget.onSwitchModel, widget.onSwitchModel)) {
      _forgetBuiltRows();
    }
  }

  void _forgetBuiltRows() {
    _built.clear();
    _historySliver = null;
  }

  void _clearBuiltRows(VoidCallback change) => setState(() {
    change();
    _forgetBuiltRows();
  });

  void _quote(String passage) => widget.onQuote?.call(passage);

  void _switchModel() => widget.onSwitchModel?.call();


  @override
  Object? get _shownList => widget.sessionId;

  @override
  double get _topInset => widget.topInset;

  @override
  ValueNotifier<double>? get _scrolledUnder => widget.scrolledUnder;

  @override
  void _userTookOver() => _openingVersion = null;

  @override
  void _leaveBottom() {
    _stopGlide();
    _pinned = false;
    _goingUp = false;
    _followWaiting = false;
  }

  @override
  void _startAt(int index) => setState(() {
    _splitKey = index == 0 ? null : _rows[index - 1].key;
    _splitChosen = true;
    _historySliver = null;
  });

  @override
  void _maybeLoadOlder(ScrollMetrics metrics) {
    if (_openingVersion != null || metrics.pixels - metrics.minScrollExtent > 800) return;
    final state = ref.read(chatProvider(widget.sessionId));
    if (state.hasMoreHistory && !state.loadingOlder && !state.loading) {
      ref.read(chatProvider(widget.sessionId).notifier).loadOlder();
    }
  }


  void _deriveRows(
    ChatState s, {
    required bool foldTurns,
    List<TurnArtifacts> artifacts = const [],
    bool compactTools = false,
  }) {
    final previous = _builtState;
    if (s.loading || !foldTurns) {
      _settling.clear();
    } else if (_pinned && previous != null && !previous.loading && !identical(previous.turns, s.turns)) {
      _settling.addAll(_turnsSettling(previous.turns, s.turns));
    }
    final changed = !identical(s, previous);
    final cwd = ref.read(chatProvider(widget.sessionId).notifier).header?.cwd;
    _builtState = s;
    final inputs = (
      foldTurns,
      compactTools,
      artifacts,
      s.items,
      s.approvals,
      s.questions,
      s.pending,
      s.running,
      s.autoAnswered,
      s.commands,
      s.turns,
      cwd,
    );
    if (_rowsInputs == inputs) {
      if (changed && !(s.running && s.items.isNotEmpty && ChatRowsCache.isLiveDraft(s.items.last))) {
        _forgetBuiltRows();
      }
      return;
    }
    _rowsInputs = inputs;
    _held = false;
    final previousLength = _rows.length;
    final previousRows = _rows;
    final previousKeys = _index;
    final previousSplit = _split;
    final hadSplit = _splitChosen;
    final hadPending = previousRows.any((row) => row is PendingRow);
    final previousOldest = _oldestRowSeq;
    _oldestRowSeq = s.items
        .map(
          (item) => switch (item) {
            UserChatItem(:final seq) => seq,
            AssistantChatItem(:final seq) => seq,
            ToolChatItem(:final seq) => seq,
            NoticeChatItem(:final seq) => seq,
          },
        )
        .whereType<int>()
        .firstOrNull;
    final oldestCommand = s.commands.map((command) => command.seq).whereType<int>().firstOrNull;
    if (oldestCommand != null) _oldestRowSeq = math.min(_oldestRowSeq ?? oldestCommand, oldestCommand);
    final oldestTurn = s.turns.firstOrNull?.startSeq;
    if (oldestTurn != null) _oldestRowSeq = math.min(_oldestRowSeq ?? oldestTurn, oldestTurn);
    final prepended = previousOldest != null && _oldestRowSeq != null && _oldestRowSeq! < previousOldest;
    _rows = _rowCache.update(s, foldTurns: foldTurns, artifacts: artifacts, compactTools: compactTools);
    _index = _rowCache.index;
    final draftSays = _draftHasWords(s.items);
    final unchanged = _rowCache.unchangedPrefix;
    if (unchanged == null || draftSays != _draftSays) {
      _forgetBuiltRows();
    } else if (unchanged < previousSplit) {
      _historySliver = null;
    }
    _draftSays = draftSays;
    if (_settling.isNotEmpty) _settlePieces(_settling, _rows, _index, _afterFrame);
    _autoAnswered = s.autoAnswered;
    if (!identical(previousKeys, _index)) {
      _markFresh(previousKeys, hadPending: hadPending, loading: s.loading);
    }

    if (s.pending.length > _lastPendingCount) {
      _pinned = true;
      _goingUp = false;
      _followNow = true;
      _afterFrame(() {
        _hasNew.value = false;
        _newCount.value = 0;
      });
    }
    _lastPendingCount = s.pending.length;

    if (!s.loading && _splitChosen && prepended) {
      if (!_pinned) _rememberPrependAnchor(previousRows, previousSplit);
      for (final row in _rows.whereType<TurnFootnoteRow>()) {
        if (row.trace.startSeq < previousOldest) _fresh.remove(row.key);
      }
      final first = previousRows.skip(previousSplit).where((row) => _index.containsKey(row.key)).firstOrNull;
      if (first case AssistantRow(:final key)) {
        _snapPaddingKey = key;
        _afterFrame(() {
          if (_snapPaddingKey == key) _snapPaddingKey = null;
        });
      }
    }

    if (s.loading) {
      _splitChosen = false;
      _splitKey = null;
    } else if (!_splitChosen) {
      _splitChosen = true;
      _splitKey = _lastStableKey(beforeSeq: s.runningTurn?.startSeq);
      _snapNext = true;
    } else if (_splitKey == null && prepended) {
      _splitKey = _lastStableKey(beforeSeq: math.min(previousOldest, s.runningTurn?.startSeq ?? previousOldest));
      for (var i = 0; i < _split; i++) {
        _fresh.remove(_rows[i].key);
      }
    } else if (_splitKey != null && !_index.containsKey(_splitKey)) {
      final folded = _rows.whereType<TurnProcessRow>().where((row) => row.rows.any((child) => child.key == _splitKey));
      _splitKey = folded.isEmpty ? _lastStableKey(beforeSeq: s.runningTurn?.startSeq) : folded.first.key;
    }

    if (_split != previousSplit) _historySliver = null;

    if (uiTraceEnabled) {
      uiTrace('chat-list', 'rows', {
        'rows': _rows.length,
        'split': _split,
        'loading': s.loading,
        'pinned': _pinned,
        'held': _held,
      });
    }
    if (s.hasMoreHistory && _openingVersion == null) {
      _afterFrame(() {
        if (_scroll.hasClients) _maybeLoadOlder(_scroll.position);
      });
    }

    if (_pinned) {
      _follow();
    } else {
      final added = !s.loading && hadSplit
          ? _countAddedTrailingRows(
              previousKeys,
              previousRows: previousRows,
              hadPending: hadPending,
              prependedOldest: prepended ? previousOldest : null,
            )
          : 0;
      if (added > 0 || (!prepended && _rows.length != previousLength) || s.running) {
        _afterFrame(() {
          if (_pinned) return;
          _hasNew.value = true;
          if (added > 0) _newCount.value += added;
        });
      }
    }
  }

  static Iterable<String> _turnsSettling(List<TurnTrace> before, List<TurnTrace> after) {
    final runningTurns = {
      for (final turn in before)
        if (turn.running) turn.startSeq,
    };
    return [
      for (final turn in after)
        if (!turn.running && runningTurns.contains(turn.startSeq) && (turn.endReason?.isCompleted ?? false))
          'tp${turn.startSeq}',
    ];
  }

  static void _settlePieces(
    Set<String> settling,
    List<ChatRow> rows,
    Map<String, int> index,
    void Function(VoidCallback) afterFrame,
  ) {
    for (final row in rows) {
      if (row is TurnProcessRow &&
          row.cut != null &&
          settling.contains('tp${row.trace.startSeq}') &&
          settling.add(row.key)) {
        final key = row.key;
        afterFrame(() => settling.remove(key));
      }
    }
    settling.removeWhere((key) => !index.containsKey(key));
  }

  int _countAddedTrailingRows(
    Map<String, int> previous, {
    required List<ChatRow> previousRows,
    required bool hadPending,
    int? prependedOldest,
  }) => _addedRows(
    _rows,
    _split,
    previous,
    previousRows: previousRows,
    hadPending: hadPending,
    prependedOldest: prependedOldest,
  );

  static int _addedRows(
    List<ChatRow> rows,
    int split,
    Map<String, int> previous, {
    required List<ChatRow> previousRows,
    required bool hadPending,
    int? prependedOldest,
  }) {
    Set<String>? previousFoldedKeys;
    for (final row in previousRows) {
      if (row is TurnProcessRow) {
        final keys = previousFoldedKeys ??= <String>{};
        for (final child in row.rows) {
          keys.add(child.key);
        }
      }
    }
    var added = 0;
    for (var i = split; i < rows.length; i++) {
      final row = rows[i];
      if (previous.containsKey(row.key)) continue;
      if (previousFoldedKeys != null && previousFoldedKeys.contains(row.key)) continue;
      final counts = switch (row) {
        PendingRow() ||
        AssistantRow() ||
        ToolCallRow() ||
        NoticeRowData() ||
        ApprovalRow() ||
        QuestionRow() ||
        ChangeCardRow() ||
        ArtifactCardRow() ||
        CommandNoticeRow() => true,
        TurnFootnoteRow(:final trace) => prependedOldest == null || trace.startSeq >= prependedOldest,
        UserRow() => !hadPending,
        _ => false,
      };
      if (counts) added++;
    }
    return added;
  }

  static bool _draftHasWords(List<ChatItem> items) {
    for (var i = items.length - 1; i >= 0; i--) {
      switch (items[i]) {
        case AssistantChatItem(seq: null, :final text) when text.trimLeft().isNotEmpty:
          return true;
        case AssistantChatItem(seq: null) || ToolChatItem(seq: null):
          continue;
        default:
          return false;
      }
    }
    return false;
  }

  void _markFresh(Map<String, int> previous, {required bool hadPending, required bool loading}) {
    _fresh.removeWhere((key, _) => !_index.containsKey(key));
    if (!_splitChosen || loading) return;
    _markFreshRows(_fresh, _rows, _split, previous, hadPending: hadPending);
  }

  static void _markFreshRows(
    Map<String, int> fresh,
    List<ChatRow> rows,
    int split,
    Map<String, int> previous, {
    required bool hadPending,
  }) {
    var order = 0;
    for (var i = split; i < rows.length; i++) {
      final row = rows[i];
      if (previous.containsKey(row.key)) continue;
      final animate = switch (row) {
        PendingRow() ||
        AssistantRow() ||
        ToolCallRow() ||
        NoticeRowData() ||
        ApprovalRow() ||
        QuestionRow() ||
        ChangeCardRow() ||
        ArtifactCardRow() ||
        CommandNoticeRow() ||
        TurnFootnoteRow() => true,
        UserRow() => !hadPending,
        _ => false,
      };
      if (animate) fresh[row.key] = order++;
    }
  }

  bool _ownsVersionOpen(ChatReveal reveal) =>
      mounted &&
      identical(_openingVersion, reveal) &&
      ref.read(activeHostProvider) == reveal.host &&
      ref.read(currentSessionProvider) == reveal.sessionId &&
      widget.sessionId == reveal.sessionId;

  void _locateOpeningVersion(ChatState s, ChatReveal reveal) {
    if (s.loading || _readingVersionHistory) return;
    final key = _openingVersionKey(reveal);
    if (key != null && reveal.toTurn) {
      _openingVersion = null;
      _afterFrame(() => unawaited(_landOn(key)));
      return;
    }
    if (key != null) {
      if (_splitKey != key) _historySliver = null;
      _splitChosen = true;
      _splitKey = key;
      _pinned = key == _rows.lastOrNull?.key;
      if (_pinned) _follow();
      _afterFrame(() {
        if (!_ownsVersionOpen(reveal)) return;
        if (!_pinned && _scroll.hasClients) {
          final position = _scroll.position;
          final offset = 0.0.clamp(position.minScrollExtent, position.maxScrollExtent).toDouble();
          if (offset != position.pixels) position.jumpTo(offset);
          _showJump.value = !_atBottom(160);
        }
        _openingVersion = null;
      });
      return;
    }
    if (s.loadingOlder) return;
    final chat = ref.read(chatProvider(reveal.sessionId).notifier);
    final cursor = chat.events.firstOrNull?.seq;
    final previous = _versionReadCursor;
    if (!s.hasMoreHistory || cursor == null || cursor <= reveal.promptSeq! || previous != null && cursor >= previous) {
      _afterFrame(() {
        if (_ownsVersionOpen(reveal)) _openingVersion = null;
      });
      return;
    }
    _readingVersionHistory = true;
    _versionReadCursor = cursor;
    _afterFrame(() async {
      if (!_ownsVersionOpen(reveal)) {
        _readingVersionHistory = false;
        return;
      }
      await chat.loadOlder();
      if (_ownsVersionOpen(reveal)) setState(() => _readingVersionHistory = false);
    });
  }

  String? _openingVersionKey(ChatReveal reveal) {
    String? key;
    for (final row in _rows) {
      if (row case UserRow(:final item)) {
        if (key != null) break;
        if (item.seq == reveal.promptSeq) {
          key = row.key;
          if (!reveal.afterReply) break;
        }
      } else if (key != null && row is AssistantRow && !row.item.screenLine && row.showActions && row.stable) {
        key = row.key;
      }
    }
    return key;
  }

  String? _lastStableKey({int? beforeSeq}) => _lastStableKeyIn(_rows, beforeSeq: beforeSeq);

  static String? _lastStableKeyIn(List<ChatRow> rows, {int? beforeSeq}) {
    for (var i = rows.length - 1; i >= 0; i--) {
      final row = rows[i];
      if (!row.stable) continue;
      if (beforeSeq != null) {
        final seq = switch (row) {
          UserRow(:final item) => item.seq,
          AssistantRow(:final item) => item.seq,
          NoticeRowData(:final item) => item.seq,
          TurnProcessRow(:final trace) => trace.endSeq,
          TurnFootnoteRow(:final trace) => trace.endSeq,
          CommandNoticeRow(:final notice) => notice.seq,
          _ => null,
        };
        if (seq == null || seq >= beforeSeq) continue;
      }
      return row.key;
    }
    return null;
  }

  @override
  int get _split {
    final key = _splitKey;
    if (key == null) return 0;
    final i = _index[key];
    return i == null ? 0 : i + 1;
  }

  Iterable<({String key, RenderBox body, double offset})> _laidOutForwardRows(List<ChatRow> rows, int split) sync* {
    final sliver = _centerKey.currentContext?.findRenderObject();
    if (sliver is! RenderSliverMultiBoxAdaptor) return;
    for (RenderBox? child = sliver.firstChild; child != null; child = sliver.childAfter(child)) {
      final data = child.parentData! as SliverMultiBoxAdaptorParentData;
      final index = data.index;
      if (index == null || data.layoutOffset == null) continue;
      final at = split + index;
      if (at < 0 || at >= rows.length) continue;
      RenderBox? box = child;
      while (box != null && box is! RenderPadding) {
        box = switch (box) {
          RenderProxyBox(:final child) || RenderShiftedBox(:final child) => child,
          _ => null,
        };
      }
      if (box case RenderPadding(child: final body?) when body.hasSize) {
        yield (
          key: rows[at].key,
          body: body,
          offset: data.layoutOffset! + body.localToGlobal(Offset.zero, ancestor: child).dy,
        );
      }
    }
  }

  void _rememberPrependAnchor(List<ChatRow> previousRows, int previousSplit) {
    for (final row in _laidOutForwardRows(previousRows, previousSplit)) {
      if (!_index.containsKey(row.key)) continue;
      final viewport = RenderAbstractViewport.of(row.body);
      final top = row.body.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (top + row.body.size.height <= widget.topInset || top >= (_lastViewport ?? 0) - widget.bottomInset) continue;
      _prependAnchor = (key: row.key, offset: row.offset);
      return;
    }
  }

  double _prependCorrection() {
    final anchor = _prependAnchor;
    _prependAnchor = null;
    if (anchor == null) return 0;
    for (final row in _laidOutForwardRows(_rows, _split)) {
      if (row.key == anchor.key) return row.offset - anchor.offset;
    }
    return 0;
  }


  @override
  Widget build(BuildContext context) {
    final s = ref.watch(chatProvider(widget.sessionId));
    _running = s.running;
    final host = ref.watch(activeHostProvider);
    final versionFlags = widget.onResend == null
        ? null
        : ref.watch(
            replyVersionsProvider.select((value) {
              final index = value.value;
              if (index == null || index.host != host) return null;
              return (
                hasVersions: index.sessionIdsFor(widget.sessionId).length > 1,
                needsPrompt: index.needsPrompt(widget.sessionId),
              );
            }),
          );
    if (_hasVersions != (versionFlags?.hasVersions ?? false)) {
      _hasVersions = versionFlags?.hasVersions ?? false;
      _forgetBuiltRows();
    }
    if (versionFlags?.needsPrompt == true && s.controlReady && !s.loading) _restoreVersionBinding(host);
    _deriveRows(
      s,
      foldTurns: ref.watch(settingsProvider.select((s) => s.foldCompletedTurns)),
      artifacts: ref.watch(sessionArtifactsProvider(widget.sessionId)),
    );
    if (_openingVersion case final reveal?) {
      ref.listen(activeHostProvider, (_, next) {
        if (next != reveal.host) _openingVersion = null;
      });
      ref.listen(currentSessionProvider, (_, next) {
        if (next != reveal.sessionId) _openingVersion = null;
      });
      _locateOpeningVersion(s, reveal);
    }
    final rows = _rows;
    final split = _split;
    _fluid = AppMotion.fluid(context);
    final motion = AppMotion.of(context, AppMotion.quick);
    final locale = AppLocale.current;
    final themeStyle = DshThemeStyle.of(context);
    final shapes = themeStyle.shapes;
    final divider = themeStyle.components.turnDivider;
    final dividerColor = divider == ThemeTurnDivider.none ? null : Theme.of(context).colorScheme.outlineVariant;
    if (motion != _builtMotion ||
        locale != _builtLocale ||
        shapes != _builtShapes ||
        divider != _builtDivider ||
        dividerColor != _builtDividerColor) {
      _builtMotion = motion;
      _builtLocale = locale;
      _builtShapes = shapes;
      _builtDivider = divider;
      _builtDividerColor = dividerColor;
      _forgetBuiltRows();
    }

    final headroom = ref.watch(petHeadroomProvider);
    ref.listen(petHeadroomProvider, (_, _) {
      if (_pinned) _follow();
    });
    ref.listen(chatRevealProvider, (_, reveal) {
      if (reveal == null || reveal.sessionId != widget.sessionId) return;
      if (reveal.promptSeq == null) return jumpToBottom();
      if (reveal.toTurn && reveal.host == ref.read(activeHostProvider)) {
        setState(() => _openingVersion = reveal);
        _afterFrame(() => ref.read(chatRevealProvider.notifier).consumeVersion(reveal));
      }
    });
    return MarkdownImageScope(
      sessionId: widget.sessionId,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewport = constraints.maxHeight;
          if (_lastViewport != null && _lastViewport != viewport && _pinned) {
            _follow();
          }
          final bottomPad = widget.bottomInset + AppSpace.sm + headroom;
          final anchor = viewport <= 0 ? 1.0 : ((viewport - bottomPad) / viewport).clamp(0.0, 1.0);
          final anchorPixels = viewport * anchor;
          if (_lastViewport != null && !_pinned && _scroll.hasClients) {
            final shift = anchorPixels - _anchorPixels;
            if (shift != 0) _scroll.position.correctBy(shift);
          }
          _lastViewport = viewport;
          _anchorPixels = anchorPixels;

          return Stack(
            children: [
              _veiled(
                Listener(
                  onPointerDown: (_) {
                    _fingers++;
                    _openingVersion = null;
                    if (_gliding) {
                      _stopGlide();
                      _followWaiting = true;
                    }
                    _held = true;
                  },
                  onPointerUp: (_) => _onFingerUp(),
                  onPointerCancel: (_) => _onFingerUp(),
                  child: NotificationListener<ScrollMetricsNotification>(
                    onNotification: _onMetrics,
                    child: NotificationListener<ScrollNotification>(
                      onNotification: _onScroll,
                      child: CustomScrollView(
                        controller: _scroll,
                        physics: _physics,
                        scrollBehavior: ScrollConfiguration.of(context).copyWith(overscroll: false),
                        center: _centerKey,
                        anchor: anchor,
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
                        slivers: [
                          SliverToBoxAdapter(child: SizedBox(height: widget.topInset + AppSpace.sm)),
                          SliverToBoxAdapter(
                            key: _historyKey,
                            child: _HistoryHeader(
                              loading: s.loadingOlder || (s.loading && rows.isEmpty),
                              hasMore: s.hasMoreHistory,
                            ),
                          ),
                          _historySliver ??= SliverList(
                            key: _beforeKey,
                            delegate: SliverChildBuilderDelegate(
                              (context, i) => _buildRow(split - 1 - i),
                              childCount: split,
                              findChildIndexCallback: (key) {
                                final i = key is ValueKey<String> ? _index[key.value] : null;
                                return i == null || i >= split ? null : split - 1 - i;
                              },
                            ),
                          ),
                          SliverList(
                            key: _centerKey,
                            delegate: _ForwardRowDelegate(
                              (context, i) => _buildRow(split + i, forward: (context: context, slot: i)),
                              childCount: rows.length - split,
                              findChildIndexCallback: (key) {
                                final i = key is ValueKey<String> ? _index[key.value] : null;
                                return i == null || i < split ? null : i - split;
                              },
                            ),
                          ),
                          SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: math.max(0.0, (constraints.maxWidth - AppSpace.chatWidth) / 2) + AppSpace.chatInset,
                bottom: widget.bottomInset + 12,
                child: _jumpButton(s),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildRow(int index, {({BuildContext context, int slot})? forward}) {
    final row = _rows[index];
    final previous = index > 0 ? _rows[index - 1] : null;
    final gap = _gapBefore(row, previous, _builtShapes);
    final divided = _builtDivider != ThemeTurnDivider.none && previous != null && _isUser(row) && !_isUser(previous);
    final fresh = _fresh.remove(row.key);
    final reusable = fresh == null && !_settling.contains(row.key);
    final built = _built[row.key];
    if (reusable &&
        built != null &&
        identical(built.row, row) &&
        built.gap == gap &&
        built.divided == divided &&
        built.slot == forward?.slot) {
      if (_built.length >= _maxBuiltRows ~/ 2) {
        _built.remove(row.key);
        _built[row.key] = built;
      }
      return built.widget;
    }
    if (!reusable) {
      if (index < _split) _historySliver = null;
      _built.remove(row.key);
    }
    Widget? body;
    Widget makeRow() => body = _rowFrame(row, gap, fresh, divided);
    final frame = forward == null
        ? makeRow()
        : SliverChildBuilderDelegate((_, _) => makeRow()).build(forward.context, forward.slot)!;
    if (reusable && body != null) {
      _built.remove(row.key);
      _built[row.key] = (row: row, gap: gap, divided: divided, slot: forward?.slot, widget: frame);
      if (_built.length > _maxBuiltRows) _built.remove(_built.keys.first);
    }
    return frame;
  }

  Widget _rowFrame(ChatRow row, double gap, int? fresh, [bool divided = false]) => _chatRowFrame(
    context,
    row,
    gap: gap,
    fresh: fresh,
    shapes: _builtShapes,
    divider: divided ? _builtDivider : ThemeTurnDivider.none,
    dividerColor: _builtDividerColor,
    snapPadding: row.key == _snapPaddingKey,
    child: _rowWidget(row),
  );

  static bool _isProcess(ChatRow? row) => switch (row) {
    ToolCallRow() || ToolGroupRow() || CommandNoticeRow() => true,
    AssistantRow(:final item) => item.text.trimLeft().isEmpty && (item.reasoning.trim().isNotEmpty || item.streaming),
    NoticeRowData(:final item) => item.kind != 'error',
    _ => false,
  };
  static bool _isUser(ChatRow? row) => switch (row) {
    UserRow() => true,
    PendingRow(:final prompt) => !prompt.isBackgroundTask,
    _ => false,
  };

  static double _gapBefore(ChatRow row, ChatRow? previous, [ThemeShapeSpec shapes = const ThemeShapeSpec()]) {
    if (previous == null) return 0;
    if (_isUser(row)) return _isUser(previous) ? shapes.inTurnGap : shapes.turnGap;
    if (_isProcess(row) && _isProcess(previous)) return 0;
    if (row is ApprovalRow || row is QuestionRow || row is ChangeCardRow || row is ArtifactCardRow) {
      return AppSpace.md;
    }
    if (row is TurnFootnoteRow) return AppSpace.xs;
    return shapes.inTurnGap;
  }

  Widget _pendingBubble(PendingPrompt prompt) {
    if (prompt.isBackgroundTask) {
      return BackgroundTaskNotice(key: ValueKey((widget.sessionId, prompt.requestId, prompt.inboxId)), prompt: prompt);
    }
    if (dshUiReplyChip(prompt.text) case final label? when !prompt.failed) {
      return DshUiReplyChip(label: label, pending: true);
    }
    final chat = ref.read(chatProvider(widget.sessionId).notifier);
    final (label, icon) = switch ((prompt.slot, prompt.mode)) {
      (_?, _) when !_running => (appL10n.chatUnsent, AppIcons.paused),
      (InboxSlot.nextStep, _) => (appL10n.chatSteerNextStep, AppIcons.steer),
      (InboxSlot.nextTurn, _) => (appL10n.chatQueuedAfterTurn, AppIcons.queued),
      (null, SendMode.steer) => (appL10n.chatSteering, AppIcons.steer),
      (null, SendMode.queue) => (appL10n.chatQueued, AppIcons.queued),
      (null, SendMode.interrupt) => (appL10n.chatStoppingTurn, AppIcons.interrupt),
      (null, SendMode.now) => (appL10n.chatSending, AppIcons.queued),
    };
    final canAct = prompt.inboxId != null;
    return UserBubble(
      text: withoutAppNotes(prompt.text),
      attachments: prompt.attachments.isEmpty ? null : SentAttachments.pending(prompt.attachments),
      pendingLabel: prompt.failed ? appL10n.chatFailedSubmission : label,
      pendingIcon: prompt.failed ? AppIcons.error : icon,
      pendingActions: [
        if (prompt.failed && prompt.resendable) (appL10n.chatEditFailedSubmission, () => _editFailedSubmission(prompt)),
        if (canAct && prompt.resendable && widget.onSendNow != null)
          (_running ? appL10n.chatSendNow : appL10n.commonSend, () => widget.onSendNow!(prompt)),
        if (canAct && _running && prompt.slot == InboxSlot.nextTurn)
          (appL10n.chatSwitchToSteer, () => chat.steerQueued(prompt)),
        if (canAct && widget.onWithdraw != null) (appL10n.chatWithdraw, () => widget.onWithdraw!(prompt)),
      ],
    );
  }

  Future<void> _editFailedSubmission(PendingPrompt prompt) async {
    final sessionId = widget.sessionId;
    final client = ref.read(activeConnectionProvider).value?.client;
    final generation = client?.mux.generation;
    final readyNumber = client?.mux.lastReadyGenerationNumber;
    var retired = false;
    final connection = ref.listenManual(activeConnectionProvider.select((c) => c.value?.client), (_, next) {
      if (!identical(next, client)) retired = true;
    });
    var text = withoutAppNotes(prompt.text);
    try {
      final edited = await showAppDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(appL10n.chatEditFailedSubmission),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  initialValue: text,
                  onChanged: (value) => text = value,
                  autofocus: true,
                  minLines: 2,
                  maxLines: 8,
                ),
                if (prompt.attachments.isNotEmpty) SentAttachments.pending(prompt.attachments),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: Text(appL10n.commonCancel)),
            TextButton(onPressed: () => Navigator.pop(dialog, text), child: Text(appL10n.commonSend)),
          ],
        ),
      );
      if (edited == null ||
          !mounted ||
          retired ||
          widget.sessionId != sessionId ||
          !identical(ref.read(activeConnectionProvider).value?.client, client) ||
          !identical(client?.mux.generation, generation) ||
          client?.mux.lastReadyGenerationNumber != readyNumber) {
        return;
      }
      final retry = edited.trim().isEmpty ? edited : withAppNotesOf(prompt.text, edited);
      await ref.read(chatProvider(sessionId).notifier).retryFailed(prompt, retry);
    } finally {
      connection.close();
    }
  }


  Widget _reply(AssistantChatItem item, bool showActions, TurnTrace? footnote) {
    if (item.text.contains('![')) {
      if (withoutShownImages(item.text, ref.read(sessionMediaPathsProvider(widget.sessionId))) case final text?) {
        item = replyWithText(item, text);
      }
    }
    final chat = ref.read(chatProvider(widget.sessionId).notifier);
    final branchable = chat.branchPointAfter(item) != null;
    final prompt = branchable && widget.onResend != null
        ? regenerablePrompt(ref.read(chatProvider(widget.sessionId)), item)
        : null;
    final stamp = replyStampOf(item);
    final message = AssistantMessage(
      item: item,
      showActions: showActions,
      onBranch: branchable ? () => _branch(item) : null,
      branching: _forkingId == item.id,
      onRegenerate: prompt == null ? null : () => _regenerate(item, prompt),
      regenerating: _regeneratingId == item.id,
      onQuote: widget.onQuote == null ? null : _quote,
      footnote: footnote == null ? null : _footnote(footnote),
      onTap: stamp == null ? null : () => _toggleStamp(item.key),
      stamp: stamp == null ? null : MessageStampLine(id: item.key, open: _stamp, label: stamp),
    );
    final s = ref.read(chatProvider(widget.sessionId));
    return DshUiScope(
      sessionId: widget.sessionId,
      messageId: item.id,
      state: !item.text.contains('dsh-ui') && !item.text.contains('dsh-app') && !item.text.contains('{')
          ? DshUiState.expired
          : dshUiStateFor(
              items: s.items,
              messageId: item.id,
              running: s.running,
              pending: [for (final p in s.pending) p.text],
            ),
      onReply: chat.send,
      onAskResend: chat.send,
      child: showActions && _hasVersions && item.seq != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                message,
                _VersionNavigation(sessionId: widget.sessionId, seq: item.seq!, afterReply: true),
              ],
            )
          : message,
    );
  }

  Widget _footnote(TurnTrace trace) => Consumer(
    builder: (context, ref, _) {
      if (ref.watch(uiHiddenProvider(UiHideItem.turnFooter))) return const SizedBox.shrink();
      return TurnFootnote(
        trace: trace,
        showTokens: !ref.watch(uiHiddenProvider(UiHideItem.tokenCount)),
        notes: ref.watch(nativeTurnNoteProvider((widget.sessionId, trace.turn))),
        onTap: () => showTrajectorySheet(context, sessionId: widget.sessionId, turn: trace.turn),
      );
    },
  );

  Future<void> _branch(AssistantChatItem item) async {
    if (_forkingId != null || _regeneratingId != null) return;
    _clearBuiltRows(() => _forkingId = item.id);
    try {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final outcome = await ref.read(chatProvider(widget.sessionId).notifier).branchAfter(item);
      if (outcome == null || !mounted) return;
      _openFork(outcome, messenger, appL10n.chatContinuedInNewChat);
    } finally {
      if (mounted) _clearBuiltRows(() => _forkingId = null);
    }
  }

  Future<void> _regenerate(AssistantChatItem item, UserChatItem prompt) async {
    final resend = widget.onResend;
    if (resend == null || _forkingId != null || _regeneratingId != null) {
      return;
    }
    final sessionId = widget.sessionId;
    final host = ref.read(activeHostProvider);
    final selected = ref.read(currentSessionProvider.notifier).selectionRevision;
    final client = ref.read(activeConnectionProvider).value?.client;
    final generation = client?.mux.generation;
    final readyGeneration = client?.mux.lastReadyGenerationNumber;
    var retired = false;
    final connection = ref.listenManual(activeConnectionProvider.select((c) => c.value?.client), (_, next) {
      if (!identical(next, client)) retired = true;
    });
    bool current() =>
        mounted &&
        !retired &&
        widget.sessionId == sessionId &&
        ref.read(activeHostProvider) == host &&
        ref.read(currentSessionProvider.notifier).selectionRevision == selected &&
        identical(ref.read(activeConnectionProvider).value?.client, client) &&
        identical(client?.mux.generation, generation) &&
        client?.mux.lastReadyGenerationNumber == readyGeneration;
    _clearBuiltRows(() => _regeneratingId = item.id);
    try {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final chat = ref.read(chatProvider(sessionId).notifier);
      final List<DraftAttachment> images;
      try {
        images = await resendImages(prompt, (image) => sessionImageBytes(ref, sessionId, image));
      } catch (_) {
        if (current()) chat.reportError(appL10n.chatReadOriginalImageFailed);
        return;
      }
      if (!current()) return;
      final outcome = await chat.forkBeforePrompt(prompt, action: appL10n.chatRegenerateFailed);
      if (outcome == null || !current()) return;
      await _recordVersion(host, prompt, outcome);
      if (!current()) return;
      if (outcome.queueStateUnknown) {
        _openFork(outcome, messenger, appL10n.chatRegenerateQueueUnknown);
        unawaited(resend(outcome.sessionId, withoutAppNotes(prompt.text), images, send: false));
        return;
      }
      _openFork(outcome, messenger, appL10n.chatRegeneratedInNewChat);
      unawaited(resend(outcome.sessionId, prompt.text, images));
    } finally {
      connection.close();
      if (mounted) _clearBuiltRows(() => _regeneratingId = null);
    }
  }

  Future<void> _editPrompt(UserChatItem item) async {
    if (_forkingId != null || _regeneratingId != null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final compose = widget.onEditPrompt;
    final host = ref.read(activeHostProvider);
    final selected = ref.read(currentSessionProvider.notifier).selectionRevision;
    final client = ref.read(activeConnectionProvider).value?.client;
    bool current() =>
        mounted &&
        ref.read(activeHostProvider) == host &&
        ref.read(currentSessionProvider.notifier).selectionRevision == selected &&
        identical(ref.read(activeConnectionProvider).value?.client, client);
    _clearBuiltRows(() => _forkingId = 'edit:${item.seq}');
    try {
      final outcome = await ref.read(chatProvider(widget.sessionId).notifier).forkBeforePrompt(item);
      if (outcome == null || !current()) return;
      await _recordVersion(host, item, outcome, edited: true);
      if (!current()) return;
      final attached = item.images.isNotEmpty || item.files.isNotEmpty;
      _openFork(outcome, messenger, attached ? appL10n.chatOpenedInNewChatReattach : appL10n.chatOpenedInNewChat);
      compose?.call(withoutAppNotes(item.text));
    } finally {
      if (mounted) _clearBuiltRows(() => _forkingId = null);
    }
  }

  Future<void> _recordVersion(HostRef host, UserChatItem prompt, ForkOutcome outcome, {bool edited = false}) => ref
      .read(replyVersionsProvider.notifier)
      .recordFork(
        host,
        parentSessionId: widget.sessionId,
        parentPromptSeq: prompt.seq,
        childSessionId: outcome.sessionId,
        edited: edited,
      );

  void _openFork(ForkOutcome outcome, ScaffoldMessengerState? messenger, String message) {
    final source = widget.sessionId;
    final current = ref.read(currentSessionProvider.notifier);
    unawaited(ref.read(sessionsProvider.notifier).refresh());
    current.select(outcome.sessionId);
    final left = outcome.leftQueued;
    final text = outcome.queueStateUnknown || left == 0 ? message : appL10n.chatForkQueuedLeft(message, left);
    void back() => current.select(source);
    if (widget.onToast case final toast?) {
      toast(text, actionLabel: appL10n.chatReturnToOriginal, onAction: back);
      return;
    }
    messenger?.showSnackBar(
      SnackBar(
        content: Text(text),
        persist: false,
        action: SnackBarAction(label: appL10n.chatReturnToOriginal, onPressed: back),
      ),
    );
  }

  bool _openSubagent(String id) {
    if (!ref.read(hostSessionsProvider).containsKey(id)) return false;
    selectConversation(ref, id);
    return true;
  }

  NoticeAction? _noticeAction(NoticeChatItem notice) {
    final s = ref.read(chatProvider(widget.sessionId));
    if (s.running) return null;
    final code = notice.failure?.code ?? '';
    final refused = notice.kind == 'error' && (modelRefusalCodes.contains(code) || code == 'CONTEXT_WINDOW_EXCEEDED');
    final repeatable = switch (notice.kind) {
      'error' =>
        !refused && !const {'AUTH', 'INVALID_CREDENTIAL', 'QUOTA'}.contains(code) && !code.startsWith('ACCOUNT_'),
      'interrupted' || 'max-tokens' => true,
      _ => false,
    };
    if (!repeatable && !refused) return null;
    final at = s.items.lastIndexOf(notice);
    if (at < 0 || s.items.skip(at + 1).any((item) => item is! NoticeChatItem || item.kind != 'retry')) {
      return null;
    }
    if (refused) {
      if (code == 'CLIENT_UPGRADE_REQUIRED' && !wordsForIos && ref.read(activeHostProvider).kind == HostKind.local) {
        return (label: appL10n.updateCheck, onPressed: () => checkForUpdates(context, ref));
      }
      return widget.onSwitchModel == null ? null : (label: appL10n.chatSwitchModel, onPressed: _switchModel);
    }
    if (s.pending.isNotEmpty) return null;
    if (s.conversationContinuation == notice.seq) {
      final chat = ref.read(chatProvider(widget.sessionId).notifier);
      final retry = notice.kind == 'error';
      return (
        label: _rerunning
            ? (retry ? appL10n.chatRetrying : appL10n.chatContinuing)
            : (retry ? appL10n.commonRetry : appL10n.commonContinue),
        onPressed: () async {
          if (_rerunning) return;
          setState(() => _rerunning = true);
          await chat.continueFailedTurn();
          if (mounted) setState(() => _rerunning = false);
        },
      );
    }
    final turn = s.turns.where((turn) => turn.endSeq == notice.seq).firstOrNull;
    if (turn == null) return null;
    UserChatItem? prompt;
    var worked = false;
    for (var i = at - 1; i >= 0 && prompt == null; i--) {
      final item = s.items[i];
      if (item is NoticeChatItem && item.kind != 'retry') break;
      if (item is UserChatItem && item.seq < turn.startSeq) break;
      switch (item) {
        case final UserChatItem item:
          prompt = item;
        case ToolChatItem():
          worked = true;
        case AssistantChatItem(:final text) when text.trim().isNotEmpty:
          worked = true;
        default:
          break;
      }
    }
    if (prompt == null) return null;
    final chat = ref.read(chatProvider(widget.sessionId).notifier);
    if (notice.kind == 'error' &&
        !worked &&
        prompt.images.isEmpty &&
        prompt.files.isEmpty &&
        prompt.text.trim().isNotEmpty) {
      final text = prompt.text;
      return (label: appL10n.commonRetry, onPressed: () => chat.send(text));
    }
    return (label: appL10n.commonContinue, onPressed: () => chat.send(appL10n.commonContinue));
  }

  Widget _rowWidget(ChatRow row) {
    final (seq, messageKey, directTurn) = switch (row) {
      AssistantRow(:final item) => (item.seq, item.rowKey, null),
      ToolCallRow(:final item) => (item.seq, null, null),
      ToolGroupRow(:final tools) => (tools.first.seq, null, null),
      TurnProcessRow(:final trace) => (null, null, trace.turn),
      _ => (null, null, null),
    };
    final match = messageKey == null ? null : RegExp(r'^m([0-9]+)[.]').firstMatch(messageKey);
    int? turn = directTurn ?? (match == null ? null : int.tryParse(match.group(1)!));
    if (turn == null && seq != null) {
      for (final trace in ref.read(chatProvider(widget.sessionId)).turns.reversed) {
        if (seq > trace.startSeq && (trace.endSeq == null || seq < trace.endSeq!)) {
          turn = trace.turn;
          break;
        }
      }
    }
    final body = _rowContent(row);
    if (turn == null) return body;
    final knownSessions = ref.exists(sessionsProvider) ? ref.read(sessionsProvider).value : null;
    final cwd =
        ref.read(chatProvider(widget.sessionId).notifier).header?.cwd ??
        knownSessions?.where((session) => session.sessionId == widget.sessionId).firstOrNull?.cwd;
    return MarkdownImageScope(sessionId: widget.sessionId, baseDir: cwd, turn: turn, child: body);
  }

  void _restoreVersionBinding(HostRef host) {
    final id = widget.sessionId;
    final seq = firstOwnForkPrompt(ref.read(chatProvider(id).notifier).events);
    if (seq == null || seq == _bindingVersionSeq) return;
    _bindingVersionSeq = seq;
    _afterFrame(() {
      if (widget.sessionId == id && ref.read(activeHostProvider) == host) {
        unawaited(ref.read(replyVersionsProvider.notifier).bindChildPrompt(host, id, seq));
      }
    });
  }

  Widget _userBubble(String key, UserChatItem item) {
    final bubble = UserBubble(
      item: item,
      text: withoutAppNotes(item.text),
      attachments: item.images.isEmpty && item.files.isEmpty
          ? null
          : SentAttachments.echoed(sessionId: widget.sessionId, images: item.images, files: item.files),
      onEdit: widget.onEditPrompt == null ? null : () => _editPrompt(item),
      onQuote: widget.onQuote == null ? null : _quote,
      onTap: () => _toggleStamp(key),
      stamp: MessageStampLine(id: key, open: _stamp, label: () => formatWhen(item.time), end: true),
    );
    if (!_hasVersions) return bubble;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        bubble,
        _VersionNavigation(sessionId: widget.sessionId, seq: item.seq),
      ],
    );
  }

  Widget _rowContent(ChatRow row) {
    return switch (row) {
      UserRow(:final item, :final key) => LandingGlow(
        id: key,
        glow: _glow,
        child: switch (dshUiReplyChip(item.text)) {
          final chip? => DshUiReplyChip(label: chip),
          null => _userBubble(key, item),
        },
      ),
      PendingRow(:final prompt) => _pendingBubble(prompt),
      AssistantRow(:final item, :final showActions, :final footnote) => _reply(item, showActions, footnote),
      TurnFootnoteRow(:final trace) => Bleed(
        horizontal: 8,
        child: Align(alignment: Alignment.centerLeft, child: _footnote(trace)),
      ),
      ToolCallRow(:final item, :final card) => ToolRow(
        item: item,
        card: card,
        onRespond: _respond,
        onAllowAll: _allowAll,
        autoAnswered: _autoAnswered,
        onOpenSubagent: _openSubagent,
      ),
      ToolGroupRow(:final tools, :final live) => ToolGroup(
        tools: tools,
        live: live,
        onRespond: _respond,
        onAllowAll: _allowAll,
        autoAnswered: _autoAnswered,
        onOpenSubagent: _openSubagent,
      ),
      final TurnProcessRow row => TurnProcess(
        row: row,
        settle: _settling.remove(row.key),
        buildRow: _rowWidget,
        gapBefore: (r, prev) => _gapBefore(r, prev, _builtShapes),
      ),
      NoticeRowData(:final item) => NoticeRow(item: item, action: _noticeAction(item)),
      ChangeCardRow(:final files) => ChangeCard(files: files),
      ArtifactCardRow(:final group) => ArtifactCard(sessionId: widget.sessionId, group: group),
      CommandNoticeRow(:final notice) => CommandRow(notice: notice),
      ApprovalRow(:final request) => ApprovalCard(request: request, onRespond: _respond, onAllowAll: _allowAll),
      QuestionRow(:final request) => _InlineEditorReveal(
        onShow: _revealInlineEditor,
        child: QuestionCard(request: request, onAnswer: _answer, onReject: _rejectQuestion),
      ),
    };
  }
}

Widget _chatRowFrame(
  BuildContext context,
  ChatRow row, {
  required double gap,
  required int? fresh,
  required ThemeShapeSpec shapes,
  ThemeTurnDivider divider = ThemeTurnDivider.none,
  Color? dividerColor,
  bool snapPadding = false,
  required Widget child,
}) {
  final gutter = AppSpace.chatGutter(shapes.gutter);
  final padding = EdgeInsets.fromLTRB(gutter, gap, gutter, 0);
  final body = StreamFadeIn(
    enabled: fresh != null,
    index: fresh ?? 0,
    rise: row is UserRow || row is PendingRow,
    child: child,
  );
  return KeyedSubtree(
    key: ValueKey<String>(row.key),
    child: Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: AppSpace.chatWidth),
        child: row is AssistantRow
            ? AnimatedPadding(
                duration: snapPadding ? Duration.zero : AppMotion.of(context, AppMotion.quick),
                curve: AppMotion.std,
                padding: padding,
                child: SizedBox(width: double.infinity, child: body),
              )
            : Container(
                width: double.infinity,
                padding: padding,
                foregroundDecoration: divider == ThemeTurnDivider.none
                    ? null
                    : _TurnDividerDecoration(divider, dividerColor!, gap, gutter),
                child: body,
              ),
      ),
    ),
  );
}

class _VersionNavigation extends ConsumerWidget {
  const _VersionNavigation({required this.sessionId, required this.seq, this.afterReply = false});

  final String sessionId;
  final int seq;
  final bool afterReply;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final family = ref.watch(replyVersionsProvider).value;
    if (family == null || family.host != ref.watch(activeHostProvider)) return const SizedBox.shrink();
    final anchor = ref.watch(
      _versionAnchorsProvider(sessionId).select((anchors) => afterReply ? anchors.byReply[seq] : anchors.byPrompt[seq]),
    );
    if (anchor == null) return const SizedBox.shrink();
    final known = ref.watch(hostSessionsProvider);
    final archived = ref.read(sessionsProvider.notifier).archivedSessions.map((session) => session.sessionId).toSet();
    final selection = family.selectionFor(
      sessionId,
      anchor.promptSeq,
      availableSessionIds: known.isEmpty && archived.isEmpty
          ? null
          : family
                .sessionIdsFor(sessionId)
                .where((id) => (known.isEmpty || known.containsKey(id)) && !archived.contains(id))
                .toSet(),
    );
    if (selection == null || afterReply != (!selection.hasEdits && anchor.hasReply)) {
      return const SizedBox.shrink();
    }
    final (:versions, :index, hasEdits: _) = selection;
    final muted = DshColors.of(context).textTertiary;
    final style = IconButton.styleFrom(
      minimumSize: const Size.square(36),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      iconSize: 17,
      foregroundColor: muted,
    );
    Widget arrow(int target, IconData icon, String label) => IconButton(
      tooltip: label,
      style: style,
      onPressed: target < 0 || target >= versions.length
          ? null
          : () {
              if (ref.read(activeHostProvider) != family.host) return;
              final version = versions[target];
              ref
                  .read(chatRevealProvider.notifier)
                  .reveal(version.sessionId, promptSeq: version.promptSeq, afterReply: afterReply);
              ref.read(currentSessionProvider.notifier).select(version.sessionId);
            },
      icon: Icon(icon),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        arrow(index - 1, AppIcons.keyLeft, appL10n.chatPreviousReplyVersion),
        Text('${index + 1}/${versions.length}', style: Theme.of(context).textTheme.labelMedium?.copyWith(color: muted)),
        arrow(index + 1, AppIcons.keyRight, appL10n.chatNextReplyVersion),
      ],
    );
  }
}

typedef _VersionAnchor = ({int promptSeq, bool hasReply});

bool _isStreamingDraftItem(ChatItem item) => switch (item) {
  AssistantChatItem(:final seq, :final streaming) => seq == null && streaming,
  ToolChatItem(:final seq) => seq == null,
  _ => false,
};

class _VersionAnchors {
  const _VersionAnchors(this.byPrompt, this.byReply);

  final Map<int, _VersionAnchor> byPrompt;
  final Map<int, _VersionAnchor> byReply;

  factory _VersionAnchors.from(ChatState state) {
    final byPrompt = <int, _VersionAnchor>{};
    final byReply = <int, _VersionAnchor>{};
    final turns = state.turns;

    final finished = <(int, int)>[];
    var sorted = true;
    var prevStart = 0;
    for (final turn in turns) {
      final end = turn.endSeq;
      if (end == null || end < turn.startSeq) continue;
      if (finished.isNotEmpty && turn.startSeq < prevStart) sorted = false;
      prevStart = turn.startSeq;
      finished.add((turn.startSeq, end));
    }
    if (!sorted) {
      finished.sort((a, b) => a.$1.compareTo(b.$1));
    }
    final merged = <(int, int)>[];
    for (final span in finished) {
      if (merged.isEmpty || span.$1 > merged.last.$2) {
        merged.add(span);
      } else if (span.$2 > merged.last.$2) {
        merged[merged.length - 1] = (merged.last.$1, span.$2);
      }
    }

    bool inFinishedTurn(int seq) {
      var lo = 0;
      var hi = merged.length - 1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        final span = merged[mid];
        if (seq < span.$1) {
          hi = mid - 1;
        } else if (seq > span.$2) {
          lo = mid + 1;
        } else {
          return true;
        }
      }
      return false;
    }

    int? prompt;
    int? reply;
    void flush() {
      final p = prompt;
      if (p == null) return;
      final r = reply;
      final anchor = (promptSeq: p, hasReply: r != null && inFinishedTurn(r));
      byPrompt.putIfAbsent(p, () => anchor);
      if (r != null) byReply[r] = anchor;
    }

    for (final item in state.items) {
      if (item is UserChatItem) {
        flush();
        prompt = item.seq;
        reply = null;
      } else if (item is AssistantChatItem &&
          !item.screenLine &&
          !item.streaming &&
          !item.interrupted &&
          item.text.trim().isNotEmpty) {
        reply = item.seq ?? reply;
      }
    }
    flush();
    return _VersionAnchors(byPrompt, byReply);
  }
}

final _versionAnchorsProvider = Provider.autoDispose.family<_VersionAnchors, String>((ref, sessionId) {
  ref.watch(
    chatProvider(sessionId).select((s) {
      final items = s.items;
      var durableCount = items.length;
      while (durableCount > 0 && _isStreamingDraftItem(items[durableCount - 1])) {
        durableCount--;
      }
      final lastDurable = durableCount > 0 ? items[durableCount - 1] : null;
      return (s.turns, durableCount, lastDurable);
    }),
  );
  return _VersionAnchors.from(ref.read(chatProvider(sessionId)));
});

class _InlineEditorReveal extends SingleChildRenderObjectWidget {
  const _InlineEditorReveal({required this.onShow, required super.child});

  final bool Function(RenderObject, Rect?, Duration, Curve) onShow;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderInlineEditorReveal(onShow);

  @override
  void updateRenderObject(BuildContext context, _RenderInlineEditorReveal renderObject) {
    renderObject.onShow = onShow;
  }
}

class _RenderInlineEditorReveal extends RenderProxyBox {
  _RenderInlineEditorReveal(this.onShow);

  bool Function(RenderObject, Rect?, Duration, Curve) onShow;

  @override
  void showOnScreen({
    RenderObject? descendant,
    Rect? rect,
    Duration duration = Duration.zero,
    Curve curve = Curves.ease,
  }) {
    if (descendant != null && onShow(descendant, rect, duration, curve)) return;
    super.showOnScreen(descendant: descendant, rect: rect, duration: duration, curve: curve);
  }
}

class _ForwardRowDelegate extends SliverChildBuilderDelegate {
  const _ForwardRowDelegate(super.builder, {required int super.childCount, required super.findChildIndexCallback});

  @override
  Widget? build(BuildContext context, int index) => index < 0 || index >= childCount! ? null : builder(context, index);
}

class _HistoryHeader extends StatelessWidget {
  const _HistoryHeader({required this.loading, required this.hasMore});

  final bool loading;
  final bool hasMore;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final fluid = AppMotion.fluid(context);
    return SmoothSize(
      duration: AppMotion.of(context, AppMotion.quick),
      curve: AppMotion.std,
      child: !loading && !hasMore
          ? const SizedBox.shrink()
          : SizedBox(
              height: 48,
              child: Center(
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.quick),
                  child: loading
                      ? fluid
                            ? QuietArc(key: const ValueKey('loading'), size: 16, color: primary)
                            : SizedBox.square(
                                key: const ValueKey('loading'),
                                dimension: 16,
                                child: CircularProgressIndicator(strokeWidth: 1.8, color: primary),
                              )
                      : const SizedBox.shrink(key: ValueKey('idle')),
                ),
              ),
            ),
    );
  }
}

class _JumpToBottom extends StatelessWidget {
  const _JumpToBottom({
    required this.visible,
    required this.hasNew,
    required this.newCount,
    required this.waiting,
    required this.onTap,
  });

  final ValueListenable<bool> visible;
  final ValueListenable<bool> hasNew;
  final ValueListenable<int> newCount;
  final int waiting;
  final VoidCallback onTap;

  static const _size = 44.0;
  static const _fluidOffset = 10.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final quick = AppMotion.of(context, AppMotion.quick);
    final fluid = AppMotion.fluid(context);
    final popDuration = AppMotion.of(context, AppMotion.popCurve.duration);

    final pill = GlassSurface(
      key: const ValueKey('waiting'),
      tier: GlassTier.chrome,
      blur: false,
      stadium: true,
      onTap: onTap,
      child: SizedBox(
        height: _size,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.approval, size: 18, color: dsh.warning),
              const SizedBox(width: 8),
              RollingCount(l10n.chatWaitingCount(waiting), style: AppType.tabular(theme.textTheme.labelLarge!)),
              const SizedBox(width: 4),
              Icon(AppIcons.scrollToBottom, size: 18, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );

    final circle = SizedBox.square(
      key: const ValueKey('jump'),
      dimension: _size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: GlassSurface(
              tier: GlassTier.chrome,
              blur: false,
              circle: true,
              onTap: onTap,
              child: Center(child: Icon(AppIcons.scrollToBottom, size: 22, color: colors.onSurface)),
            ),
          ),
          Positioned(
            top: 2,
            right: 2,
            child: ValueListenableBuilder<bool>(
              valueListenable: hasNew,
              builder: (context, fresh, _) => ValueListenableBuilder<int>(
                valueListenable: newCount,
                builder: (context, count, _) {
                  final showDot = fresh && count == 0;
                  return AnimatedScale(
                    scale: showDot ? 1 : 0,
                    duration: fluid && showDot ? popDuration : quick,
                    curve: fluid && showDot ? AppMotion.popCurve : AppMotion.std,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: colors.primary,
                        shape: BoxShape.circle,
                        border: Border.all(color: colors.surface, width: 1.5),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          Positioned(
            top: -4,
            right: -4,
            child: ValueListenableBuilder<int>(
              valueListenable: newCount,
              builder: (context, count, _) {
                final showBadge = count > 0;
                return AnimatedScale(
                  scale: showBadge ? 1 : 0.9,
                  duration: fluid && showBadge ? popDuration : quick,
                  curve: fluid && showBadge ? AppMotion.popCurve : AppMotion.enter,
                  child: AnimatedOpacity(
                    opacity: showBadge ? 1 : 0,
                    duration: quick,
                    child: showBadge ? _UnreadCountBadge(count: count) : const SizedBox.shrink(),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );

    return ValueListenableBuilder<bool>(
      valueListenable: visible,
      builder: (context, show, _) {
        final offsetY = fluid && !show ? _fluidOffset : 0.0;
        return PetAvoid(
          active: show,
          child: IgnorePointer(
            ignoring: !show,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: offsetY),
              duration: fluid && show ? popDuration : quick,
              curve: fluid && show ? AppMotion.popCurve : AppMotion.exit,
              builder: (context, dy, child) => Transform.translate(offset: Offset(0, dy), child: child),
              child: AnimatedScale(
                scale: show ? 1 : (fluid ? 0.6 : 0.8),
                duration: fluid && show ? popDuration : quick,
                curve: fluid && show ? AppMotion.popCurve : AppMotion.enter,
                child: AnimatedOpacity(
                  opacity: show ? 1 : 0,
                  duration: quick,
                  child: Semantics(
                    button: true,
                    label: waiting > 0 ? l10n.chatWaitingBackToBottom(waiting) : l10n.chatBackToBottom,
                    excludeSemantics: true,
                    onTap: onTap,
                    child: AnimatedSwitcher(
                      duration: quick,
                      layoutBuilder: (current, previous) =>
                          Stack(alignment: Alignment.centerRight, children: [...previous, ?current]),
                      child: waiting > 0 ? pill : circle,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _UnreadCountBadge extends StatelessWidget {
  const _UnreadCountBadge({required this.count});

  final int count;

  static const _height = 18.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = count > 99 ? '99+' : '$count';
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: _height, minHeight: _height, maxHeight: _height),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: colors.primary,
          shape: StadiumBorder(side: BorderSide(color: colors.surface, width: 1.5)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: Center(
            widthFactor: 1,
            child: RollingCount(
              label,
              textScaler: TextScaler.noScaling,
              style: AppType.tabular(
                theme.textTheme.labelSmall!.copyWith(
                  fontSize: 10.5,
                  color: colors.onPrimary,
                  fontWeight: FontWeight.w600,
                  height: 1,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FollowPhysics extends ScrollPhysics {
  const _FollowPhysics(this.follows, {required this.glides, super.parent});

  final bool Function() follows;

  final bool Function() glides;

  @override
  _FollowPhysics applyTo(ScrollPhysics? ancestor) =>
      _FollowPhysics(follows, glides: glides, parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final adjusted = super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
    if (isScrolling || velocity != 0 || !follows()) return adjusted;
    final at = newPosition.pixels > oldPosition.pixels ? newPosition.pixels : oldPosition.pixels;
    if (oldPosition.maxScrollExtent - at > 1 && !glides()) return adjusted;
    if (glides() && newPosition.maxScrollExtent >= at) return adjusted;
    return newPosition.maxScrollExtent;
  }
}

class _TopBoundedScrollController extends ScrollController {
  _TopBoundedScrollController(this.leadingBoundary, this.prependCorrection);

  final double? Function() leadingBoundary;
  final double Function() prependCorrection;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _TopBoundedScrollPosition(
        leadingBoundary: leadingBoundary,
        prependCorrection: prependCorrection,
        physics: physics,
        context: context,
        initialPixels: initialScrollOffset,
        keepScrollOffset: keepScrollOffset,
        oldPosition: oldPosition,
        debugLabel: debugLabel,
      );
}

class _TopBoundedScrollPosition extends ScrollPositionWithSingleContext {
  _TopBoundedScrollPosition({
    required this.leadingBoundary,
    required this.prependCorrection,
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  final double? Function() leadingBoundary;
  final double Function() prependCorrection;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final correction = prependCorrection();
    if (correction.abs() > precisionErrorTolerance) {
      correctBy(correction);
      return false;
    }
    if (minScrollExtent == 0) {
      final leading = leadingBoundary();
      if (leading != null && leading.isFinite && leading > 0) {
        minScrollExtent = leading;
        maxScrollExtent = math.max(leading, maxScrollExtent);
      }
    }
    if (!hasContentDimensions || minScrollExtent == maxScrollExtent) {
      final initial = hasContentDimensions ? pixels.clamp(minScrollExtent, maxScrollExtent) : maxScrollExtent;
      if (initial != pixels) {
        correctPixels(initial);
        return false;
      }
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

class StatusBarTop extends ScrollController {
  VoidCallback? onTap;

  @override
  bool get hasClients => true;

  @override
  Future<void> animateTo(double offset, {required Duration duration, required Curve curve}) async => onTap?.call();
}

class _TurnDividerDecoration extends Decoration {
  const _TurnDividerDecoration(this.style, this.color, this.gap, this.gutter);

  final ThemeTurnDivider style;
  final Color color;
  final double gap;
  final double gutter;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _TurnDividerPainter(this);

  @override
  bool operator ==(Object other) =>
      other is _TurnDividerDecoration &&
      other.style == style &&
      other.color == color &&
      other.gap == gap &&
      other.gutter == gutter;

  @override
  int get hashCode => Object.hash(style, color, gap, gutter);
}

class _TurnDividerPainter extends BoxPainter {
  _TurnDividerPainter(this._mark);

  final _TurnDividerDecoration _mark;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final y = offset.dy + _mark.gap / 2;
    final left = offset.dx + _mark.gutter;
    final right = offset.dx + configuration.size!.width - _mark.gutter;
    final paint = Paint()
      ..color = _mark.color
      ..strokeWidth = 1;
    switch (_mark.style) {
      case ThemeTurnDivider.none:
        break;
      case ThemeTurnDivider.hairline:
        canvas.drawLine(Offset(left, y), Offset(right, y), paint);
      case ThemeTurnDivider.dashed:
        for (var x = left; x < right; x += 8) {
          canvas.drawLine(Offset(x, y), Offset(math.min(x + 4, right), y), paint);
        }
      case ThemeTurnDivider.dots:
        final centre = (left + right) / 2;
        for (final dx in const [-8.0, 0.0, 8.0]) {
          canvas.drawCircle(Offset(centre + dx, y), 1.5, paint);
        }
      case ThemeTurnDivider.fade:
        final rect = Rect.fromLTWH(left, y - 0.5, math.max(1, right - left), 1);
        final fadePaint = Paint()
          ..shader = LinearGradient(
            colors: [_mark.color.withValues(alpha: 0), _mark.color, _mark.color, _mark.color.withValues(alpha: 0)],
            stops: const [0.0, 0.22, 0.78, 1.0],
          ).createShader(rect);
        canvas.drawRect(rect, fadePaint);
    }
  }
}
