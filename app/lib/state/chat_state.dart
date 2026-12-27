import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:clock/clock.dart' show clock;
import 'package:crypto/crypto.dart' show sha256;
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show RemoteHostSession, RemoteRpcException, RemoteTunnelCarrier;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../companion/companion_state.dart';
import '../diagnostics/app_error_log.dart';
import '../l10n/l10n.dart';
import '../usage/usage_stats.dart';
import 'attachments.dart';
import 'chat_error_text.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'models_state.dart';
import 'notify_state.dart' show appForegroundProvider, callChatProvider, chatAlertsProvider;
import 'run_pulse.dart';
import 'sessions_state.dart';
import 'session_detail_state.dart';
import 'talk_days_state.dart';

part 'chat_compaction.dart';

enum SendMode {
  now,

  steer,

  queue,

  interrupt,
}

enum InboxSlot {
  nextStep,

  nextTurn,
}

const engineNoteSources = {
  'user-approval',
  'plan-mode',
  'working-directory',
  'cordis-host-runner',
  'subagent-settled',
  'agent-message',
  'team-message',
  'goal',
  'schedule',
  'user-question-reply',
  'tool-goal',
  'ptc-mode',
};

class PendingPrompt {
  const PendingPrompt({
    required this.requestId,
    required this.text,
    required this.time,
    this.mode = SendMode.now,
    this.attachments = const [],
    this.inboxId,
    this.slot,
    this.resendable = true,
    this.sourceKind = 'user',
    this.sourceForm,
    this.failureSeq,
  });

  final String requestId;
  final String text;
  final DateTime time;
  final SendMode mode;

  final List<DraftAttachment> attachments;

  final String? inboxId;

  final InboxSlot? slot;

  final bool resendable;

  final String sourceKind;
  final String? sourceForm;

  final int? failureSeq;
  bool get failed => failureSeq != null;

  bool get isBackgroundTask => sourceKind == 'tool-jobs';

  bool get isEngineNote => engineNoteSources.contains(sourceKind);

  bool get isAutomatic => isBackgroundTask || isEngineNote;

  bool get queued => slot == InboxSlot.nextTurn || (slot == null && mode == SendMode.queue);

  PendingPrompt withMode(SendMode mode) => PendingPrompt(
    requestId: requestId,
    text: text,
    time: time,
    mode: mode,
    attachments: attachments,
    inboxId: inboxId,
    slot: slot,
    resendable: resendable,
    sourceKind: sourceKind,
    sourceForm: sourceForm,
    failureSeq: failureSeq,
  );

  PendingPrompt withRequestId(String requestId) => PendingPrompt(
    requestId: requestId,
    text: text,
    time: time,
    mode: mode,
    attachments: attachments,
    inboxId: inboxId,
    slot: slot,
    resendable: resendable,
    sourceKind: sourceKind,
    sourceForm: sourceForm,
    failureSeq: failureSeq,
  );

  PendingPrompt failedAt(int seq, {String? editedText}) => PendingPrompt(
    requestId: requestId,
    text: editedText ?? text,
    time: time,
    mode: mode,
    attachments: attachments,
    resendable: resendable,
    sourceKind: sourceKind,
    sourceForm: sourceForm,
    failureSeq: seq,
  );

  @override
  bool operator ==(Object other) =>
      other is PendingPrompt &&
      other.requestId == requestId &&
      other.text == text &&
      other.time == time &&
      other.mode == mode &&
      _sameAttachments(other.attachments, attachments) &&
      other.inboxId == inboxId &&
      other.slot == slot &&
      other.resendable == resendable &&
      other.sourceKind == sourceKind &&
      other.sourceForm == sourceForm &&
      other.failureSeq == failureSeq;

  @override
  int get hashCode =>
      Object.hash(requestId, text, time, mode, inboxId, slot, resendable, sourceKind, sourceForm, failureSeq);

  static bool _sameAttachments(List<DraftAttachment> a, List<DraftAttachment> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  PendingPrompt placed(String? inboxId, InboxSlot? slot, {MessageSource? source}) => PendingPrompt(
    requestId: requestId,
    text: text,
    time: time,
    mode: mode,
    attachments: attachments,
    inboxId: inboxId,
    slot: slot,
    resendable: resendable,
    sourceKind: source?.kind ?? sourceKind,
    sourceForm: source == null
        ? sourceForm
        : switch (source.raw['form']) {
            final String form => form,
            _ => null,
          },
  );
}

class CommandNotice {
  const CommandNotice({
    required this.id,
    required this.name,
    this.args,
    this.seq,
    this.done = false,
    this.success = true,
    this.markdown = false,
    this.text,
  });

  final String id;

  final String name;

  final String? args;

  final int? seq;
  final bool done;
  final bool success;
  final bool markdown;

  final String? text;

  String get key => 'cmd$id';

  String get line {
    final rest = args?.trim() ?? '';
    return rest.isEmpty ? '/$name' : '/$name $rest';
  }

  CommandNotice copyWith({String? name, String? args, int? seq, bool? done, bool? success, String? text}) =>
      CommandNotice(
        id: id,
        name: name ?? this.name,
        args: args ?? this.args,
        seq: seq ?? this.seq,
        done: done ?? this.done,
        success: success ?? this.success,
        text: text ?? this.text,
      );
}

class ChatState {
  const ChatState({
    this.items = const [],
    this.running = false,
    this.streamLost = false,
    this.syncing = false,
    this.resyncing = false,
    this.stopping = false,
    this.title,
    this.approvals = const [],
    this.questions = const [],
    this.hasMoreHistory = false,
    this.loading = true,
    this.loadingOlder = false,
    this.error,
    this.errorDetail,
    this.syncError,
    this.defaultModelSaveFailed = false,
    this.notice,
    this.connection,
    this.model,
    this.pending = const [],
    this.autoApprove = false,
    this.autoAnswered = const {},
    this.commands = const [],
    this.turns = const [],
    this.todos,
    this.goal,
    this.conversationContinuation,
    this.clockSkew = Duration.zero,
  });

  final List<ChatItem> items;
  final bool running;

  final bool streamLost;

  final bool syncing;
  final bool resyncing;
  bool get controlReady => !syncing && !streamLost;

  final bool stopping;
  final String? title;
  final List<ApprovalRequest> approvals;
  final List<UserQuestionRequest> questions;
  final bool hasMoreHistory;
  final bool loading;
  final bool loadingOlder;
  final String? error;

  final String? errorDetail;

  final String? syncError;

  final bool defaultModelSaveFailed;

  final String? notice;
  final DshConnectionState? connection;

  final ModelSelection? model;

  final List<PendingPrompt> pending;

  final bool autoApprove;

  final Set<String> autoAnswered;

  final List<CommandNotice> commands;

  final List<TurnTrace> turns;

  final List<TodoItem>? todos;

  final GoalProjection? goal;

  final int? conversationContinuation;

  final Duration clockSkew;

  TurnTrace? get runningTurn {
    final last = turns.isEmpty ? null : turns.last;
    return running && last != null && last.running ? last : null;
  }

  ApprovalRequest? get openApproval => approvals.where((a) => !autoAnswered.contains(a.eventId)).firstOrNull;

  UserQuestionRequest? get singleQuestion => switch (questions) {
    [final request] when request.questions.length == 1 => request,
    _ => null,
  };

  ChatState copyWith({
    bool? streamLost,
    bool? syncing,
    bool? resyncing,
    bool? stopping,
    bool? loading,
    bool? loadingOlder,
    String? error,
    String? errorDetail,
    bool clearError = false,
    String? syncError,
    bool clearSyncError = false,
    bool? defaultModelSaveFailed,
    String? notice,
    bool clearNotice = false,
    ModelSelection? model,
    List<PendingPrompt>? pending,
    bool? autoApprove,
    Set<String>? autoAnswered,
    List<CommandNotice>? commands,
    int? conversationContinuation,
    bool clearConversationContinuation = false,
  }) => ChatState(
    items: items,
    running: running,
    streamLost: streamLost ?? this.streamLost,
    syncing: syncing ?? this.syncing,
    resyncing: resyncing ?? this.resyncing,
    stopping: stopping ?? this.stopping,
    title: title,
    approvals: approvals,
    questions: questions,
    hasMoreHistory: hasMoreHistory,
    loading: loading ?? this.loading,
    loadingOlder: loadingOlder ?? this.loadingOlder,
    error: clearError ? null : (error ?? this.error),
    errorDetail: clearError ? null : (error != null ? errorDetail : this.errorDetail),
    syncError: clearSyncError ? null : (syncError ?? this.syncError),
    defaultModelSaveFailed: defaultModelSaveFailed ?? this.defaultModelSaveFailed,
    notice: clearNotice ? null : (notice ?? this.notice),
    connection: connection,
    model: model ?? this.model,
    pending: pending ?? this.pending,
    autoApprove: autoApprove ?? this.autoApprove,
    autoAnswered: autoAnswered ?? this.autoAnswered,
    commands: commands ?? this.commands,
    turns: turns,
    todos: todos,
    goal: goal,
    conversationContinuation: clearConversationContinuation
        ? null
        : (conversationContinuation ?? this.conversationContinuation),
    clockSkew: clockSkew,
  );
}

class ChatController extends Notifier<ChatState> {
  final _interactions = <Object, bool Function()>{};

  void Function() beginInteraction(bool Function() allowed) {
    final token = Object();
    _interactions[token] = allowed;
    _activateInteraction();
    return () => _interactions.remove(token);
  }

