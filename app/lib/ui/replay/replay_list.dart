import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/app_notes.dart';
import '../../state/settings_state.dart';
import '../chat/chat_rows.dart';
import '../chat/dsh_ui/dsh_ui.dart';
import '../chat/widgets/assistant_message.dart';
import '../chat/widgets/attachments.dart';
import '../chat/widgets/change_card.dart';
import '../chat/widgets/command_row.dart';
import '../chat/widgets/notice_row.dart';
import '../chat/widgets/stream_motion.dart';
import '../chat/widgets/tool_row.dart';
import '../chat/widgets/turn_footnote.dart';
import '../chat/widgets/turn_process.dart';
import '../chat/widgets/user_bubble.dart';
import '../common/bleed.dart';
import '../theme/theme.dart';
import 'replay_frame.dart';

const replaySessionId = 'replay';

class ReplayList extends ConsumerStatefulWidget {
  const ReplayList({
    super.key,
    required this.frame,
    required this.topInset,
    required this.bottomInset,
    required this.live,
    this.scrolledUnder,
    this.controller,
  });

  final ReplayFrame frame;

  final double topInset;

  final double bottomInset;

  final bool live;

  final ValueNotifier<double>? scrolledUnder;
  final ScrollController? controller;

  @override
  ConsumerState<ReplayList> createState() => _ReplayListState();
}

class _ReplayListState extends ConsumerState<ReplayList> {
  late final ScrollController _scroll = widget.controller ?? ScrollController();

  bool _pinned = true;
  late final _physics = _FollowPhysics(() => _pinned);

  List<ChatRow> _rows = const [];
  Map<String, int> _rowIndices = const {};
  Set<int> _running = const {};
  final Map<String, int> _fresh = {};
  final Set<String> _settling = {};

  @override
  void dispose() {
    if (widget.controller == null) _scroll.dispose();
    super.dispose();
  }

  void _derive(ReplayFrame frame, {required bool fold}) {
    final rows = deriveRows(
      items: frame.items,
      commands: frame.commands,
      turns: frame.turns,
      running: frame.running,
      foldTurns: fold,
    );
    final running = {
      for (final t in frame.turns)
        if (t.running) t.startSeq,
    };
    if (widget.live) {
      var order = 0;
      for (final row in rows) {
        if (_rowIndices.containsKey(row.key)) continue;
        final animate = switch (row) {
          TurnProcessRow() => false,
          _ => true,
        };
        if (animate) _fresh[row.key] = order++;
        if (row is TurnProcessRow && _running.contains(row.trace.startSeq)) _settling.add(row.key);
      }
    } else {
      _fresh.clear();
      _settling.clear();
    }
    _rows = rows;
    _rowIndices = {for (var i = rows.length - 1; i >= 0; i--) rows[i].key: i};
    _running = running;
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    final m = n.metrics;
    final under = widget.scrolledUnder;
    if (under != null) under.value = ((m.pixels - m.minScrollExtent) / 24).clamp(0.0, 1.0);
    if (n is ScrollUpdateNotification && n.dragDetails != null) {
      _pinned = m.maxScrollExtent - m.pixels < 48;
    } else if (n is ScrollEndNotification) {
      _pinned = m.maxScrollExtent - m.pixels < 48;
    }
    return false;
  }

