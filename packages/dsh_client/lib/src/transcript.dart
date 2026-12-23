library;

import 'dart:collection';

import 'goals_api.dart';
import 'json.dart';
import 'models.dart';
import 'todos_fold.dart';

sealed class ChatItem {
  const ChatItem();

  String get key;
}

final class UserChatItem extends ChatItem {
  const UserChatItem({
    required this.seq,
    required this.time,
    required this.text,
    required this.images,
    required this.files,
    this.requestId,
    this.sourceKind = 'user',
  });

  final int seq;
  final DateTime time;
  final String text;
  final List<ImageAttachment> images;
  final List<FileAttachment> files;

  final String? requestId;
  final String sourceKind;

  @override
  String get key => 'u$seq';
}

final class AssistantChatItem extends ChatItem {
  const AssistantChatItem({
    required this.id,
    required this.text,
    required this.reasoning,
    this.seq,
    this.time,
    this.streaming = false,
    this.interrupted = false,
    this.isFinalAnswer = false,
    this.isCommentary = false,
    this.screenLine = false,
    this.usage,
    this.model,
    this.rowKey,
  });

  final String id;

  final String? rowKey;
  final int? seq;
  final DateTime? time;
  final String text;
  final String reasoning;

  final bool streaming;

  final bool interrupted;

  final bool isFinalAnswer;

  final bool isCommentary;

  final bool screenLine;
  final TokenUsage? usage;
  final String? model;

  @override
  String get key => rowKey ?? id;
}

enum ToolStatus {
  streaming,

  running,

  awaitingApproval,
  succeeded,
  failed,

  denied,

  cancelled,
}

final class ToolChatItem extends ChatItem {
  const ToolChatItem({
    required this.callId,
    required this.name,
    required this.arguments,
    required this.status,
    this.seq,
    this.callSeq,
    this.phoneRunId,
    this.resultParts = const [],
    this.failure,
    this.approvalOutcome,
    this.pendingApproval,
    this.meta,
  });

  final String callId;
  final String name;

  final String arguments;
  final ToolStatus status;
  final int? seq;

  final int? callSeq;
  final String? phoneRunId;
  final List<Part> resultParts;
  final ToolFailure? failure;
  final ApprovalOutcome? approvalOutcome;

  final ApprovalRequest? pendingApproval;
  final Object? meta;

  String get resultText => resultParts.whereType<TextPart>().map((p) => p.text).join();

  @override
  String get key => name == 'mcp__phone__task' && seq != null
      ? 'phone-call:$seq:$callId'
      : callSeq == null
      ? 't$callId'
      : 'tool-call:$callSeq:$callId';
}

final class NoticeChatItem extends ChatItem {
  const NoticeChatItem({required this.seq, required this.kind, required this.text, this.failure});

  final int seq;

  final String kind;
  final String text;
  final LlmFailure? failure;

  @override
  String get key => 'n$seq';
}

class ChatTranscript {
  ChatTranscript({this.showSyntheticUserMessages = false});

  final bool showSyntheticUserMessages;

  final SplayTreeMap<int, SessionLogEvent> _log = SplayTreeMap();
  final Map<String, _Draft> _drafts = {};
  final Map<String, ApprovalRequest> _approvals = {};
  final Map<String, UserQuestionRequest> _questions = {};
  Map<String, List<Message>> _inbox = const {'next-turn': [], 'next-step': []};
  List<ChatItem>? _durable;
  List<ChatItem>? _items;
  _DurableFold? _durableFold;
  final List<SessionLogEvent> _durableTail = [];
  bool? _derivedRunning;
  List<TurnTrace>? _traces;
  List<TurnTrace> _previousTraces = const [];
  List<TurnTrace>? _completedTracePrefix;
  int? _traceCursor;
  _TurnTracer? _activeTracer;
  int _logEpoch = 0;
  late final SessionLogView _eventsView = SessionLogView._(this);
  Map<String, ApprovalRequest>? _pendingApprovalsView;
  Map<String, UserQuestionRequest>? _pendingQuestionsView;
  ({List<TodoItem>? todos})? _todos;
  ({GoalProjection? goal})? _goal;
  bool? _runningOverride;

  SessionProjections projections = SessionProjections.empty;
  SessionHeader? header;
  String? _title;
  int cursor = -1;

  bool hasMoreHistory = false;
  DshConnectionState? connectionState;

  String? get title => _title ?? projections.title;

  int? get conversationContinuation => projections.conversationContinuation;
  int? get oldestSeq => _log.isEmpty ? null : _log.firstKey();
  int? get newestSeq => _log.isEmpty ? null : _log.lastKey();

  Map<String, ApprovalRequest> get pendingApprovals =>
      _pendingApprovalsView ??= _approvals.isEmpty ? const {} : Map.unmodifiable(_approvals);
  Map<String, UserQuestionRequest> get pendingQuestions =>
      _pendingQuestionsView ??= _questions.isEmpty ? const {} : Map.unmodifiable(_questions);

  List<QueuedPrompt> get inbox => [
    for (final m in _inbox['next-step'] ?? const <Message>[]) QueuedPrompt(m, steering: true),
    for (final m in _inbox['next-turn'] ?? const <Message>[]) QueuedPrompt(m, steering: false),
  ];