  void _activateInteraction() {
    final client = _client;
    final epoch = _followEpoch;
    if (client == null || epoch == null || !_synchronized || !_activationAllowed) return;
    final listener = _listenOwner;
    unawaited(
      client.activateSessionForInteraction(
        sessionId,
        epoch: epoch,
        allowed: () =>
            ref.mounted && identical(listener, _listenOwner) && identical(client, _client) && _activationAllowed,
      ),
    );
  }

  bool get _activationAllowed => _interactions.values.any((allowed) => allowed());

  ChatController(this.sessionId);

  final String sessionId;
  final ChatTranscript _transcript = ChatTranscript();
  Map<String, ApprovalRequest>? _approvalsMap;
  List<ApprovalRequest> _approvalsList = const [];
  Map<String, UserQuestionRequest>? _questionsMap;
  List<UserQuestionRequest> _questionsList = const [];
  int? _usageTurn;
  String? _usageAttempt;
  void Function(UsageOutcome, {UsageOperation? actual})? _usageTurnEnd;
  void Function(UsageOutcome, {UsageOperation? actual})? _usageFirstText;
  StreamSubscription<DshEvent>? _sub;
  StreamSubscription<DshConnectionState>? _states;
  Timer? _flush;
  Timer? _stopTimeout;
  _ChatOperation? _stoppingOperation;
  bool _dirty = false;
  ModelSelection? _model;
  Object? _modelChange;
  bool _defaultModelSaveFailed = false;
  int? _conversationContinuation;
  Object? _historyRead;
  List<PendingPrompt> _pending = const [];

  final _inboxSeen = <String, DateTime>{};

  final _withdrawn = <String>{};

  final _claimedAt = <String, int>{};
  final _retryingFailed = <String>{};

  final _delivering = <String>{};

  final _moving = <String, _ChatOperation>{};
  var _stopAttempt = 0;
  Object _listenOwner = Object();
  Object _syncScope = Object();
  SessionFollowEpoch? _followEpoch;
  MuxGeneration? _snapshotGeneration;
  SessionSnapshotEvent? _followSnapshot;
  bool _synchronized = false;
  bool _watchEnded = false;
  Completer<bool> _syncReady = Completer<bool>();
  Future<bool>? _resyncFuture;
  Object? _resyncOwner;
  bool _autoApprove = false;
  Set<String> _autoAnswered = const {};
  HostRef? _approvalHost;
  Object _approvalScope = Object();
  final _commands = CommandLog();
  _RemoteCompaction? _compaction;
  var _localCommands = 0;

  ({String content, String requestId})? _unsettled;

  Duration? _skew;
  bool _sameClock = false;

  DshClient? get _client => ref.read(activeConnectionProvider).value?.client;

  bool get _canControl =>
      _synchronized && (_followEpoch?.isCurrent ?? true) && identical(_snapshotGeneration, _client?.mux.generation);

  bool _currentOperation(_ChatOperation operation) =>
      operation.ref.mounted &&
      identical(_client, operation.client) &&
      identical(operation.generation, operation.client.mux.generation) &&
      identical(operation.syncScope, _syncScope) &&
      _canControl &&
      (operation.stopAttempt == null || operation.stopAttempt == _stopAttempt);

  void _requireCurrent(_ChatOperation operation) {
    if (!_currentOperation(operation)) throw const _ObsoleteChatOperation();
  }

  bool _isMoving(String requestId) {
    final operation = _moving[requestId];
    return operation != null && _currentOperation(operation);
  }

  void _finishMoving(_ChatOperation operation, String requestId) {
    if (identical(_moving[requestId], operation)) _moving.remove(requestId);
  }

  SessionSnapshotEvent? get followSnapshot => _canControl ? _followSnapshot : null;

  Iterable<SessionLogEvent> get eventsAfterFollowSnapshot {
    final snapshot = followSnapshot;
    if (snapshot == null) return const [];
    return _transcript.eventsFrom(snapshot.cursor + 1).takeWhile((event) => event.seq <= _transcript.cursor);
  }

  Iterable<SessionLogEvent> get events => _transcript.events;
  SessionHeader? get header => _transcript.header;

  SessionProjections get projections => _transcript.projections;

  @override
  ChatState build() {
    final host = ref.watch(activeHostProvider);
    if (_approvalHost != host) {
      _retireHostRequests();
      _approvalHost = host;
      _defaultModelSaveFailed = false;
      _approvalScope = Object();
      _autoApprove = false;
      _autoAnswered = const {};
    }
    _modelChange = null;
    _conversationContinuation = null;
    _historyRead = null;
    _moving.clear();
    _delivering.clear();
    _synchronized = false;
    _syncScope = Object();
    _resyncFuture = null;
    _resyncOwner = null;
    final link = ref.keepAlive();
    Timer? release;
    void releaseLater() {
      release?.cancel();
      release = Timer(const Duration(seconds: 60), () {
        if (_transcript.running || _pending.isNotEmpty || _autoApprove) {
          releaseLater();
        } else {
          link.close();
        }
      });
    }

    ref.onCancel(releaseLater);
    ref.onResume(() => release?.cancel());
    final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
    ref.onDispose(() {
      _modelChange = null;
      _listenOwner = Object();
      _finishUsageTurn(UsageOutcome.unknown);
      _followEpoch?.retire();
      if (!_syncReady.isCompleted) _syncReady.complete(false);
      release?.cancel();
      _flush?.cancel();
      _flush = null;
      _stopTimeout?.cancel();
      _awayTimer?.cancel();
      unawaited(_sub?.cancel());
      unawaited(_states?.cancel());
    });
    _compaction = null;
    _commands.removeWhere((_, command) => command is CompactNotice);
    if (client == null) return _retained(loading: false);
    if (client.carrier case final RemoteTunnelCarrier carrier) {
      _compaction = _RemoteCompaction(ref, carrier, sessionId, (notice) {
        _commands[notice.id] = notice;
        state = state.copyWith(commands: _commandList());
      });
    }
    final continuation = sessionPanelsProvider(sessionId).select((panels) => panels.conversationContinuation);
    final continuationOwner = ref;
    ref.listen(continuation, (_, ending) {
      if (!continuationOwner.mounted || !identical(client, _client)) return;
      _conversationContinuation = ending;
      state = state.copyWith(
        conversationContinuation: _canControl ? ending : null,
        clearConversationContinuation: !_canControl || ending == null,
      );
    });
    _conversationContinuation = ref.read(continuation);
    _sameClock = ref.read(activeConnectionProvider).value!.isLocal;
    if (_sameClock) {
      _quiet = false;
    } else {
      final host = ref.read(activeHostProvider);
      bool liveNeeded() {
        if (ref.read(appForegroundProvider)) return true;
        final call = ref.read(callChatProvider);
        return call != null && call.host == host && call.sessionId == sessionId;
      }

      _onScreen(liveNeeded(), building: true);
      ref.listen(appForegroundProvider, (_, _) => _onScreen(liveNeeded()));
      ref.listen(callChatProvider, (_, _) => _onScreen(liveNeeded()));
    }
    final pulse = ref.watch(runPulseProvider(sessionId));
    _listen(client, pulse, building: true);
    final buildOwner = ref;
    _states = client.mux.states.listen((connection) {
      if (!buildOwner.mounted || !identical(client, _client)) return;
      if (connection != DshConnectionState.connected) {
        _markSyncing();
        _compaction?.disconnected();
      }
      final stopping = _stoppingOperation;
      if (stopping != null && !_currentOperation(stopping)) _endStopping();
      if (connection == DshConnectionState.connected && _watchEnded) {
        _listen(client, pulse);
      }
    });
    return _retained(loading: _transcript.items.isEmpty);
  }

  static const quietAfter = Duration(seconds: 30);
  Timer? _awayTimer;
  bool _awayLong = false;

  bool _quiet = false;

  void _onScreen(bool onScreen, {bool building = false}) {
    _awayTimer?.cancel();
    _awayLong = false;
    if (!onScreen) {
      _awayTimer = Timer(quietAfter, () {
        _awayLong = true;
        _quietIfRunning();
      });
    } else if (_quiet) {
      _quiet = false;
      if (!building) _relisten();
    }
  }

  void _quietIfRunning() {
    if (!_awayLong || _quiet || !ref.mounted || !_transcript.running) return;
    _quiet = true;
    _relisten();
  }

  void _relisten() {
    final client = _client;
    if (client != null) _listen(client, ref.read(runPulseProvider(sessionId)));
  }

  ChatState _retained({required bool loading}) => ChatState(
    items: _transcript.items,
    title: _transcript.title,
    turns: _transcript.turns,
    todos: _transcript.todos,
    goal: _transcript.goal,
    conversationContinuation: null,
    hasMoreHistory: _transcript.hasMoreHistory,
    loading: loading,
    syncing: true,
    commands: _commandList(),
    model: _model,
    defaultModelSaveFailed: _defaultModelSaveFailed,
    pending: _placePending(),
    autoApprove: _autoApprove,
    autoAnswered: _autoAnswered,
    clockSkew: _skew ?? Duration.zero,
  );

  void _markSyncing({SessionFollowEpoch? epoch, bool building = false}) {
    _finishUsageTurn(UsageOutcome.unknown);
    _followEpoch?.retire();
    _followEpoch = epoch;
    _syncScope = Object();
    _historyRead = null;
    _synchronized = false;
    if (_syncReady.isCompleted) _syncReady = Completer<bool>();
    _stopTimeout?.cancel();
    _stoppingOperation = null;
    if (!building) {
      state = state.copyWith(
        syncing: true,
        stopping: false,
        loadingOlder: false,
        clearSyncError: epoch != null,
        clearConversationContinuation: true,
      );
    }
  }

