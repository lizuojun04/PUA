import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/attachments.dart' show splitUploadedFiles;
import '../../state/chat_state.dart' show CommandNotice, PendingPrompt, SendMode;
import '../../state/settings_state.dart';
import '../common/bleed.dart';
import '../features/feature_format.dart' show formatWhen;
import '../theme/theme.dart';
import 'agent/agent_cards.dart';
import 'agent/agent_images.dart';
import 'chat_list.dart' show ChatRowList, StatusBarTop, replyStampOf;
import 'chat_rows.dart';
import 'widgets/approval_card.dart';
import 'widgets/assistant_message.dart';
import 'widgets/attachments.dart' show HeldPicture, SentAttachments;
import 'widgets/change_card.dart';
import 'widgets/command_row.dart';
import 'widgets/message_stamp.dart';
import 'widgets/notice_row.dart';
import 'widgets/question_card.dart';
import 'widgets/tool_row.dart';
import 'widgets/turn_footnote.dart';
import 'widgets/user_bubble.dart';

class AgentChatList extends ConsumerStatefulWidget {
  const AgentChatList({
    super.key,
    required this.items,
    required this.turns,
    required this.running,
    this.transcript,
    this.approvals = const [],
    this.questions = const [],
    this.pending,
    this.onRespond,
    this.onAllowAlways,
    this.onAllowForSession,
    this.onAnswer,
    this.onDismissQuestion,
    this.onOpenSubagent,
    this.onQuote,
    this.onFork,
    this.onOpenTurn,
    this.toTop,
    this.readOnly = false,
    this.scrollable = true,
    this.topPadding = 0,
    this.bottomPadding = 0,
    this.scrolledUnder,
  });

  final List<ChatItem> items;
  final List<TurnTrace> turns;
  final bool running;

  final AgentTranscript? transcript;
  final List<ApprovalRequest> approvals;
  final List<UserQuestionRequest> questions;
  final PendingPrompt? pending;
  final ApprovalResponder? onRespond;
  final ApprovalAllowAll? onAllowAlways;
  final ApprovalAllowForSession? onAllowForSession;
  final QuestionResponder? onAnswer;
  final Future<void> Function(UserQuestionRequest request)? onDismissQuestion;
  final SubagentOpener? onOpenSubagent;

  final ValueChanged<String>? onQuote;

  final ValueChanged<AssistantChatItem>? onFork;

  final ValueChanged<int>? onOpenTurn;

  final StatusBarTop? toTop;

  final bool readOnly;

  final bool scrollable;

  final double topPadding;

  final double bottomPadding;

  final ValueNotifier<double>? scrolledUnder;

  @override
  ConsumerState<AgentChatList> createState() => _AgentChatListState();
}

class _AgentChatListState extends ConsumerState<AgentChatList> {
  List<ChatRow> _rows = const [];
  ({
    List<ChatItem> items,
    List<ApprovalRequest> approvals,
    List<UserQuestionRequest> questions,
    PendingPrompt? pending,
    bool running,
    bool fold,
    List<CommandNotice> commands,
    List<TurnTrace> turns,
  })?
  _made;

  Future<void> _noRespond(ApprovalRequest _, ApprovalDecision _) async {}

  final _stamp = ValueNotifier<String?>(null);

  void _toggleStamp(String id) => _stamp.value = _stamp.value == id ? null : id;

  @override
  void dispose() {
    _stamp.dispose();
    super.dispose();
  }

  List<CommandNotice> _commands() {
    final transcript = widget.transcript;
    if (transcript == null) return const [];
    return [
      for (final c in transcript.compactions)
        CommandNotice(
          id: 'compact-${c.seq}',
          name: 'compact',
          seq: c.seq,
          done: c.done,
          success: c.ok,
          text:
              c.error ??
              c.summary ??
              (c.preTokens != null && c.postTokens != null
                  ? context.l10n.agentCompactedTokens(c.preTokens!, c.postTokens!)
                  : null),
        ),
      for (final o in transcript.outputs)
        CommandNotice(
          id: 'out-${o.seq}',
          name: o.label.replaceFirst(RegExp(r'^/'), '').isEmpty ? '!' : o.label.replaceFirst(RegExp(r'^/'), ''),
          seq: o.seq,
          done: o.done,
          success: o.success,
          markdown: o.id != null,
          text: o.text,
        ),
    ];
  }