  bool get running {
    if (_runningOverride != null) return _runningOverride!;
    if (_derivedRunning case final cached?) return cached;
    int? lastStart;
    int? lastEnd;
    for (final event in _log.values) {
      if (event is TurnStartedEvent || event is StepStartedEvent) lastStart = event.seq;
      if (event is TurnEndedEvent) lastEnd = event.seq;
    }
    return _derivedRunning = lastStart != null && (lastEnd == null || lastEnd < lastStart);
  }

  Iterable<SessionLogEvent> get events => _eventsView;

  Iterable<SessionLogEvent> eventsFrom(int seq) => _traceEventsAfter(seq - 1);

  List<TurnTrace> get turns => _traces ??= _buildTraces();

  List<TurnTrace> _buildTraces() {
    final prefix = _completedTracePrefix;
    final cursor = _traceCursor;
    final rebuild = prefix == null || cursor == null;
    final folded = _traceTurns(
      rebuild ? _log.values : _traceEventsAfter(cursor),
      reuse: rebuild ? _previousTraces : const [],
      current: rebuild ? null : _activeTracer,
    );
    final traces = rebuild ? folded.traces : [...prefix, ...folded.traces];
    _activeTracer = folded.active;
    _traceCursor = _log.isEmpty ? null : _log.lastKey();
    if (traces.isEmpty) {
      _completedTracePrefix = const [];
    } else if (folded.active == null) {
      _completedTracePrefix = List<TurnTrace>.of(traces, growable: false);
    } else {
      _completedTracePrefix = traces.length > 1
          ? List<TurnTrace>.of(traces.getRange(0, traces.length - 1), growable: false)
          : const [];
    }
    return traces;
  }

  Iterable<SessionLogEvent> _traceEventsAfter(int boundary) sync* {
    var seq = _log.firstKeyAfter(boundary);
    while (seq != null) {
      yield _log[seq]!;
      seq = _log.firstKeyAfter(seq);
    }
  }

  List<TodoItem>? get todos {
    final cached = _todos;
    if (cached != null) return cached.todos;
    final todos = foldTodos(projections, _log.values);
    _todos = (todos: todos);
    return todos;
  }

  GoalProjection? get goal {
    final cached = _goal;
    if (cached != null) return cached.goal;
    final goal = foldGoalProjection(projections, _log.values);
    _goal = (goal: goal);
    return goal;
  }

  void _logChanged({SessionLogEvent? appended}) {
    final affectsItems = appended == null || _DurableFold.folds(appended, showSyntheticUserMessages);
    if (appended == null) {
      _logEpoch++;
      _completedTracePrefix = null;
      _traceCursor = null;
      _activeTracer = null;
      _durableFold = null;
      _durableTail.clear();
      _derivedRunning = null;
    } else {
      if (_durableFold != null && affectsItems) _durableTail.add(appended);
      if (_derivedRunning != null) {
        if (appended is TurnStartedEvent || appended is StepStartedEvent) _derivedRunning = true;
        if (appended is TurnEndedEvent) _derivedRunning = false;
      }
    }
    if (affectsItems) {
      _durable = null;
      _items = null;
    }
    if (_traces case final traces?) _previousTraces = traces;
    _traces = null;
    if (appended == null || appended is TodoWriteEvent || appended is TurnStartedEvent) _todos = null;
    if (appended == null ||
        appended.type == 'goal/change' ||
        (appended.type == 'user/message' && asMap(appended.data['source'])?['kind'] == 'goal')) {
      _goal = null;
    }
  }

  List<ChatItem> get items {
    final durable = _durable ??= _build();
    if (_drafts.isEmpty) return durable;
    if (_items case final cached?) return cached;
    final committedKeys = _durableFold!.messageKeys;
    final List<ChatItem> tail;
    if (_drafts.length == 1) {
      final draft = _drafts.values.single;
      tail = draft.items(useRowKey: !committedKeys.contains(draft.rowKey));
    } else {
      final latest = <String, _Draft>{};
      for (final draft in _drafts.values) {
        if (!committedKeys.contains(draft.rowKey)) {
          latest[draft.rowKey] = draft;
        }
      }
      tail = [
        for (final draft in _drafts.values) ...draft.items(useRowKey: identical(latest[draft.rowKey], draft)),
      ];
    }
    return _items = LiveChatItems._(durable, tail);
  }