  Future<bool> waitForSync({bool Function()? isCurrent}) async {
    if (isCurrent?.call() == false) return false;
    if (_canControl) return true;
    final owner = ref;
    final client = _client;
    final listener = _listenOwner;
    if (client == null) return false;
    final ready = await _syncReady.future.timeout(const Duration(seconds: 10), onTimeout: () => false);
    if (!owner.mounted ||
        !identical(client, _client) ||
        !identical(listener, _listenOwner) ||
        isCurrent?.call() == false) {
      return false;
    }
    if (ready && _canControl) return true;
    state = state.copyWith(notice: appL10n.stateChatSyncRequired);
    return false;
  }

  Future<bool> resync() {
    if (_resyncFuture case final existing?) return existing;
    final client = _client;
    if (client == null) return Future.value(false);
    final owner = ref;
    final attempt = _resyncOwner = Object();
    state = state.copyWith(resyncing: true);
    _listen(client, ref.read(runPulseProvider(sessionId)));
    final listener = _listenOwner;
    if (client.mux.state != DshConnectionState.connected) client.mux.reconnect();
    final ready = _syncReady.future;
    return _resyncFuture = (() async {
      try {
        return await ready.timeout(
              const Duration(seconds: 10),
              onTimeout: () {
                if (owner.mounted && identical(client, _client) && identical(listener, _listenOwner)) {
                  _listenOwner = Object();
                  _watchEnded = true;
                  _markSyncing();
                  if (!_syncReady.isCompleted) _syncReady.complete(false);
                  unawaited(_sub?.cancel());
                  state = state.copyWith(streamLost: true, loading: false);
                }
                return false;
              },
            ) &&
            owner.mounted &&
            identical(client, _client) &&
            _canControl;
      } finally {
        if (identical(_resyncOwner, attempt)) {
          _resyncOwner = null;
          _resyncFuture = null;
          if (owner.mounted && identical(client, _client)) state = state.copyWith(resyncing: false);
        }
      }
    })();
  }

  void _retireHostRequests() {
    for (final id in [..._transcript.pendingApprovals.keys, ..._transcript.pendingQuestions.keys]) {
      _transcript.apply(HostRequestCancelledEvent(id));
    }
  }

  void _listen(DshClient client, RunPulse pulse, {bool building = false}) {
    final owner = ref;
    final listener = _listenOwner = Object();
    _watchEnded = false;
    bool current() => owner.mounted && identical(listener, _listenOwner) && identical(client, _client);
    if (!_syncReady.isCompleted) _syncReady.complete(false);
    _syncReady = Completer<bool>();
    _markSyncing(building: building);
    unawaited(_sub?.cancel());
    _retireHostRequests();
    _sub = client
        .watch(
          sessionId,
          options: WatchOptions(
            assistantStream: !_quiet,
            includeSyncEvents: true,
            activate: true,
            activationAllowed: () {
              if (!current()) return false;
              return _activationAllowed;
            },
          ),
        )
        .listen(
          (event) {
            if (!current()) return;
            if (event is SessionErrorEvent) {
              appErrorLog.record(AppErrorSource.session, event.message, StackTrace.empty);
            }
            if (event is SessionSyncEvent) {
              _markSyncing(epoch: event.epoch);
              return;
            }
            if (event is ConnectionStateEvent && event.state != DshConnectionState.connected) {
              _markSyncing();
            }
            if (event is SessionSnapshotEvent) {
              if (!identical(event.followEpoch, _followEpoch) || !(event.followEpoch?.isCurrent ?? true)) return;
              if (event.followEpoch case final epoch?) {
                final generation = client.mux.generation;
                if (generation == null || !identical(epoch.generation, generation)) return;
              }
            }
            _trackClock(event);
            pulse.observe(event, skew: _sameClock ? Duration.zero : _skew);
            _trackModel(event);
            _trackCommands(event);
            _observeUsageTurn(event);
            _countTokens(event);
            final reconcile =
                (event is InboxSplicedEvent && event.seq > _transcript.cursor) ||
                (event is SessionSnapshotEvent && event.isResync);
            final before = reconcile ? _inboxIds() : const <String>{};
            if (event is SessionSnapshotEvent) _trackSnapshotClaims(event.events);
            final changed = _transcript.apply(event);
            if (_awayLong && !_quiet && _transcript.running) scheduleMicrotask(_quietIfRunning);
            if (reconcile) {
              final removed = before.difference(_inboxIds());
              if (event is InboxSplicedEvent && !event.canceled) {
                for (final prompt in _pending) {
                  if (removed.contains(prompt.requestId)) _claimedAt[prompt.requestId] = event.seq;
                }
              } else if (event is! SessionSnapshotEvent) {
                _withdrawn.addAll(removed);
              }
              final inbox = {for (final q in _transcript.inbox) ?q.requestId: q};
              _claimedAt.removeWhere((id, _) => inbox.containsKey(id));
              _withdrawn.removeAll(inbox.keys);
              final restored = event is InboxSplicedEvent
                  ? {for (final message in event.inserted) ?message.source.requestId}
                  : inbox.keys.toSet();
              _pending = List.unmodifiable([
                for (final prompt in _pending)
                  if (prompt.failed && restored.contains(prompt.requestId))
                    prompt.placed(null, null)
                  else
                    prompt,
              ]);
            }
            final endings = switch (event) {
              final TurnEndedEvent end => [end],
              SessionSnapshotEvent(:final events) =>
                events.whereType<TurnEndedEvent>().toList()..sort((a, b) => a.seq.compareTo(b.seq)),
              _ => <TurnEndedEvent>[],
            };
            for (final end in endings) {
              _settleClaims(end);
            }
            if (event is UserMessageEvent) {
              _dropEchoed([event]);
            } else if (event is SessionSnapshotEvent) {
              _dropEchoed(event.events);
            }
            if (event is TurnEndedEvent && state.stopping) _endStopping();
            _trackApprovals(event);
            if (event is SessionSnapshotEvent) {
              _lookupKey = null;
              _snapshotGeneration = client.mux.generation;
              _followSnapshot = event;
              _synchronized = true;
              _publish(freshSnapshot: true);
              if (!_syncReady.isCompleted) _syncReady.complete(true);
              _activateInteraction();
            } else if (changed) {
              _schedule();
            }
          },
          onError: (Object e, StackTrace stack) {
            if (!current()) return;
            _watchEnded = true;
            _markSyncing();
            if (!_syncReady.isCompleted) _syncReady.complete(false);
            if (e is DshRemoteException && e.code == 'session/not-found') {
              if (ref.read(currentSessionProvider) == sessionId) {
                ref.read(currentSessionProvider.notifier).select(null);
              }
              return;
            }
            appErrorLog.record(AppErrorSource.session, e, stack);
            final message = chatErrorText(e, action: appL10n.stateChatSyncInterrupted);
            state = state.copyWith(error: message, syncError: message, streamLost: true, loading: false);
          },
          onDone: () {
            if (!current()) return;
            _watchEnded = true;
            _markSyncing();
            if (!_syncReady.isCompleted) _syncReady.complete(false);
            state = state.copyWith(streamLost: true, loading: false);
          },
        );
  }

  Set<String> _inboxIds() => {for (final q in _transcript.inbox) ?q.requestId};

  void _trackSnapshotClaims(List<SessionLogEvent> events) {
    if (_pending.isEmpty) return;
    final ours = {for (final prompt in _pending) prompt.requestId};
    final positions = <String, ({String target, int index})>{};
    final counts = <String, int>{};
    for (final prompt in _transcript.inbox) {
      final target = prompt.steering ? 'next-step' : 'next-turn';
      final index = counts[target] ?? 0;
      counts[target] = index + 1;
      if (ours.contains(prompt.requestId)) positions[prompt.requestId!] = (target: target, index: index);
    }
    final unseen = events.where((event) => event.seq > _transcript.cursor).toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    for (final event in unseen.whereType<InboxSplicedEvent>()) {
      final end = event.start + event.removedCount;
      for (final entry in positions.entries.toList()) {
        final position = entry.value;
        if (position.target != event.target || position.index < event.start) continue;
        if (position.index < end) {
          positions.remove(entry.key);
          if (event.canceled) {
            _claimedAt.remove(entry.key);
            _withdrawn.add(entry.key);
          } else {
            _claimedAt[entry.key] = event.seq;
          }
        } else {
          positions[entry.key] = (
            target: event.target,
            index: position.index + event.inserted.length - event.removedCount,
          );
        }
      }
      for (var i = 0; i < event.inserted.length; i++) {
        final id = event.inserted[i].source.requestId;
        if (id == null || !ours.contains(id)) continue;
        positions[id] = (target: event.target, index: event.start + i);
        _claimedAt.remove(id);
        _withdrawn.remove(id);
      }
    }
  }

  void _settleClaims(TurnEndedEvent end) {
    final recover = const {'error', 'aborted', 'interrupted'}.contains(end.reason.kind);
    final inbox = _inboxIds();
    final settled = <String>{};
    _claimedAt.removeWhere((id, seq) {
      if (seq >= end.seq || inbox.contains(id)) return false;
      settled.add(id);
      return true;
    });
    if (recover) {
      _withdrawn.removeAll(settled);
      _pending = List.unmodifiable([
        for (final prompt in _pending) settled.contains(prompt.requestId) ? prompt.failedAt(end.seq) : prompt,
      ]);
    } else {
      _withdrawn.addAll(settled);
    }
  }

  void _trackClock(DshEvent event) {
    if (_sameClock || event is! SessionLogEvent) return;
    final sample = DateTime.now().difference(event.time);
    if (sample.abs() > const Duration(hours: 1)) return;
    final skew = _skew;
    if (skew == null || sample < skew) _skew = sample;
  }