  static List<ChatItem> _shown(List<ChatItem> items, {required bool fluid}) {
    bool empty(AssistantChatItem item) =>
        item.text.trim().isEmpty && item.reasoning.trim().isEmpty && !item.interrupted && !(fluid && item.streaming);
    if (!items.any((item) => item is AssistantChatItem && empty(item))) return items;
    return [
      for (final item in items)
        if (item is! AssistantChatItem || !empty(item)) item,
    ];
  }

  static bool _same<T>(List<T> a, List<T> b, [bool Function(T a, T b)? equal]) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!(equal?.call(a[i], b[i]) ?? identical(a[i], b[i]))) return false;
    }
    return true;
  }

  static bool _sameCommand(CommandNotice a, CommandNotice b) =>
      a.id == b.id &&
      a.name == b.name &&
      a.seq == b.seq &&
      a.done == b.done &&
      a.success == b.success &&
      a.text == b.text;

  static bool _sameTurn(TurnTrace a, TurnTrace b) =>
      identical(a, b) ||
      (a.turn == b.turn &&
          a.startSeq == b.startSeq &&
          a.endSeq == b.endSeq &&
          a.end == b.end &&
          identical(a.endReason, b.endReason) &&
          _same(a.spans, b.spans));

  List<ChatRow> _rowsFor({required bool fold, required bool fluid}) {
    final made = (
      items: _shown(widget.items, fluid: fluid),
      approvals: widget.approvals,
      questions: widget.readOnly ? const <UserQuestionRequest>[] : widget.questions,
      pending: widget.pending,
      running: widget.running,
      fold: fold,
      commands: _commands(),
      turns: widget.turns,
    );
    final last = _made;
    if (last != null &&
        _same(last.items, made.items) &&
        _same(last.approvals, made.approvals) &&
        _same(last.questions, made.questions) &&
        identical(last.pending, made.pending) &&
        last.running == made.running &&
        last.fold == made.fold &&
        _same(last.commands, made.commands, _sameCommand) &&
        _same(last.turns, made.turns, _sameTurn)) {
      return _rows;
    }
    _made = made;
    return _rows = deriveRows(
      items: made.items,
      approvals: made.approvals,
      questions: made.questions,
      pending: [?made.pending],
      running: made.running,
      commands: made.commands,
      turns: made.turns,
      foldTurns: fold,
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rowsFor(
      fold: ref.watch(settingsProvider.select((s) => s.foldCompletedTurns)),
      fluid: AppMotion.fluid(context),
    );
    if (!widget.scrollable) {
      return Padding(
        padding: EdgeInsets.only(top: widget.topPadding, bottom: widget.bottomPadding),
        child: ChatRowList(rows: rows, buildRow: _row, turns: widget.turns, scrollable: false),
      );
    }
    return ChatRowList(
      rows: rows,
      buildRow: _row,
      turns: widget.turns,
      waiting: widget.readOnly ? 0 : widget.approvals.length + widget.questions.length,
      topInset: widget.topPadding,
      bottomInset: widget.bottomPadding,
      scrolledUnder: widget.scrolledUnder,
      toTop: widget.toTop,
    );
  }

  Future<ToolChatItem> _loadDetail(String instance, String callId) =>
      ref.read(agentChatProvider.notifier).loadToolDetail(instance, callId);

  Widget? _sentAttachments(String key, List<String> files) {
    final images = widget.transcript?.imagesOf(key) ?? const [];
    if (images.isEmpty && files.isEmpty) return null;
    final session = ref.read(agentChatProvider).conversationKey ?? '';
    return SentAttachments.held(
      files: [for (final path in files) FileAttachment(name: path.split(RegExp(r'[\\/]')).last)],
      <HeldPicture>[
        for (final image in images)
          (
            tag: 'agent-img-$session-${image.id}',
            name: image.name,
            width: image.width,
            height: image.height,
            watch: (ref) => ref.watch(agentImageProvider((session, image.id))),
            read: (container) => container.read(agentImageProvider((session, image.id)).future),
          ),
      ],
    );
  }

  Widget _withImages(Widget child, String key) {
    final images = widget.transcript?.imagesOf(key) ?? const [];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        child,
        if (images.isNotEmpty) ...[const SizedBox(height: 8), AgentImageStrip(images: images)],
      ],
    );
  }

  Widget _reply(AssistantChatItem item, {required bool showActions, TurnTrace? footnote}) {
    final stamp = replyStampOf(item);
    return AssistantMessage(
      item: item.streaming && item.text.trim().isEmpty && item.reasoning.trim().isEmpty
          ? AssistantChatItem(id: item.id, rowKey: item.rowKey, text: '', reasoning: '')
          : item,
      showActions: showActions,
      onQuote: widget.readOnly ? null : widget.onQuote,
      onBranch:
          widget.readOnly ||
              widget.onFork == null ||
              !showActions ||
              (footnote != null && !(footnote.endReason?.isCompleted ?? false)) ||
              item.streaming ||
              item.interrupted ||
              item.isCommentary ||
              item.text.trim().isEmpty
          ? null
          : () => widget.onFork!(item),
      footnote: footnote == null
          ? null
          : TurnFootnote(
              trace: footnote,
              onTap: widget.onOpenTurn == null ? null : () => widget.onOpenTurn!(footnote.turn),
            ),
      onTap: stamp == null ? null : () => _toggleStamp(item.key),
      stamp: stamp == null ? null : MessageStampLine(id: item.key, open: _stamp, label: stamp),
    );
  }

  Widget _sent(UserChatItem item, String key) {
    final (:text, :files) = splitUploadedFiles(item.text);
    return UserBubble(
      text: text,
      attachments: _sentAttachments('u${item.seq}', files),
      onQuote: widget.readOnly ? null : widget.onQuote,
      onTap: () => _toggleStamp(key),
      stamp: MessageStampLine(id: key, open: _stamp, label: () => formatWhen(item.time), end: true),
    );
  }

  Widget _row(ChatRow row) {
    final respond = widget.readOnly ? _noRespond : (widget.onRespond ?? _noRespond);
    return switch (row) {
      UserRow(:final item, :final key) => _sent(item, key),
      PendingRow(:final prompt) => UserBubble(
        text: prompt.text,
        attachments: prompt.attachments.isEmpty ? null : SentAttachments.pending(prompt.attachments),
        pendingLabel: switch (prompt.mode) {
          SendMode.steer => context.l10n.agentSendSteer,
          SendMode.queue => context.l10n.agentQueued,
          _ => context.l10n.chatSending,
        },
      ),
      AssistantRow(:final item, :final showActions, :final footnote) => _withImages(
        _reply(item, showActions: showActions, footnote: footnote),
        item.rowKey ?? item.id,
      ),
      TurnFootnoteRow(:final trace) => Bleed(
        horizontal: 8,
        child: Align(
          alignment: Alignment.centerLeft,
          child: TurnFootnote(
            trace: trace,
            onTap: widget.onOpenTurn == null ? null : () => widget.onOpenTurn!(trace.turn),
          ),
        ),
      ),
      ToolCallRow(:final item, :final card) => _withImages(
        ToolRow(
          item: item,
          loadDetail: _loadDetail,
          card: card,
          onRespond: respond,
          onAllowAlways: widget.readOnly || !(item.pendingApproval?.offersAllowAlways ?? false)
              ? null
              : widget.onAllowAlways,
          onAllowForSession: widget.readOnly ? null : widget.onAllowForSession,
          onOpenSubagent: widget.onOpenSubagent,
        ),
        item.key,
      ),
      ToolGroupRow(:final tools, :final live) => ToolGroup(
        tools: tools,
        loadDetail: _loadDetail,
        live: live,
        onRespond: respond,
        onAllowAlways: widget.readOnly ? null : widget.onAllowAlways,
        onAllowForSession: widget.readOnly ? null : widget.onAllowForSession,
        onOpenSubagent: widget.onOpenSubagent,
      ),
      TurnProcessRow() => const SizedBox.shrink(),
      NoticeRowData(:final item) => NoticeRow(item: item),
      ChangeCardRow(:final files) => ChangeCard(files: files),
      ArtifactCardRow() => const SizedBox.shrink(),
      CommandNoticeRow(:final notice) => CommandRow(notice: notice),
      ApprovalRow(:final request) => ApprovalCard(
        request: request,
        onRespond: respond,
        onAllowAlways: widget.readOnly || !request.offersAllowAlways ? null : widget.onAllowAlways,
        onAllowForSession: widget.readOnly ? null : widget.onAllowForSession,
      ),
      QuestionRow(:final request) => agentQuestionCard(
        request: request,
        onAnswer: widget.onAnswer ?? (_, _) async {},
        onDismiss: widget.onDismissQuestion ?? (_) async {},
      ),
    };
  }
}