  bool apply(DshEvent event) {
    switch (event) {
      case SessionSnapshotEvent():
        if (!event.isResync) _log.clear();
        header = event.header;
        projections = event.projections;
        _inbox = projections.inbox;
        cursor = event.cursor;
        if (!event.isResync) hasMoreHistory = event.hasMore;
        _drafts.clear();
        _runningOverride = null;
        for (final e in event.events) {
          _log[e.seq] = e;
        }
        _recomputeTitle();
        final active = event.activeAttempt;
        if (active != null) {
          final draft = _Draft(active.attemptId, active.turn, active.step, active.startedAfterSeq);
          for (final timed in active.chunks) {
            draft.apply(timed.chunk);
          }
          draft.nextIndex = active.nextIndex;
          _drafts[active.attemptId] = draft;
        }
        _logChanged();
        return true;
      case SessionLogEvent():
        final previousLast = _log.lastKey();
        final appended = previousLast == null || event.seq > previousLast;
        final fresh = event.seq > cursor;
        _log[event.seq] = event;
        if (fresh) cursor = event.seq;
        switch (event) {
          case InboxSplicedEvent() when fresh:
            _spliceInbox(event);
          case TitleChangedEvent():
            _recomputeTitle();
          case TurnStartedEvent():
            _runningOverride = true;
          case TurnEndedEvent():
            _runningOverride = false;
          case AssistantMessageEvent(:final turn, :final step) || AssistantAttemptEvent(:final turn, :final step):
            _drafts.removeWhere((_, d) => d.turn == turn && d.step == step && d.startedAfterSeq < event.seq);
            _items = null;
          default:
            break;
        }
        _logChanged(appended: appended ? event : null);
        return true;
      case AssistantStreamStarted():
        _drafts[event.attemptId] = _Draft(event.attemptId, event.turn, event.step, event.startedAfterSeq);
        _items = null;
        return true;
      case AssistantChunkEvent():
        final draft = _drafts[event.attemptId];
        if (draft == null || event.index < draft.nextIndex) return false;
        draft.apply(event.chunk);
        draft.nextIndex = event.index + 1;
        _items = null;
        return true;
      case AssistantStreamEnded():
        final draft = _drafts[event.attemptId];
        if (draft == null) return false;
        final seq = event.committedSeq;
        if (!event.committed || (seq != null && _log.containsKey(seq))) {
          _drafts.remove(event.attemptId);
        } else {
          draft.streaming = false;
        }
        _items = null;
        return true;
      case ApprovalRequestedEvent(:final request):
        _approvals[request.eventId] = request;
        _pendingApprovalsView = null;
        _durable = null;
        _items = null;
        return true;
      case UserQuestionRequestedEvent(:final request):
        _questions[request.eventId] = request;
        _pendingQuestionsView = null;
        return true;
      case HostRequestCancelledEvent(:final eventId):
        if (_approvals.remove(eventId) != null) {
          _pendingApprovalsView = null;
          _durable = null;
          _items = null;
          return true;
        }
        if (_questions.remove(eventId) != null) {
          _pendingQuestionsView = null;
          _durable = null;
          _items = null;
          return true;
        }
        return false;
      case SessionStatusEvent(:final running):
        _runningOverride = running;
        return true;
      case ConnectionStateEvent(:final state):
        connectionState = state;
        return true;
      default:
        return false;
    }
  }

  void _spliceInbox(InboxSplicedEvent event) {
    final list = [...?_inbox[event.target]];
    final start = event.start.clamp(0, list.length);
    final end = (start + event.removedCount).clamp(start, list.length);
    list.replaceRange(start, end, event.inserted);
    _inbox = {..._inbox, event.target: list};
  }

  void prependHistory(HistoryPage page) {
    for (final e in page.events) {
      _log[e.seq] = e;
    }
    hasMoreHistory = page.hasMore;
    _recomputeTitle();
    _logChanged();
  }

  void _recomputeTitle() {
    _title = null;
    for (final e in _log.values) {
      if (e is TitleChangedEvent) _title = e.title;
    }
  }

  List<ChatItem> _build() {
    var fold = _durableFold;
    if (fold == null) {
      fold = _DurableFold(showSyntheticUserMessages);
      for (final event in _log.values) {
        fold.apply(event);
      }
      _durableFold = fold;
    } else {
      for (final event in _durableTail) {
        fold.apply(event);
      }
    }
    _durableTail.clear();
    return fold.build(_approvals.values);
  }

  static NoticeChatItem? _turnNotice(int seq, TurnEndReason reason) => switch (reason.kind) {
    'completed' => null,
    'aborted' => NoticeChatItem(seq: seq, kind: 'aborted', text: 'Stopped'),
    'error' => NoticeChatItem(
      seq: seq,
      kind: 'error',
      text: reason.error?.message ?? 'The turn failed',
      failure: reason.error,
    ),
    'max-tokens' => NoticeChatItem(seq: seq, kind: 'max-tokens', text: 'Output token limit reached'),
    'blocked' => NoticeChatItem(seq: seq, kind: 'blocked', text: 'Turn blocked'),
    'interrupted' => NoticeChatItem(seq: seq, kind: 'interrupted', text: 'Turn interrupted'),
    _ => null,
  };
}

final class SessionLogView extends IterableBase<SessionLogEvent> {
  SessionLogView._(this._transcript);

  final ChatTranscript _transcript;

  int get epoch => _transcript._logEpoch;

  int? get newestSeq => _transcript.newestSeq;

  Iterable<SessionLogEvent> eventsAfter(int seq) => _transcript._traceEventsAfter(seq);

  Iterable<SessionLogEvent> eventsFrom(int seq) => _transcript.eventsFrom(seq);

  @override
  Iterator<SessionLogEvent> get iterator => _transcript._log.values.iterator;

  @override
  int get length => _transcript._log.length;

  @override
  bool get isEmpty => _transcript._log.isEmpty;

  @override
  bool get isNotEmpty => _transcript._log.isNotEmpty;

  @override
  SessionLogEvent get first {
    final key = _transcript._log.firstKey();
    if (key == null) throw StateError('No element');
    return _transcript._log[key]!;
  }

  @override
  SessionLogEvent get last {
    final key = _transcript._log.lastKey();
    if (key == null) throw StateError('No element');
    return _transcript._log[key]!;
  }
}