  void _trackApprovals(DshEvent event) {
    switch (event) {
      case ApprovalRequestedEvent(:final request) when _autoApprove:
        unawaited(_autoAllow(request));
      case HostRequestCancelledEvent(:final eventId) when _autoAnswered.contains(eventId):
        _autoAnswered = Set.unmodifiable({..._autoAnswered}..remove(eventId));
      default:
        break;
    }
  }

  Future<void> _autoAllow(ApprovalRequest request) async {
    final client = _client;
    if (client == null || _autoAnswered.contains(request.eventId)) return;
    final scope = _approvalScope;
    _autoAnswered = Set.unmodifiable({..._autoAnswered, request.eventId});
    state = state.copyWith(autoAnswered: _autoAnswered);
    try {
      await client.respondApproval(request, ApprovalDecision.allowOnce);
    } catch (e) {
      if (!ref.mounted || !identical(scope, _approvalScope)) return;
      _autoAnswered = Set.unmodifiable({..._autoAnswered}..remove(request.eventId));
      final failure = chatError(e, action: appL10n.stateChatAutoApproveFailed);
      state = state.copyWith(autoAnswered: _autoAnswered, error: failure.text, errorDetail: failure.detail);
    }
  }

  Future<void> allowAll(ApprovalRequest request) async {
    setAutoApprove(true);
    await _autoAllow(request);
  }

  void setAutoApprove(bool enabled) {
    _autoApprove = enabled;
    state = state.copyWith(autoApprove: enabled);
    if (!enabled) return;
    for (final pending in _transcript.pendingApprovals.values) {
      unawaited(_autoAllow(pending));
    }
  }

  void _trackCommands(DshEvent event) {
    switch (event) {
      case SessionSnapshotEvent(:final events, :final isResync):
        if (!isResync) _commands.removeWhere((_, c) => c.seq != null);
        events.forEach(_applyCommandEvent);
      case SessionLogEvent():
        _applyCommandEvent(event);
      default:
        break;
    }
  }

  void _applyCommandEvent(SessionLogEvent event) => _commands.apply(event);

  List<CommandNotice> _commandList() => _commands.view;

  Future<bool> runCommand(String line) async {
    final owner = ref;
    final client = _client;
    final trimmed = line.trim();
    if (client == null || !trimmed.startsWith('/')) return false;
    final compaction = _compaction;
    if (trimmed == '/compact' && compaction != null) {
      final session = compaction.carrier.session;
      if (session == null || session.isClosed) {
        state = state.copyWith(error: appL10n.chatConnectToSend);
        return false;
      }
      if (compaction.supported) {
        state = state.copyWith(clearError: true);
        return compaction.run(start: true);
      }
    }
    final space = trimmed.indexOf(RegExp(r'\s'));
    final name = trimmed.substring(1, space < 0 ? trimmed.length : space);
    final args = space < 0 ? null : trimmed.substring(space);
    final localId = 'local-${_localCommands++}';
    state = state.copyWith(clearError: true);
    try {
      final result = await client.executeCommand(sessionId, trimmed);
      if (!owner.mounted) return false;
      final id = result.commandId;
      if (id == null) {
        _commands[localId] = CommandNotice(
          id: localId,
          name: name,
          args: args,
          done: true,
          success: false,
          text: result.text ?? appL10n.stateCommandMissing,
        );
      } else {
        final durable = _commands[id];
        _commands[id] = CommandNotice(
          id: id,
          name: durable?.name ?? name,
          args: durable?.args ?? args,
          seq: durable?.seq,
          done: true,
          success: result.success,
          text: result.text ?? durable?.text,
        );
      }
      state = state.copyWith(commands: _commandList());
      return result.success;
    } catch (e) {
      if (!owner.mounted) return false;
      _commands[localId] = CommandNotice(
        id: localId,
        name: name,
        args: args,
        done: true,
        success: false,
        text: chatErrorText(e, action: appL10n.stateCommandFailed),
      );
      state = state.copyWith(commands: _commandList());
      return false;
    }
  }

  void _trackModel(DshEvent event) {
    switch (event) {
      case ModelSelectedEvent(:final selection?):
        _model = selection;
      case SessionSnapshotEvent(:final events, :final projections, :final isResync):
        ModelSelection? latest;
        for (final e in events) {
          if (e is ModelSelectedEvent && e.selection != null) {
            latest = e.selection;
          }
        }
        _model = latest ?? (isResync ? _model : null) ?? projections.nextModel ?? _model;
      default:
        break;
    }
  }

  void _schedule() {
    _dirty = true;
    _flush ??= Timer(const Duration(milliseconds: 32), () {
      _flush = null;
      if (_dirty) _publish();
    });
  }

  void _publish({bool freshSnapshot = false}) {
    _dirty = false;
    _moving.removeWhere((_, operation) => !_currentOperation(operation));
    final items = _transcript.items;
    final running = _transcript.running;
    if (!running) {
      _stopTimeout?.cancel();
      _stoppingOperation = null;
    }
    if (_withdrawn.isNotEmpty) {
      final inbox = _inboxIds();
      _pending = List.unmodifiable(
        _pending.where(
          (p) => p.failed || !_withdrawn.contains(p.requestId) || inbox.contains(p.requestId) || _isMoving(p.requestId),
        ),
      );
      _withdrawn.retainAll(_moving.keys.where(_isMoving));
    }
    if (_claimedAt.isNotEmpty) {
      final pendingIds = _pending.map((prompt) => prompt.requestId).toSet();
      _claimedAt.removeWhere((requestId, _) => !pendingIds.contains(requestId));
    }
    if (freshSnapshot && _delivering.isEmpty && _pending.isNotEmpty && _transcript.projections.has('inbox')) {
      final inbox = _inboxIds();
      _pending = List.unmodifiable([
        for (final prompt in _pending)
          if (!prompt.failed &&
              !_isMoving(prompt.requestId) &&
              !inbox.contains(prompt.requestId) &&
              !_claimedAt.containsKey(prompt.requestId))
            prompt.failedAt(_transcript.cursor)
          else
            prompt,
      ]);
    }
    final pending = _placePending();
    state = ChatState(
      items: items,
      running: running,
      streamLost: freshSnapshot ? false : state.streamLost,
      syncing: !_canControl,
      resyncing: state.resyncing,
      stopping: running && state.stopping,
      title: _transcript.title,
      approvals: _pendingApprovalsList(),
      questions: _pendingQuestionsList(),
      hasMoreHistory: _transcript.hasMoreHistory,
      loading: false,
      loadingOlder: state.loadingOlder,
      error: freshSnapshot ? null : state.error,
      errorDetail: freshSnapshot ? null : state.errorDetail,
      syncError: freshSnapshot ? null : state.syncError,
      defaultModelSaveFailed: _defaultModelSaveFailed,
      notice: freshSnapshot ? null : state.notice,
      connection: _transcript.connectionState,
      model: _model,
      pending: pending,
      autoApprove: _autoApprove,
      autoAnswered: _autoAnswered,
      commands: _commandList(),
      turns: _transcript.turns,
      todos: _transcript.todos,
      goal: _transcript.goal,
      conversationContinuation: _canControl ? _conversationContinuation : null,
      clockSkew: _skew ?? Duration.zero,
    );
  }

  List<ApprovalRequest> _pendingApprovalsList() {
    final map = _transcript.pendingApprovals;
    if (identical(map, _approvalsMap)) return _approvalsList;
    _approvalsMap = map;
    return _approvalsList = map.isEmpty ? const [] : List<ApprovalRequest>.unmodifiable(map.values);
  }

  List<UserQuestionRequest> _pendingQuestionsList() {
    final map = _transcript.pendingQuestions;
    if (identical(map, _questionsMap)) return _questionsList;
    _questionsMap = map;
    return _questionsList = map.isEmpty ? const [] : List<UserQuestionRequest>.unmodifiable(map.values);
  }

  List<PendingPrompt> _placePending() {
    final inbox = _transcript.inbox;
    final inboxIds = {for (final q in inbox) q.id};
    _inboxSeen.removeWhere((id, _) => !inboxIds.contains(id));
    if (inbox.isEmpty && _moving.isEmpty) return _pending;
    final byRequest = {for (final q in inbox) ?q.requestId: q};
    final ours = {for (final p in _pending) p.requestId};
    InboxSlot slotOf(QueuedPrompt q) => q.steering ? InboxSlot.nextStep : InboxSlot.nextTurn;
    final placed = [
      for (final p in _pending)
        if (_isMoving(p.requestId))
          p.withMode(SendMode.now)
        else if (byRequest[p.requestId] case final q?)
          p.placed(q.id, slotOf(q), source: q.message.source)
        else
          p,
      for (final q in inbox)
        if (!ours.contains(q.requestId))
          PendingPrompt(
            requestId: q.requestId ?? q.id,
            text: q.text,
            time: _inboxSeen.putIfAbsent(q.id, DateTime.now),
            mode: q.steering ? SendMode.steer : SendMode.queue,
            inboxId: q.id,
            slot: slotOf(q),
            resendable: q.message.source.isHuman && q.message.parts.every((p) => p is TextPart),
            sourceKind: q.message.source.kind,
            sourceForm: switch (q.message.source.raw['form']) {
              final String form => form,
              _ => null,
            },
          ),
    ];
    return List.unmodifiable(placed.where((p) => !p.isEngineNote));
  }

  List<PendingPrompt> _waiting() {
    final placed = {for (final p in _placePending()) ?p.inboxId: p};
    return [for (final q in _transcript.inbox) ?placed[q.id]];
  }