  void _followAfterFrame() {
    if (!_pinned) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || !_pinned) return;
      final p = _scroll.position;
      if (p.maxScrollExtent - p.pixels > 0.5) _scroll.jumpTo(p.maxScrollExtent);
    });
  }

  @override
  void didUpdateWidget(ReplayList old) {
    super.didUpdateWidget(old);
    if (!widget.live && widget.frame.visible < old.frame.visible) _pinned = true;
  }

  @override
  Widget build(BuildContext context) {
    _derive(widget.frame, fold: ref.watch(settingsProvider.select((s) => s.foldCompletedTurns)));
    _followAfterFrame();
    final rows = _rows;
    final indices = _rowIndices;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: CustomScrollView(
        controller: _scroll,
        physics: _physics,
        slivers: [
          SliverToBoxAdapter(child: SizedBox(height: widget.topInset + AppSpace.sm)),
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, i) => _buildRow(rows, i),
              childCount: rows.length,
              findChildIndexCallback: (key) => key is ValueKey<String> ? indices[key.value] : null,
            ),
          ),
          SliverToBoxAdapter(child: SizedBox(height: widget.bottomInset + AppSpace.sm)),
        ],
      ),
    );
  }

  Widget _buildRow(List<ChatRow> rows, int index) {
    final row = rows[index];
    final previous = index > 0 ? rows[index - 1] : null;
    final fresh = _fresh.remove(row.key);
    final gutter = AppSpace.chatGutter(AppSpace.gutter);
    return KeyedSubtree(
      key: ValueKey<String>(row.key),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: AppSpace.chatWidth),
          child: Container(
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(gutter, replayGapBefore(row, previous), gutter, 0),
            child: StreamFadeIn(enabled: fresh != null, index: fresh ?? 0, child: _rowWidget(row)),
          ),
        ),
      ),
    );
  }

  static Future<void> _noRespond(ApprovalRequest request, ApprovalDecision decision) async {}

  Widget _rowWidget(ChatRow row) {
    return switch (row) {
      UserRow(:final item) when dshUiReplyChip(item.text) != null => DshUiReplyChip(label: dshUiReplyChip(item.text)!),
      UserRow(:final item) => UserBubble(
        text: withoutAppNotes(item.text),
        attachments: item.images.isEmpty && item.files.isEmpty
            ? null
            : SentAttachments.echoed(sessionId: replaySessionId, images: item.images, files: item.files),
      ),
      PendingRow() => const SizedBox.shrink(),
      AssistantRow(:final item, :final showActions, :final footnote) => DshUiScope(
        sessionId: replaySessionId,
        messageId: item.id,
        state: DshUiState.expired,
        child: AssistantMessage(
          item: item,
          showActions: showActions,
          footnote: footnote == null ? null : TurnFootnote(trace: footnote),
        ),
      ),
      TurnFootnoteRow(:final trace) => Bleed(
        horizontal: 8,
        child: Align(
          alignment: Alignment.centerLeft,
          child: TurnFootnote(trace: trace),
        ),
      ),
      ToolCallRow(:final item, :final card) => ToolRow(item: item, card: card, onRespond: _noRespond),
      ToolGroupRow(:final tools, :final live) => ToolGroup(tools: tools, live: live, onRespond: _noRespond),
      final TurnProcessRow row => TurnProcess(
        row: row,
        settle: _settling.remove(row.key),
        buildRow: _rowWidget,
        gapBefore: replayGapBefore,
      ),
      NoticeRowData(:final item) => NoticeRow(item: item),
      ChangeCardRow(:final files) => ChangeCard(files: files),
      CommandNoticeRow(:final notice) => CommandRow(notice: notice),
      ArtifactCardRow() || ApprovalRow() || QuestionRow() => const SizedBox.shrink(),
    };
  }
}

double replayGapBefore(ChatRow row, ChatRow? previous) {
  bool isUser(ChatRow? r) => r is UserRow || r is PendingRow;
  bool isProcess(ChatRow? r) => switch (r) {
    ToolCallRow() || ToolGroupRow() || CommandNoticeRow() => true,
    AssistantRow(:final item) => item.text.trim().isEmpty && item.reasoning.trim().isNotEmpty,
    NoticeRowData(:final item) => item.kind != 'error',
    _ => false,
  };
  if (previous == null) return 0;
  if (isUser(row)) return isUser(previous) ? AppSpace.sm : AppSpace.xxl;
  if (isProcess(row) && isProcess(previous)) return 0;
  if (row is ApprovalRow || row is QuestionRow || row is ChangeCardRow || row is ArtifactCardRow) {
    return AppSpace.md;
  }
  if (row is TurnFootnoteRow) return AppSpace.xs;
  return AppSpace.sm;
}

class _FollowPhysics extends ScrollPhysics {
  const _FollowPhysics(this.follows, {super.parent});

  final bool Function() follows;

  @override
  _FollowPhysics applyTo(ScrollPhysics? ancestor) => _FollowPhysics(follows, parent: buildParent(ancestor));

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
    return newPosition.maxScrollExtent;
  }
}