final class LiveChatItems extends ListBase<ChatItem> {
  LiveChatItems._(this._durable, this._drafts);

  final List<ChatItem> _durable;
  final List<ChatItem> _drafts;

  int get durableLength => _durable.length;

  bool sharesDurablePrefix(LiveChatItems other) => identical(_durable, other._durable);

  @override
  int get length => _durable.length + _drafts.length;

  @override
  set length(int value) => throw UnsupportedError('read-only');

  @override
  ChatItem operator [](int index) {
    final cut = _durable.length;
    return index < cut ? _durable[index] : _drafts[index - cut];
  }

  @override
  void operator []=(int index, ChatItem value) => throw UnsupportedError('read-only');
}

class _DurableFold {
  _DurableFold(this.showSyntheticUserMessages);

  final bool showSyntheticUserMessages;
  final items = <Object>[];
  final tools = <String, _ToolBuilder>{};
  final callsBySeq = <int, _ToolBuilder>{};
  final splitCallIds = <String>{};
  final approvalCalls = <String, ({String callId, _ToolBuilder? owner})>{};
  final messageKeys = <String>{};
  final unresolved = <_ToolBuilder>{};

  static bool folds(SessionLogEvent event, bool showSyntheticUserMessages) => switch (event) {
    UserMessageEvent() => event.isHumanPrompt || showSyntheticUserMessages,
    AssistantMessageEvent() ||
    ToolCallEvent() ||
    ToolResultEvent(isSurfaceReplacement: false) ||
    ApprovalAskedEvent(callId: _?) ||
    ApprovalDecidedEvent() ||
    TurnEndedEvent() ||
    LlmRetryEvent() => true,
    _ => false,
  };

  _ToolBuilder tool(String callId, String name, String arguments, int seq, {bool start = false}) {
    final previous = tools[callId];
    if (previous != null && !(start && previous.dispatched)) return previous;
    if (previous != null) splitCallIds.add(callId);
    final builder = _ToolBuilder(callId, name, arguments, seq);
    tools[callId] = builder;
    items.add(_ToolPlaceholder(builder));
    unresolved.add(builder);
    return builder;
  }

  _ToolBuilder? approvalOwner(String callId) {
    if (!splitCallIds.contains(callId)) return tools[callId];
    return unresolved.where((builder) => builder.callId == callId).singleOrNull;
  }

  void apply(SessionLogEvent event) {
    switch (event) {
      case UserMessageEvent(:final message):
        if (!event.isHumanPrompt && !showSyntheticUserMessages) break;
        items.add(
          UserChatItem(
            seq: event.seq,
            time: event.time,
            text: message.text,
            images: message.parts.whereType<ImagePart>().map((p) => p.attachment).toList(),
            files: message.parts.whereType<FilePart>().map((p) => p.attachment).toList(),
            requestId: event.requestId,
            sourceKind: message.source.kind,
          ),
        );
      case AssistantMessageEvent(:final message):
        final text = message.text;
        final reasoning = message.reasoning;
        final screenLine = message.id.startsWith('screen:');
        final saidAt = screenLine ? asEpochMs(event.data['saidAtUtc']) : null;
        if (text.trim().isNotEmpty || reasoning.trim().isNotEmpty || event.interrupted) {
          final rowKey = 'm${event.turn}.${event.step}';
          items.add(
            AssistantChatItem(
              id: 'a${event.seq}',
              rowKey: messageKeys.add(rowKey) ? rowKey : null,
              seq: event.seq,
              time: saidAt ?? event.time,
              text: text,
              reasoning: reasoning,
              interrupted: event.interrupted,
              isFinalAnswer: message.isFinalAnswer,
              screenLine: screenLine,
              usage: event.usage,
              model: message.source.model,
            ),
          );
        }
        for (final call in message.toolCalls) {
          tool(call.id, call.name, call.arguments, event.seq, start: true);
        }
      case ToolCallEvent():
        final builder = tool(event.callId, event.name, event.arguments, event.seq, start: true)
          ..dispatched = true
          ..callSeq = event.seq;
        callsBySeq[event.seq] = builder;
        if (event.name == 'mcp__phone__task') {
          builder.phoneRunId = event.phoneRunId;
        }
      case ToolResultEvent(isSurfaceReplacement: false):
        final referenced = callsBySeq[event.callSeq];
        if (referenced != null && referenced.callId != event.callId) break;
        final current = tools[event.callId];
        if (referenced == null && (current?.phoneRunId != null || (event.callSeq != null && current != null))) {
          break;
        }
        final builder = referenced ?? tool(event.callId, 'tool', '', event.seq);
        unresolved.remove(builder);
        builder
          ..result = event
          ..dispatched = true;
      case ApprovalAskedEvent(:final callId?):
        final owner = approvalOwner(callId);
        approvalCalls[event.approvalId] = (callId: callId, owner: owner);
        owner?.approvalAsked = true;
      case ApprovalDecidedEvent():
        final asked = approvalCalls[event.approvalId];
        if (asked != null) {
          final owner = asked.owner ?? (splitCallIds.contains(asked.callId) ? null : tools[asked.callId]);
          owner?.approvalOutcome = event.outcome;
        }
      case TurnEndedEvent(:final reason):
        for (final builder in unresolved) {
          builder.turnEnded = true;
        }
        unresolved.clear();
        final notice = ChatTranscript._turnNotice(event.seq, reason);
        if (notice != null) items.add(notice);
      case LlmRetryEvent():
        items.add(
          NoticeChatItem(
            seq: event.seq,
            kind: 'retry',
            text:
                'Retrying model request (${event.retry}${event.maxRetries == null ? '' : '/${event.maxRetries}'})'
                '${event.failure == null ? '' : ': ${event.failure!.message}'}',
            failure: event.failure,
          ),
        );
      default:
        break;
    }
  }