  void _dropEchoed(Iterable<SessionLogEvent> events) {
    if (_pending.isEmpty) return;
    final echoed = {
      for (final event in events.whereType<UserMessageEvent>())
        if (event.isHumanPrompt) ?event.requestId,
    };
    if (echoed.isEmpty) return;
    final rest = _pending.where((p) => !echoed.contains(p.requestId)).toList();
    if (rest.length != _pending.length) _pending = List.unmodifiable(rest);
  }

  Future<bool> send(
    String text, {
    List<DraftAttachment> attachments = const [],
    SendMode mode = SendMode.now,
    bool verbatim = false,
    String? originalRequestId,
    Future<bool> Function(String requestId)? beforeDeliver,
    bool Function()? deliveryAllowed,
  }) async {
    final client = _client;
    final trimmed = text.trim();
    if (client == null || (trimmed.isEmpty && attachments.isEmpty)) {
      return false;
    }
    final body = verbatim ? text : trimmed;
    if (!_canControl && (mode == SendMode.interrupt || !await waitForSync())) return false;
    if (!ref.mounted || !identical(client, _client) || !_canControl) return false;
    final operation = _ChatOperation(ref, client, _syncScope);
    final content = _contentKey(body, attachments);
    final retrying = originalRequestId != null || _unsettled?.content == content;
    final requestId = originalRequestId ?? (retrying ? _unsettled!.requestId : _requestId());
    _unsettled = null;
    bool retire({bool uncertain = false}) {
      if ((uncertain || retrying) && ref.mounted && identical(_client, operation.client)) {
        _unsettled = (content: content, requestId: requestId);
      }
      return _retireSend(requestId);
    }

    final running = state.running;
    final effective = running ? (mode == SendMode.now ? SendMode.steer : mode) : SendMode.now;
    _pending = List.unmodifiable([
      ..._pending,
      PendingPrompt(
        requestId: requestId,
        text: body,
        time: DateTime.now(),
        mode: effective,
        attachments: List.unmodifiable(attachments),
      ),
    ]);
    _delivering.add(requestId);
    if (retrying) _dropEchoed(_transcript.events);
    state = state.copyWith(
      pending: _placePending(),
      clearError: !state.streamLost,
      clearNotice: true,
    );
    try {
      if (beforeDeliver != null) {
        final go = await beforeDeliver(requestId);
        if (!_currentOperation(operation)) return retire();
        if (!go) {
          _pending = List.unmodifiable(_pending.where((p) => p.requestId != requestId));
          state = state.copyWith(pending: _placePending());
          return false;
        }
      }
      bool settledAttachmentRetry() {
        if (!retrying || attachments.isEmpty) return false;
        if (_inboxIds().contains(requestId)) _retireSend(requestId);
        if (_pending.any((p) => p.requestId == requestId)) return false;
        _sent();
        return true;
      }

      if (settledAttachmentRetry()) return true;
      final receipts = await _stageFiles(operation, attachments);
      if (!_currentOperation(operation)) return retire();
      var promptMode = effective == SendMode.steer ? PromptMode.steer : PromptMode.queue;
      String? stopFailed;
      if (effective == SendMode.interrupt) {
        if (settledAttachmentRetry()) return true;
        final stopped = await _stop(operation);
        if (!_currentOperation(operation)) return retire();
        if (stopped) {
          await _stopSettled();
          if (!_currentOperation(operation)) return retire();
        } else {
          promptMode = PromptMode.steer;
          stopFailed = appL10n.stateChatStopSteered;
          _pending = List.unmodifiable([
            for (final p in _pending) p.requestId == requestId ? p.withMode(SendMode.steer) : p,
          ]);
          state = state.copyWith(pending: _placePending());
        }
      }
      if (settledAttachmentRetry()) return true;
      final notice = await _deliver(
        operation,
        body,
        attachments,
        receipts,
        requestId: requestId,
        mode: promptMode,
        deliveryAllowed: deliveryAllowed,
      );
      _sent();
      if (ref.exists(chatAlertsProvider)) {
        ref.read(chatAlertsProvider.notifier).markPromptActivity(ref.read(activeHostProvider), sessionId);
      }
      if (!_currentOperation(operation)) return true;
      state = state.copyWith(error: stopFailed, notice: notice);
      return true;
    } catch (e) {
      if (ref.mounted &&
          identical(_client, operation.client) &&
          (!_pending.any((p) => p.requestId == requestId) ||
              _pending.any((p) => p.requestId == requestId && p.failed) ||
              _claimedAt.containsKey(requestId) ||
              _withdrawn.contains(requestId) ||
              _inboxIds().contains(requestId))) {
        _sent();
        return true;
      }
      final unknown = _outcomeUnknown(e, attachments);
      if (!_currentOperation(operation)) return retire(uncertain: unknown);
      _recordSendFailure(operation, e, unknown: unknown);
      if (unknown) {
        _unsettled = (content: content, requestId: requestId);
      }
      _pending = List.unmodifiable(_pending.where((p) => p.requestId != requestId));
      final failure = _sendFailure(e);
      state = state.copyWith(pending: _placePending(), error: failure.text, errorDetail: failure.detail);
      if (ref.exists(chatAlertsProvider)) {
        ref
            .read(chatAlertsProvider.notifier)
            .reportSendFailure(
              host: ref.read(activeHostProvider),
              sessionId: sessionId,
              title: state.title,
              text: failure.text,
              detail: failure.detail,
            );
      }
      return false;
    } finally {
      _delivering.remove(requestId);
    }
  }

  Future<bool> continueFailedTurn() async {
    final client = _client;
    if (client == null || state.conversationContinuation == null || _continuing) return false;
    _continuing = true;
    try {
      await client.continueConversation(sessionId);
      return true;
    } catch (e) {
      if (ref.mounted && identical(client, _client)) {
        _showError(chatError(e, action: appL10n.stateSendFailed));
      }
      return false;
    } finally {
      _continuing = false;
    }
  }

  bool _continuing = false;

  Future<bool> retryFailed(PendingPrompt prompt, String text) async {
    if (!_retryingFailed.add(prompt.requestId)) return false;
    try {
      final client = _client;
      if (client == null) return false;
      final operation = _ChatOperation(ref, client, _syncScope);
      if (!await waitForSync() || !_currentOperation(operation)) return false;
      final current = _pending.where((p) => p.requestId == prompt.requestId).firstOrNull;
      if (current == null ||
          !current.failed ||
          current.failureSeq != prompt.failureSeq ||
          _inboxIds().contains(prompt.requestId) ||
          _transcript.items.whereType<UserChatItem>().any((item) => item.requestId == prompt.requestId)) {
        return false;
      }
      final edited = text.trim();
      if (edited.isEmpty && current.attachments.isEmpty) return false;
      _pending = List.unmodifiable([
        for (final p in _pending) p.requestId == current.requestId ? p.failedAt(p.failureSeq!, editedText: edited) : p,
      ]);
      state = state.copyWith(pending: _placePending());
      final ok = await send(edited, attachments: current.attachments);
      if (!_currentOperation(operation)) return false;
      if (ok) {
        _pending = List.unmodifiable(_pending.where((p) => p.requestId != current.requestId));
        _publish();
      }
      return ok;
    } finally {
      _retryingFailed.remove(prompt.requestId);
    }
  }

  bool _retireSend(String requestId) {
    if (!ref.mounted) return false;
    if (_pending.any((p) => p.requestId == requestId)) {
      _pending = List.unmodifiable(_pending.where((p) => p.requestId != requestId));
      state = state.copyWith(pending: _placePending());
    }
    return false;
  }

  List<PendingPrompt> _retireTaken(List<PendingPrompt> prompts) {
    if (prompts.isEmpty || !ref.mounted) return const [];
    final gone = {for (final prompt in prompts) prompt.requestId};
    _pending = List.unmodifiable(_pending.where((p) => !gone.contains(p.requestId)));
    state = state.copyWith(pending: _placePending());
    return List.unmodifiable(prompts);
  }

  void _sent() {
    if (!ref.mounted) return;
    ref.read(usageStatsProvider.notifier).count(UsageCount.turns);
    if (!ref.read(companionSessionFilterProvider)(ref.read(activeHostProvider), sessionId)) {
      ref.read(talkDaysProvider.notifier).count();
    }
  }

  void _finishUsageTurn(UsageOutcome outcome) {
    _usageTurnEnd?.call(outcome);
    _usageFirstText?.call(UsageOutcome.unknown);
    _usageTurnEnd = null;
    _usageFirstText = null;
    _usageTurn = null;
    _usageAttempt = null;
  }

  void _observeUsageTurn(DshEvent event) {
    if (event is SessionLogEvent && event.seq <= _transcript.cursor) return;
    switch (event) {
      case TurnStartedEvent(:final turn):
        if (_usageTurn == turn) return;
        _finishUsageTurn(UsageOutcome.unknown);
        final stats = ref.read(usageStatsProvider.notifier);
        _usageTurnEnd = stats.beginOperation(_sameClock ? UsageOperation.chatTurnLocal : UsageOperation.chatTurnRemote);
        if (_usageTurnEnd == null) return;
        _usageTurn = turn;
        _usageFirstText = stats.beginOperation(
          _sameClock ? UsageOperation.chatFirstTextLocal : UsageOperation.chatFirstTextRemote,
        );
      case AssistantStreamStarted(:final turn, :final attemptId) when turn == _usageTurn:
        _usageAttempt = attemptId;
      case AssistantChunkEvent(attemptId: final id, chunk: TextDeltaChunk(:final text))
          when id == _usageAttempt && text.trim().isNotEmpty:
        _usageFirstText?.call(UsageOutcome.ready);
        _usageFirstText = null;
      case TurnEndedEvent(:final turn, :final reason) when turn == _usageTurn:
        _finishUsageTurn(switch (reason.kind) {
          'completed' => UsageOutcome.ready,
          'aborted' => UsageOutcome.cancelled,
          'error' || 'blocked' || 'max-tokens' => UsageOutcome.failed,
          _ => UsageOutcome.unknown,
        });
      default:
        break;
    }
  }