  List<ChatItem> build(Iterable<ApprovalRequest> approvals) {
    final pendingByOwner = <_ToolBuilder, ApprovalRequest>{};
    for (final request in approvals) {
      final callId = request.callId;
      if (callId == null) continue;
      final owner = approvalOwner(callId);
      if (owner != null) pendingByOwner[owner] = request;
    }
    return [
      for (final item in items)
        if (item is _ToolPlaceholder) item.builder.build(pendingByOwner[item.builder]) else item as ChatItem,
    ];
  }
}

class _ToolPlaceholder {
  const _ToolPlaceholder(this.builder);
  final _ToolBuilder builder;
}

class _ToolBuilder {
  _ToolBuilder(this.callId, this.name, this.arguments, this.seq);

  final String callId;
  final String name;
  final String arguments;
  final int seq;
  String? phoneRunId;
  int? callSeq;
  bool dispatched = false;
  bool approvalAsked = false;
  bool turnEnded = false;
  ApprovalOutcome? approvalOutcome;
  ToolResultEvent? result;

  ToolChatItem? _item;
  ToolResultEvent? _itemResult;

  ToolChatItem build(ApprovalRequest? pending) {
    final result = this.result;
    final ToolStatus status;
    if (result != null) {
      final denied = approvalOutcome != null && approvalOutcome != ApprovalOutcome.allowedOnce;
      status = denied ? ToolStatus.denied : (result.isError ? ToolStatus.failed : ToolStatus.succeeded);
    } else if (pending != null || (approvalAsked && approvalOutcome == null && !turnEnded)) {
      status = ToolStatus.awaitingApproval;
    } else if (turnEnded) {
      status = ToolStatus.cancelled;
    } else {
      status = ToolStatus.running;
    }
    final itemSeq = name == 'mcp__phone__task' ? callSeq ?? seq : seq;
    final built = _item;
    if (built != null &&
        built.status == status &&
        built.phoneRunId == phoneRunId &&
        built.seq == itemSeq &&
        built.callSeq == callSeq &&
        identical(_itemResult, result) &&
        identical(built.meta, result?.meta) &&
        identical(built.pendingApproval, pending) &&
        built.approvalOutcome == approvalOutcome) {
      return built;
    }
    _itemResult = result;
    return _item = ToolChatItem(
      callId: callId,
      name: name,
      arguments: arguments,
      status: status,
      seq: itemSeq,
      callSeq: callSeq,
      phoneRunId: phoneRunId,
      resultParts: result?.message.parts ?? const [],
      failure: result?.failure,
      approvalOutcome: approvalOutcome,
      pendingApproval: pending,
      meta: result?.meta,
    );
  }
}

class _DraftBlock {
  _DraftBlock(this.type);
  String type;
  final StringBuffer text = StringBuffer();
  String? toolId;
  String? toolName;
  Part? finished;
}

class _Draft {
  _Draft(this.attemptId, this.turn, this.step, this.startedAfterSeq);

  final String attemptId;
  final int turn;
  final int step;
  final int startedAfterSeq;
  final SplayTreeMap<int, _DraftBlock> blocks = SplayTreeMap();
  int nextIndex = 0;
  bool streaming = true;

  void apply(StreamChunk chunk) {
    switch (chunk) {
      case BlockStartChunk(:final blockIndex, :final blockType):
        blocks[blockIndex] = _DraftBlock(blockType);
      case TextDeltaChunk(:final blockIndex, :final text):
        (blocks[blockIndex] ??= _DraftBlock('text')).text.write(text);
      case ReasoningDeltaChunk(:final blockIndex, :final text):
        (blocks[blockIndex] ??= _DraftBlock('reasoning')).text.write(text);
      case ToolCallDeltaChunk(:final blockIndex, :final id, :final name, :final argumentsDelta):
        final block = blocks[blockIndex] ??= _DraftBlock('tool-call');
        block
          ..toolId = id
          ..toolName = name ?? block.toolName
          ..text.write(argumentsDelta);
      case BlockEndChunk(:final blockIndex, :final block):
        (blocks[blockIndex] ??= _DraftBlock('unknown')).finished = block;
      case FinishChunk():
        streaming = false;
      default:
        break;
    }
  }

  String get rowKey => 'm$turn.$step';