  void _countTokens(DshEvent event) {
    if (event is! SessionLogEvent || event.seq <= _transcript.cursor || !ref.mounted) return;
    if (event is! AssistantMessageEvent && event is! AssistantAttemptEvent) return;
    final stats = ref.read(usageStatsProvider.notifier);
    if (stats.observesChatLogUsage) {
      final partial = event is! AssistantMessageEvent || event.interrupted;
      final raw = event.data['usage'];
      final usage = raw is Map<String, Object?>
          ? raw
          : partial
          ? _attemptUsage(event.data['stream'])
          : null;
      final reported = usage?['reported'];
      stats.chatLogUsage(reported is Map<String, Object?> ? reported : usage, partial: partial, local: _sameClock);
    }
    if (event is! AssistantMessageEvent) return;
    final usage = event.usage;
    if (usage == null) return;
    stats.tokens(usage.inputTokens + (usage.cacheReadTokens ?? 0) + (usage.cacheWriteTokens ?? 0), usage.outputTokens);
  }

  Map<String, Object?>? _attemptUsage(Object? stream) {
    if (stream is! List) return null;
    for (final record in stream.reversed) {
      if (record is! Map || record['type'] != 'chunk') continue;
      final frame = record['chunk'];
      if (frame is Map && frame['type'] == 'usage' && frame['usage'] is Map<String, Object?>) {
        return frame['usage'] as Map<String, Object?>;
      }
    }
    return null;
  }

  static String _contentKey(String text, List<DraftAttachment> attachments) => jsonEncode([
    text,
    [for (final a in attachments) a.id],
  ]);

  Future<({List<String> receipts, List<String> paths})> _stageFiles(
    _ChatOperation operation,
    List<DraftAttachment> attachments, {
    bool images = false,
  }) async {
    final receipts = <String>[];
    final paths = <String>[];
    final client = operation.client;
    for (final attachment in attachments) {
      if (attachment.isImage != images) continue;
      _requireCurrent(operation);
      try {
        final receipt = await client.tryStagePromptFile(sessionId, attachment.bytes, name: attachment.name);
        if (receipt != null) {
          receipts.add(receipt.receiptId);
        } else {
          _requireCurrent(operation);
          final file = await client.uploadWorkspaceFile(sessionId, attachment.bytes, name: attachment.name);
          paths.add(file.path);
        }
      } catch (e) {
        throw _UploadFailed(e);
      }
      _requireCurrent(operation);
    }
    return (receipts: receipts, paths: paths);
  }

  Future<String?> _deliver(
    _ChatOperation operation,
    String text,
    List<DraftAttachment> attachments,
    ({List<String> receipts, List<String> paths}) staged, {
    required String requestId,
    required PromptMode mode,
    bool Function()? deliveryAllowed,
  }) async {
    final client = operation.client;
    final images = [
      for (final a in attachments)
        if (a.isImage) PromptImage.fromBytes(a.bytes, mediaType: a.mediaType!, name: a.name),
    ];
    Future<void> prompt(List<PromptImage> images, ({List<String> receipts, List<String> paths}) files) {
      _requireCurrent(operation);
      if (deliveryAllowed != null && !deliveryAllowed()) {
        throw const DshClosedException('Prepared phone route source changed');
      }
      final paths = files.paths.map((path) => '- ${jsonEncode(path)}').join('\n');
      final content = paths.isEmpty
          ? text
          : [if (text.isNotEmpty) text, '${appL10n.stateWorkspaceFilesHint}\n$paths'].join('\n\n');
      return client.prompt(
        sessionId,
        content,
        images: images,
        fileReceiptIds: files.receipts,
        requestId: requestId,
        mode: mode,
      );
    }

    try {
      await prompt(images, staged);
      return null;
    } on DshRemoteException catch (e) {
      if (images.isEmpty || !_imagesRefused(e) || !client.supportsFileUpload) {
        rethrow;
      }
      _requireCurrent(operation);
      final uploaded = await _stageFiles(operation, attachments, images: true);
      await prompt(const [], (
        receipts: [...staged.receipts, ...uploaded.receipts],
        paths: [...staged.paths, ...uploaded.paths],
      ));
      return appL10n.stateChatTextOnlyModel;
    }
  }

  static bool _imagesRefused(Object e) =>
      e is DshRemoteException && e.details['reason'] == 'MODEL_DOES_NOT_SUPPORT_IMAGES';

  static ChatError _sendFailure(Object e) => switch (e) {
    _UploadFailed(:final cause) => chatError(cause, action: appL10n.stateAttachmentUploadFailed),
    _ when _imagesRefused(e) => (text: appL10n.stateChatImageModelRequired, detail: null),
    _ => chatError(e, action: appL10n.stateSendFailed),
  };

  void _recordSendFailure(_ChatOperation operation, Object error, {required bool unknown}) {
    final cause = error is _UploadFailed ? error.cause : error;
    final stage = error is _UploadFailed ? 'attachment_upload' : 'prompt';
    final connection = ref.read(activeConnectionProvider).value;
    final host = connection != null && identical(connection.client, operation.client)
        ? connection.kind.name
        : 'unknown';
    appErrorLog.record(
      AppErrorSource.session,
      'chat_send_failure stage=$stage host=$host category=${chatFailureCategory(cause)} '
      'outcome_unknown=$unknown${chatFailureCode(cause)}',
      StackTrace.empty,
    );
  }

  static bool _outcomeUnknown(Object error, List<DraftAttachment> attachments) {
    if (error is DshRemoteException && error.code == 'RESPONSE_TOO_LARGE') return attachments.isNotEmpty;
    final cause = error is _UploadFailed ? error.cause : error;
    return cause is DshTransportException || cause is DshCarrierLostException;
  }

  void dismissNotice() => state = state.copyWith(clearNotice: true);

  void _beginStopping(_ChatOperation operation) {
    operation.stopAttempt = ++_stopAttempt;
    _stoppingOperation = operation;
    state = state.copyWith(stopping: true);
    _stopTimeout?.cancel();
    _stopTimeout = Timer(const Duration(seconds: 10), () {
      if (operation.ref.mounted && identical(_client, operation.client) && operation.stopAttempt == _stopAttempt) {
        _stoppingOperation = null;
        state = state.copyWith(stopping: false);
      }
    });
  }

  void _endStopping([String? error]) {
    _stopTimeout?.cancel();
    _stoppingOperation = null;
    state = state.copyWith(stopping: false, error: error);
  }

  Future<bool> _stop(_ChatOperation operation, {String? failure}) async {
    if (!_currentOperation(operation)) return false;
    _beginStopping(operation);
    try {
      await operation.client.cancel(sessionId);
      return _currentOperation(operation);
    } catch (_) {
      if (_currentOperation(operation)) _endStopping(failure);
      return false;
    }
  }

  Future<void> _stopSettled() {
    if (!state.stopping) return Future.value();
    final settled = Completer<void>();
    void done() {
      if (!settled.isCompleted) settled.complete();
    }

    final unlisten = listenSelf((_, next) {
      if (!next.stopping) done();
    });
    final undispose = ref.onDispose(done);
    return settled.future.whenComplete(() {
      unlisten();
      undispose();
    });
  }

  Future<bool> _waitForIdleAfterStop(_ChatOperation operation) async {
    if (!_currentOperation(operation)) return false;
    if (!_transcript.running) return true;
    final idle = Completer<bool>();
    void done(bool result) {
      if (!idle.isCompleted) idle.complete(result);
    }

    final unlisten = listenSelf((_, next) {
      if (!_currentOperation(operation)) {
        done(false);
      } else if (!next.running) {
        done(true);
      }
    });
    final undispose = operation.ref.onDispose(() => done(false));
    try {
      return await idle.future.timeout(const Duration(seconds: 10), onTimeout: () => false);
    } finally {
      unlisten();
      undispose();
    }
  }

  void Function() stopPrompt(String requestId) {
    final owner = ref;
    final client = _client;
    if (client == null) return () {};
    final lease = owner.keepAlive();
    late final Timer deadline;
    var closed = false;
    var scheduled = false;
    String? lastSlot;
    late final void Function() unlisten;
    late final void Function() undispose;
    void close() {
      if (closed) return;
      closed = true;
      deadline.cancel();
      unlisten();
      undispose();
      lease.close();
    }

    void check() {
      scheduled = false;
      if (closed) return;
      if (!owner.mounted || !identical(client, _client)) {
        close();
        return;
      }
      if (!state.controlReady) return;
      final echo = events
          .whereType<UserMessageEvent>()
          .where((e) => e.isHumanPrompt && !e.message.source.raw.containsKey('principal') && e.requestId == requestId)
          .firstOrNull;
      if (echo != null) {
        final turn = state.turns.reversed
            .where((t) => t.startSeq <= echo.seq && (t.endSeq == null || echo.seq <= t.endSeq!))
            .firstOrNull;
        if (turn == null) return;
        if (turn.running && state.runningTurn?.turn == turn.turn && !state.stopping) {
          unawaited(_stop(_ChatOperation(owner, client, _syncScope), failure: appL10n.stateChatStopFailed));
        }
        close();
        return;
      }
      final pending = state.pending.where((p) => p.requestId == requestId).firstOrNull;
      if (pending?.failed == true) {
        close();
        return;
      }
      if (pending != null && pending.inboxId != null && pending.inboxId != lastSlot) {
        lastSlot = pending.inboxId;
        unawaited(
          withdrawQueued(pending).then((ok) {
            if (ok) close();
          }),
        );
      }
    }

    unlisten = listenSelf((_, _) {
      if (!scheduled && !closed) {
        scheduled = true;
        scheduleMicrotask(check);
      }
    });
    undispose = owner.onDispose(close);
    deadline = Timer(const Duration(seconds: 60), close);
    check();
    return close;
  }