  List<ChatItem> items({required bool useRowKey}) {
    final text = StringBuffer();
    final reasoning = StringBuffer();
    final tools = <ChatItem>[];
    for (final block in blocks.values) {
      final finished = block.finished;
      switch (finished) {
        case TextPart(text: final t):
          text.write(t);
          continue;
        case ReasoningPart(text: final t):
          reasoning.write(t);
          continue;
        case ToolCallPart():
          tools.add(
            ToolChatItem(
              callId: finished.id,
              name: finished.name,
              arguments: finished.arguments,
              status: ToolStatus.running,
            ),
          );
          continue;
        default:
          break;
      }
      switch (block.type) {
        case 'text':
          text.write(block.text);
        case 'reasoning':
          reasoning.write(block.text);
        case 'tool-call':
          tools.add(
            ToolChatItem(
              callId: block.toolId ?? '$attemptId#${tools.length}',
              name: block.toolName ?? '',
              arguments: block.text.toString(),
              status: ToolStatus.streaming,
            ),
          );
      }
    }
    return [
      if (text.isNotEmpty || reasoning.isNotEmpty)
        AssistantChatItem(
          id: 'd$attemptId',
          rowKey: useRowKey ? rowKey : null,
          text: text.toString(),
          reasoning: reasoning.toString(),
          streaming: streaming,
        ),
      ...tools,
    ];
  }
}

class QueuedPrompt {
  const QueuedPrompt(this.message, {required this.steering});

  final Message message;

  final bool steering;

  String get id => message.id;

  String? get requestId => message.source.requestId;
  String get text => message.text;
}


enum TraceKind {
  model,

  tool,

  approval,

  question,
}

class TraceUsage {
  const TraceUsage({
    this.uncachedInput = 0,
    this.cacheRead = 0,
    this.cacheWrite = 0,
    this.output = 0,
    this.reasoning = 0,
    this.requests = 0,
  });

  static const zero = TraceUsage();

  final int uncachedInput;
  final int cacheRead;
  final int cacheWrite;
  final int output;

  final int reasoning;

  final int requests;

  int get input => uncachedInput + cacheRead + cacheWrite;
  int get total => input + output;
  bool get isEmpty => requests == 0;

  double? get cacheHitRate => input == 0 ? null : cacheRead / input;

  TraceUsage add(TokenUsage? usage) {
    if (usage == null) return this;
    return TraceUsage(
      uncachedInput: uncachedInput + usage.inputTokens,
      cacheRead: cacheRead + (usage.cacheReadTokens ?? 0),
      cacheWrite: cacheWrite + (usage.cacheWriteTokens ?? 0),
      output: output + usage.outputTokens,
      reasoning: reasoning + (usage.reasoningTokens ?? 0),
      requests: requests + 1,
    );
  }

  TraceUsage operator +(TraceUsage other) => TraceUsage(
    uncachedInput: uncachedInput + other.uncachedInput,
    cacheRead: cacheRead + other.cacheRead,
    cacheWrite: cacheWrite + other.cacheWrite,
    output: output + other.output,
    reasoning: reasoning + other.reasoning,
    requests: requests + other.requests,
  );
}

class TraceSpan {
  const TraceSpan({
    required this.kind,
    required this.step,
    required this.seq,
    required this.start,
    this.end,
    this.cutShort = false,
    this.usage,
    this.provider,
    this.model,
    this.firstToken,
    this.lastToken,
    this.retries = 0,
    this.retryFailures = const [],
    this.hasText = false,
    this.hasReasoning = false,
    this.toolCalls = 0,
    this.interrupted = false,
    this.callId,
    this.toolName,
    this.arguments,
    this.dispatched,
    this.failed = false,
    this.outcome,
  });

  final TraceKind kind;

  final int step;

  final int seq;
  final DateTime start;
  final DateTime? end;

  final bool cutShort;

  final TokenUsage? usage;
  final String? provider;
  final String? model;

  final DateTime? firstToken;

  final DateTime? lastToken;
  final int retries;
  final List<String> retryFailures;
  final bool hasText;
  final bool hasReasoning;

  final int toolCalls;

  final bool interrupted;

  final String? callId;
  final String? toolName;

  final String? arguments;

  final DateTime? dispatched;

  final bool failed;

  final ApprovalOutcome? outcome;

  bool get open => end == null;

  bool get waiting => kind == TraceKind.approval || kind == TraceKind.question;
  Duration? get duration => end?.difference(start);

  Duration? get ttft {
    final first = firstToken;
    if (kind != TraceKind.model || first == null) return null;
    final value = first.difference(start);
    return value.isNegative ? null : value;
  }

  Duration? get decoding {
    final first = firstToken;
    final last = end ?? lastToken;
    if (kind != TraceKind.model || first == null || last == null) return null;
    final value = last.difference(first);
    return value.isNegative ? null : value;
  }

  double? get tokensPerSecond {
    final output = usage?.outputTokens;
    final decoding = this.decoding;
    if (output == null || output <= 0 || decoding == null || decoding.inMilliseconds < 200) {
      return null;
    }
    return output / (decoding.inMilliseconds / 1000);
  }
}

class TurnTrace {
  TurnTrace({
    required this.turn,
    required this.startSeq,
    required this.start,
    required this.spans,
    this.endSeq,
    this.end,
    this.endReason,
  });

  final int turn;
  final int startSeq;
  final DateTime start;

  final int? endSeq;
  final DateTime? end;
  final TurnEndReason? endReason;

  final List<TraceSpan> spans;

  bool get running => end == null;
  Duration? get duration => end?.difference(start);

  late final int steps = spans.where((s) => s.kind == TraceKind.model && s.seq >= 0).length;

  late final TraceUsage usage = spans.fold(TraceUsage.zero, (sum, s) => sum.add(s.usage));

  late final Duration? ttft = spans.where((s) => s.kind == TraceKind.model).firstOrNull?.ttft;

  TraceSpan? get current => running ? spans.lastWhereOrNull((s) => s.open) : null;

  late final Duration modelTime = _sum((s) => s.kind == TraceKind.model);
  late final Duration toolTime = _sum((s) => s.kind == TraceKind.tool);
  late final Duration waitTime = _sum((s) => s.waiting);

  Duration _sum(bool Function(TraceSpan) test) =>
      spans.where((s) => test(s) && !s.open).fold(Duration.zero, (sum, s) => sum + s.duration!);

  ({String? provider, String? model}) get lastModel {
    for (final span in spans.reversed) {
      if (span.kind == TraceKind.model && span.model != null) {
        return (provider: span.provider, model: span.model);
      }
    }
    return (provider: null, model: null);
  }
}

extension<T> on List<T> {
  T? lastWhereOrNull(bool Function(T) test) {
    for (var index = length - 1; index >= 0; index--) {
      final value = this[index];
      if (test(value)) return value;
    }
    return null;
  }
}

List<TurnTrace> traceTurns(Iterable<SessionLogEvent> events, {List<TurnTrace> reuse = const []}) =>
    _traceTurns(events, reuse: reuse).traces;

({List<TurnTrace> traces, _TurnTracer? active}) _traceTurns(
  Iterable<SessionLogEvent> events, {
  List<TurnTrace> reuse = const [],
  _TurnTracer? current,
}) {
  final finished = {
    for (final trace in reuse)
      if (!trace.running) trace.startSeq: trace,
  };
  final out = <TurnTrace>[];
  int? skipThrough;
  for (final event in events) {
    if (skipThrough != null) {
      if (event.seq <= skipThrough) continue;
      skipThrough = null;
    }
    if (event is TurnStartedEvent) {
      if (current != null) out.add(current.finish(null, current.lastSeen));
      final known = finished[event.seq];
      if (known != null && known.endSeq != null) {
        out.add(known);
        skipThrough = known.endSeq;
        current = null;
        continue;
      }
      current = _TurnTracer(event.turn, event.seq, event.time);
      continue;
    }
    final tracer = current;
    if (tracer == null) continue;
    if (event is TurnEndedEvent) {
      out.add(tracer.finish(event, event.time));
      current = null;
      continue;
    }
    tracer.apply(event);
  }
  if (current != null) out.add(current.running());
  return (traces: out, active: current);
}

class _OpenTool {
  _OpenTool(this.event) : start = event.time;
  final ToolCallEvent event;
  DateTime start;
  ApprovalOutcome? outcome;
  bool waiting = false;
}

class _OpenApproval {
  _OpenApproval(this.event);
  final ApprovalAskedEvent event;
}

class _TurnTracer {
  _TurnTracer(this.turn, this.startSeq, this.start) : boundary = start, lastSeen = start;

  final int turn;
  final int startSeq;
  final DateTime start;

  DateTime boundary;

  DateTime lastSeen;
  int lastStep = 0;
  final List<TraceSpan> spans = [];
  final Map<int, DateTime> stepStarts = {};
  final Map<int, DateTime> attemptFirstToken = {};
  final Map<int, List<String>> retries = {};
  final Map<String, _OpenTool> tools = {};
  final Map<String, _OpenApproval> approvals = {};

  void apply(SessionLogEvent event) {
    if (event.time.isAfter(lastSeen)) lastSeen = event.time;
    switch (event) {
      case StepStartedEvent(:final step):
        stepStarts[step] = event.time;
        if (step > lastStep) lastStep = step;
      case AssistantAttemptEvent(:final step):
        final first = _streamBounds(event.data['stream']).first;
        if (first != null) {
          final known = attemptFirstToken[step];
          if (known == null || first.isBefore(known)) attemptFirstToken[step] = first;
        }
      case LlmRetryEvent(:final step, :final failure):
        (retries[step] ??= []).add(failure?.message ?? '');
      case AssistantMessageEvent(:final step, :final message):
        if (step > lastStep) lastStep = step;
        final bounds = _streamBounds(event.data['stream']);
        var first = bounds.first;
        final attempt = attemptFirstToken.remove(step);
        if (attempt != null && (first == null || attempt.isBefore(first))) first = attempt;
        final failures = retries.remove(step) ?? const [];
        spans.add(
          TraceSpan(
            kind: TraceKind.model,
            step: step,
            seq: event.seq,
            start: stepStarts.remove(step) ?? boundary,
            end: event.time,
            usage: event.usage,
            provider: message.source.provider,
            model: message.source.model,
            firstToken: first,
            lastToken: bounds.last,
            retries: failures.length,
            retryFailures: List.unmodifiable(failures.where((f) => f.isNotEmpty)),
            hasText: message.parts.any((p) => p is TextPart && p.text.trim().isNotEmpty),
            hasReasoning: message.parts.any((p) => p is ReasoningPart && p.text.trim().isNotEmpty),
            toolCalls: message.parts.whereType<ToolCallPart>().length,
            interrupted: event.interrupted,
          ),
        );
        boundary = event.time;
      case ToolCallEvent(:final callId):
        tools[callId] = _OpenTool(event);
      case ApprovalAskedEvent(:final callId):
        approvals[event.approvalId] = _OpenApproval(event);
        if (callId != null) tools[callId]?.waiting = true;
      case ApprovalDecidedEvent(:final approvalId, :final outcome):
        final asked = approvals.remove(approvalId);
        if (asked == null) break;
        spans.add(_approvalSpan(asked, event.time, outcome: outcome));
        final tool = tools[asked.event.callId];
        if (tool != null) {
          tool
            ..start = event.time
            ..outcome = outcome
            ..waiting = false;
        }
      case ToolResultEvent(:final callId):
        final tool = tools.remove(callId);
        if (tool == null) break;
        approvals.removeWhere((_, asked) {
          if (asked.event.callId != callId) return false;
          spans.add(_approvalSpan(asked, event.time, cutShort: true));
          return true;
        });
        spans.add(_toolSpan(tool, end: event.time, failed: event.isError));
        boundary = event.time;
      case StepEndedEvent() || UserMessageEvent():
        if (event.time.isAfter(boundary)) boundary = event.time;
      default:
        break;
    }
  }