  bool awaitingPromptOutcome(String requestId) => _unsettled?.requestId == requestId;

  Future<List<PendingPrompt>> cancel() async {
    final client = _client;
    if (client == null || !_canControl || !state.running || state.stopping) return const [];
    final operation = _ChatOperation(ref, client, _syncScope);
    if (!await _stop(operation, failure: appL10n.stateChatStopFailed) || !_currentOperation(operation)) {
      return const [];
    }
    final last = _waiting().lastOrNull;
    if (last == null || !last.resendable || !await _takeOut(operation, last)) return const [];
    if (!_currentOperation(operation)) return _retireTaken([last]);
    return _putBack(operation, [last]);
  }

  Future<List<PendingPrompt>> sendNow(PendingPrompt prompt) async {
    final client = _client;
    if (client == null || !_canControl || prompt.isAutomatic || prompt.inboxId == null || !prompt.resendable) {
      return const [];
    }
    final operation = _ChatOperation(ref, client, _syncScope);
    final hostScope = _approvalScope;
    final behind = [
      for (final p in _waiting().skipWhile((p) => p.requestId != prompt.requestId).skip(1))
        if (p.slot == InboxSlot.nextTurn && p.resendable) p,
    ];
    if (!await _takeOut(operation, prompt)) return const [];
    if (!_currentOperation(operation)) return _retireTaken([prompt]);
    if (_transcript.running) {
      final accepted = await _stop(operation);
      final idle = accepted && await _waitForIdleAfterStop(operation);
      if (!idle || !_currentOperation(operation)) {
        if (ref.mounted && identical(hostScope, _approvalScope)) {
          _finishMoving(operation, prompt.requestId);
          final existing = _pending.where((p) => p.requestId == prompt.requestId).firstOrNull;
          if (existing != null) {
            _pending = List.unmodifiable([
              for (final p in _pending) identical(p, existing) ? p.failedAt(_transcript.cursor) : p,
            ]);
          } else if (!_inboxIds().contains(prompt.requestId) &&
              !_transcript.items.whereType<UserChatItem>().any((item) => item.requestId == prompt.requestId)) {
            _pending = List.unmodifiable([..._pending, prompt.failedAt(_transcript.cursor)]);
          }
          state = state.copyWith(pending: _placePending(), error: appL10n.stateChatStopFailed);
        }
        return const [];
      }
    }
    final moved = [prompt];
    for (final p in behind) {
      if (!_currentOperation(operation)) return _retireTaken(moved);
      if (await _takeOut(operation, p)) moved.add(p);
    }
    if (!_currentOperation(operation)) return _retireTaken(moved);
    return _putBack(operation, moved);
  }

  Future<bool> _takeOut(_ChatOperation operation, PendingPrompt prompt) async {
    if (prompt.isAutomatic || !_currentOperation(operation)) return false;
    if (!_pending.any((p) => p.requestId == prompt.requestId)) {
      _pending = List.unmodifiable([
        ..._pending,
        PendingPrompt(
          requestId: prompt.requestId,
          text: prompt.text,
          time: prompt.time,
          mode: prompt.mode,
          sourceKind: prompt.sourceKind,
          sourceForm: prompt.sourceForm,
        ),
      ]);
      _dropEchoed(_transcript.events);
    }
    _moving[prompt.requestId] = operation;
    state = state.copyWith(pending: _placePending());
    try {
      await operation.client.updateQueue(sessionId, prompt.inboxId!, remove: true);
      return _currentOperation(operation);
    } catch (e) {
      if (!_currentOperation(operation)) return false;
      _finishMoving(operation, prompt.requestId);
      if (e is! DshRemoteException || e.code != 'session/queue-item-not-found') {
        _showError(chatError(e, action: appL10n.stateSendFailed));
      }
      _publish();
      return false;
    }
  }

  Future<List<PendingPrompt>> _putBack(_ChatOperation operation, List<PendingPrompt> prompts) async {
    final lost = <PendingPrompt>[];
    Object? failure;
    for (final taken in prompts) {
      if (!_currentOperation(operation)) return _retireTaken([...lost, taken]);
      final prompt = _reissue(taken);
      try {
        await _deliver(
          operation,
          prompt.text,
          prompt.attachments,
          await _stageFiles(operation, prompt.attachments),
          requestId: prompt.requestId,
          mode: prompt.slot == InboxSlot.nextStep ? PromptMode.steer : PromptMode.queue,
        );
        if (!_currentOperation(operation)) return const [];
        _withdrawn.remove(prompt.requestId);
      } catch (e) {
        if (!_currentOperation(operation)) return const [];
        if (!_pending.any((p) => p.requestId == prompt.requestId)) continue;
        lost.add(prompt);
        failure = e;
        if (_outcomeUnknown(e, prompt.attachments)) {
          _unsettled = (content: _contentKey(prompt.text, prompt.attachments), requestId: prompt.requestId);
        }
      } finally {
        if (_currentOperation(operation)) _finishMoving(operation, prompt.requestId);
      }
    }
    if (!_currentOperation(operation)) return const [];
    if (failure != null) {
      final gone = {for (final p in lost) p.requestId};
      _pending = List.unmodifiable(_pending.where((p) => !gone.contains(p.requestId)));
      _showError(_sendFailure(failure));
    }
    _publish();
    return lost;
  }

  PendingPrompt _reissue(PendingPrompt prompt) {
    final id = _requestId();
    _pending = List.unmodifiable([for (final p in _pending) p.requestId == prompt.requestId ? p.withRequestId(id) : p]);
    if (_moving.remove(prompt.requestId) case final operation?) _moving[id] = operation;
    return prompt.withRequestId(id);
  }

  Future<bool> steerQueued(PendingPrompt prompt) async {
    final id = prompt.inboxId;
    final client = _client;
    if (prompt.isAutomatic || id == null || client == null || !_canControl) return false;
    final operation = _ChatOperation(ref, client, _syncScope);
    try {
      await client.updateQueue(sessionId, id, steer: true);
      return _currentOperation(operation);
    } on DshRemoteException catch (e) {
      if (!_currentOperation(operation)) return false;
      _showError(
        e.code == 'session/steer-unavailable'
            ? (text: appL10n.stateChatTurnEnded, detail: null)
            : chatError(e, action: appL10n.stateChatSteerFailed),
      );
      return false;
    } catch (e) {
      if (!_currentOperation(operation)) return false;
      _showError(chatError(e, action: appL10n.stateChatSteerFailed));
      return false;
    }
  }

  Future<bool> withdrawQueued(PendingPrompt prompt) async {
    final id = prompt.inboxId;
    final client = _client;
    if (prompt.isAutomatic || id == null || client == null || !_canControl) return false;
    final operation = _ChatOperation(ref, client, _syncScope);
    try {
      await client.updateQueue(sessionId, id, remove: true);
    } on DshRemoteException catch (e) {
      if (!_currentOperation(operation)) return false;
      _showError(
        e.code == 'session/queue-item-not-found'
            ? (text: appL10n.stateChatUndoTooLate, detail: null)
            : chatError(e, action: appL10n.stateChatUndoFailed),
      );
      return false;
    } catch (e) {
      if (!_currentOperation(operation)) return false;
      _showError(chatError(e, action: appL10n.stateChatUndoFailed));
      return false;
    }
    if (!_currentOperation(operation)) return false;
    _pending = List.unmodifiable(_pending.where((p) => p.requestId != prompt.requestId));
    _publish();
    return true;
  }

  Future<void> respond(ApprovalRequest request, ApprovalDecision decision) async {
    final scope = _approvalScope;
    try {
      await _client?.respondApproval(request, decision);
    } catch (e) {
      if (!ref.mounted || !identical(scope, _approvalScope)) return;
      _showError(chatError(e, action: appL10n.stateChatApprovalFailed));
    }
  }

  Future<bool> answer(UserQuestionRequest request, List<QuestionAnswer> answers) async {
    final scope = _approvalScope;
    try {
      await _client?.answerQuestion(request, answers);
      return true;
    } catch (e) {
      if (!ref.mounted || !identical(scope, _approvalScope)) return false;
      _showError(chatError(e, action: appL10n.stateChatAnswerFailed));
      return false;
    }
  }

  Future<bool> rejectQuestion(UserQuestionRequest request) async {
    final client = _client;
    if (client == null) return false;
    final scope = _approvalScope;
    try {
      await client.rejectQuestion(
        request,
        code: 'ASK_CANCELLED',
        message: 'The user declined to answer this question.',
      );
      return true;
    } catch (e) {
      if (ref.mounted && identical(scope, _approvalScope)) {
        _showError(chatError(e, action: appL10n.stateChatAnswerFailed));
      }
      return false;
    }
  }