  TraceSpan _approvalSpan(_OpenApproval asked, DateTime? end, {ApprovalOutcome? outcome, bool cutShort = false}) =>
      TraceSpan(
        kind: TraceKind.approval,
        step: tools[asked.event.callId]?.event.step ?? lastStep,
        seq: asked.event.seq,
        start: asked.event.time,
        end: end,
        cutShort: cutShort,
        callId: asked.event.callId,
        toolName: asked.event.toolName,
        arguments: tools[asked.event.callId]?.event.arguments,
        outcome: outcome,
      );

  TraceSpan _toolSpan(_OpenTool tool, {DateTime? end, bool failed = false, bool cutShort = false}) {
    final call = tool.event;
    return TraceSpan(
      kind: call.name == 'ask_user_question' ? TraceKind.question : TraceKind.tool,
      step: call.step,
      seq: call.seq,
      start: tool.start,
      end: end,
      cutShort: cutShort,
      callId: call.callId,
      toolName: call.name,
      arguments: call.arguments,
      dispatched: call.time,
      failed: failed,
      outcome: tool.outcome,
    );
  }

  TurnTrace finish(TurnEndedEvent? event, DateTime time) {
    final all = [
      ...spans,
      for (final asked in approvals.values) _approvalSpan(asked, time, cutShort: true),
      for (final tool in tools.values)
        if (!tool.waiting) _toolSpan(tool, end: time, cutShort: true),
      if (stepStarts.isNotEmpty)
        for (final MapEntry(key: step, value: start) in stepStarts.entries)
          TraceSpan(kind: TraceKind.model, step: step, seq: -1, start: start, end: time, cutShort: true),
    ];
    return TurnTrace(
      turn: turn,
      startSeq: startSeq,
      start: start,
      endSeq: event?.seq,
      end: time,
      endReason: event?.reason ?? const TurnEndReason('interrupted'),
      spans: _ordered(all),
    );
  }

  TurnTrace running() {
    final open = <TraceSpan>[
      for (final asked in approvals.values) _approvalSpan(asked, null),
      for (final tool in tools.values)
        if (!tool.waiting) _toolSpan(tool),
    ];
    if (stepStarts.isNotEmpty) {
      for (final MapEntry(key: step, value: start) in stepStarts.entries) {
        open.add(_inFlight(step, start));
      }
    } else if (open.isEmpty) {
      open.add(_inFlight(lastStep + 1, boundary));
    }
    return TurnTrace(turn: turn, startSeq: startSeq, start: start, spans: _ordered([...spans, ...open]));
  }

  TraceSpan _inFlight(int step, DateTime start) {
    final failures = retries[step] ?? const <String>[];
    return TraceSpan(
      kind: TraceKind.model,
      step: step,
      seq: -1,
      start: start,
      firstToken: attemptFirstToken[step],
      retries: failures.length,
      retryFailures: List.unmodifiable(failures.where((f) => f.isNotEmpty)),
    );
  }

  static List<TraceSpan> _ordered(List<TraceSpan> spans) {
    final sorted = spans
      ..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        if (byStart != 0) return byStart;
        final aSeq = a.seq < 0 ? 1 << 62 : a.seq;
        final bSeq = b.seq < 0 ? 1 << 62 : b.seq;
        return aSeq.compareTo(bSeq);
      });
    return List.unmodifiable(sorted);
  }
}

({DateTime? first, DateTime? last}) _streamBounds(Object? records) {
  int? first;
  int? last;
  void see(int time) {
    if (first == null || time < first!) first = time;
    if (last == null || time > last!) last = time;
  }

  for (final record in asListOrEmpty(records)) {
    final map = asMapOrEmpty(record);
    switch (asString(map['type'])) {
      case 'chunk':
        final type = asString(asMapOrEmpty(map['chunk'])['type']);
        if (type == 'text-delta' || type == 'reasoning-delta' || type == 'tool-call-delta') {
          final time = asInt(map['time']);
          if (time != null) see(time);
        }
      case 'text-chunks' || 'reasoning-chunks' || 'tool-call-chunks':
        final time0 = asInt(map['time0']);
        if (time0 == null) break;
        see(time0);
        var time = time0;
        for (final dt in asListOrEmpty(map['dt'])) {
          time += asInt(dt) ?? 0;
        }
        see(time);
    }
  }
  DateTime? at(int? ms) => ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  return (first: at(first), last: at(last));
}