  Future<bool> setModel(ModelSelection selection) async {
    final owner = ref;
    if (!owner.mounted) return false;
    final client = _client;
    if (client == null) return false;
    final generation = client.mux.generation;
    final attempt = Object();
    _modelChange = attempt;
    bool current() =>
        owner.mounted &&
        identical(ref, owner) &&
        identical(_client, client) &&
        identical(client.mux.generation, generation) &&
        identical(_modelChange, attempt);
    final previous = _model;
    _model = selection;
    state = state.copyWith(model: selection);
    try {
      if (!current()) return false;
      final result = await client.setModelResult(
        sessionId,
        provider: selection.provider,
        model: selection.model,
        reasoningEffort: selection.reasoningEffort,
      );
      if (!current()) return false;
      _model = result.selected;
      switch (result.defaultSave?.status) {
        case ModelDefaultSaveStatus.failed:
          _defaultModelSaveFailed = true;
        case ModelDefaultSaveStatus.saved || ModelDefaultSaveStatus.skipped:
          _defaultModelSaveFailed = false;
        case ModelDefaultSaveStatus.unknown || null:
          break;
      }
      state = state.copyWith(model: result.selected, defaultModelSaveFailed: _defaultModelSaveFailed);
      ref.invalidate(modelCatalogProvider);
      return current();
    } catch (e) {
      if (!current()) return false;
      _model = previous;
      final failure = chatError(e, action: appL10n.stateChatModelSwitchFailed);
      state = ChatState(
        items: state.items,
        running: state.running,
        streamLost: state.streamLost,
        syncing: state.syncing,
        resyncing: state.resyncing,
        stopping: state.stopping,
        title: state.title,
        approvals: state.approvals,
        questions: state.questions,
        hasMoreHistory: state.hasMoreHistory,
        loading: state.loading,
        loadingOlder: state.loadingOlder,
        error: failure.text,
        errorDetail: failure.detail,
        syncError: state.syncError,
        defaultModelSaveFailed: _defaultModelSaveFailed,
        connection: state.connection,
        model: previous,
        pending: state.pending,
        autoApprove: state.autoApprove,
        autoAnswered: state.autoAnswered,
        commands: state.commands,
        turns: state.turns,
        todos: state.todos,
        goal: state.goal,
        conversationContinuation: state.conversationContinuation,
        clockSkew: state.clockSkew,
      );
      return false;
    } finally {
      if (identical(_modelChange, attempt)) _modelChange = null;
    }
  }

  Future<void> loadOlder() async {
    final client = _client;
    final oldest = _transcript.oldestSeq;
    if (client == null || oldest == null || !_transcript.hasMoreHistory || state.loadingOlder) {
      return;
    }
    final owner = ref;
    final generation = client.mux.generation;
    final request = _historyRead = Object();
    bool current() =>
        owner.mounted &&
        identical(_historyRead, request) &&
        identical(_client, client) &&
        identical(client.mux.generation, generation);
    state = state.copyWith(loadingOlder: true);
    try {
      final page = await client.history(
        sessionId,
        throughSeq: _transcript.newestSeq ?? oldest,
        beforeSeq: oldest,
        maxMessages: 500,
        turnWindow: const TurnWindow(50, 2),
      );
      if (!current()) return;
      _transcript.prependHistory(page);
      _dropEchoed(page.events);
      _transcript.events.forEach(_applyCommandEvent);
      _historyRead = null;
      state = state.copyWith(loadingOlder: false);
      _publish();
    } catch (e) {
      if (!current()) return;
      _historyRead = null;
      final failure = chatError(e, action: appL10n.stateChatHistoryFailed);
      state = state.copyWith(loadingOlder: false, error: failure.text, errorDetail: failure.detail);
    }
  }

  void dismissError() => state = state.copyWith(clearError: true);

  void dismissDefaultModelSaveWarning() {
    _defaultModelSaveFailed = false;
    state = state.copyWith(defaultModelSaveFailed: false);
  }


  void reportError(String message) => state = state.copyWith(error: message);

  void _showError(ChatError failure) => state = state.copyWith(error: failure.text, errorDetail: failure.detail);

  (int?, int?)? _lookupKey;
  final Map<int, int?> _branchPoints = {};
  final Map<int, String?> _replyIds = {};
  final Map<int, String?> _userIds = {};

  void _checkLookups() {
    final key = (_transcript.oldestSeq, _transcript.newestSeq);
    if (key == _lookupKey) return;
    _lookupKey = key;
    _branchPoints.clear();
    _replyIds.clear();
    _userIds.clear();
  }

  int? branchPointAfter(AssistantChatItem item) {
    final seq = item.seq;
    if (seq == null || item.streaming) return null;
    _checkLookups();
    return _branchPoints.putIfAbsent(seq, () => forkPointAfterReply(_transcript.eventsFrom(seq), seq));
  }

  String? replyMessageId(AssistantChatItem item) {
    final seq = item.seq;
    if (seq == null || item.streaming) return null;
    _checkLookups();
    return _replyIds.putIfAbsent(seq, () {
      for (final event in _transcript.eventsFrom(seq)) {
        if (event.seq == seq) {
          final id = event is AssistantMessageEvent ? event.message.id : '';
          return id.isEmpty ? null : id;
        }
        if (event.seq > seq) break;
      }
      return null;
    });
  }

  String? userMessageId(UserChatItem item) {
    final seq = item.seq;
    _checkLookups();
    return _userIds.putIfAbsent(seq, () {
      for (final event in _transcript.eventsFrom(seq)) {
        if (event.seq == seq) {
          final id = event is UserMessageEvent ? event.message.id : '';
          return id.isEmpty ? null : id;
        }
        if (event.seq > seq) break;
      }
      return null;
    });
  }

  Future<ForkOutcome?> branchAfter(AssistantChatItem item) async {
    final cut = branchPointAfter(item);
    if (cut == null) {
      state = state.copyWith(error: appL10n.stateChatBranchLastReply);
      return null;
    }
    return _forkAt(cut);
  }

  Future<ForkOutcome?> forkBeforePrompt(UserChatItem item, {String? action}) async {
    final client = _client;
    if (client == null) return null;
    final operation = _ChatOperation(ref, client, _syncScope);
    if (!_currentOperation(operation)) return null;
    var cut = forkPointBeforePrompt(_transcript.events, item.seq);
    if (cut == null && item.seq > 0) {
      try {
        final page = await client.history(sessionId, throughSeq: item.seq - 1, turnWindow: const TurnWindow(4, 2));
        if (!_currentOperation(operation)) return null;
        cut = forkPointBeforePrompt(page.events, item.seq);
      } catch (e) {
        if (!_currentOperation(operation)) return null;
        _showError(chatError(e, action: appL10n.stateChatEarlierHistoryFailed));
        return null;
      }
    }
    if (cut == null) {
      state = state.copyWith(error: appL10n.stateChatNoEarlierHistory);
      return null;
    }
    return _forkAt(cut, action: action, operation: operation, bumpTitle: false);
  }

  Future<ForkOutcome?> _forkAt(int cut, {String? action, _ChatOperation? operation, bool bumpTitle = true}) async {
    final client = operation?.client ?? _client;
    if (client == null) return null;
    final owner = operation ?? _ChatOperation(ref, client, _syncScope);
    if (!_currentOperation(owner)) return null;
    try {
      final outcome = await client.forkAt(sessionId, cut, sourceTitle: state.title, bumpTitle: bumpTitle);
      return _currentOperation(owner) ? outcome : null;
    } catch (e) {
      if (!_currentOperation(owner)) return null;
      _showError(chatError(e, action: action ?? appL10n.stateChatBranchFailed));
    }
    return null;
  }
}

class CommandLog {
  final _byId = <String, CommandNotice>{};
  List<CommandNotice>? _view;

  CommandNotice? operator [](String id) => _byId[id];

  void operator []=(String id, CommandNotice notice) {
    _byId[id] = notice;
    _view = null;
  }

  void remove(String id) {
    if (_byId.remove(id) != null) _view = null;
  }

  void removeWhere(bool Function(String id, CommandNotice notice) test) {
    final before = _byId.length;
    _byId.removeWhere(test);
    if (_byId.length != before) _view = null;
  }

  void apply(SessionLogEvent event) {
    final id = event.data['commandId'];
    if (id is! String) return;
    switch (event.type) {
      case 'command/run':
        final name = event.data['name'];
        final args = event.data['args'];
        final existing = _byId[id];
        this[id] = existing == null
            ? CommandNotice(
                id: id,
                name: name is String ? name : '',
                args: args is String ? args : null,
                seq: event.seq,
              )
            : existing.copyWith(name: name is String ? name : null, args: args is String ? args : null, seq: event.seq);
      case 'command/done':
        final existing = _byId[id];
        if (existing == null) return;
        final text = event.data['text'];
        this[id] = existing.copyWith(
          done: true,
          success: event.data['kind'] == 'success',
          text: text is String ? text : null,
        );
    }
  }

  List<CommandNotice> get view {
    if (_view case final view?) return view;
    if (_byId.isEmpty) return _view = const [];
    final durable = [
      for (final c in _byId.values)
        if (c.seq != null) c,
    ]..sort((a, b) => a.seq!.compareTo(b.seq!));
    return _view = List.unmodifiable([
      ...durable,
      for (final c in _byId.values)
        if (c.seq == null) c,
    ]);
  }
}

class _ChatOperation {
  _ChatOperation(this.ref, this.client, this.syncScope) : generation = client.mux.generation;

  final Ref ref;
  final DshClient client;
  final MuxGeneration? generation;
  final Object syncScope;
  int? stopAttempt;
}

class _ObsoleteChatOperation implements Exception {
  const _ObsoleteChatOperation();
}

class _UploadFailed implements Exception {
  const _UploadFailed(this.cause);
  final Object cause;
}

final _random = Random.secure();

String _requestId() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

final chatProvider = NotifierProvider.autoDispose.family<ChatController, ChatState, String>(ChatController.new);
