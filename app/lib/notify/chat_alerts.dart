import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';

import '../diagnostics/secret_mask.dart';
import '../feel/feel.dart';
import '../l10n/host_text.dart';
import '../l10n/l10n.dart';
import '../media/media_format.dart' show chatTitleShown;
import '../state/hosts_state.dart';
import '../state/turn_failure_text.dart';

enum AlertKind {
  done,

  failed,

  stopped,

  approval,

  question;

  bool get attention => this == approval || this == question;

  void feel() => switch (this) {
    done => Feel.moment(Haptic.success, Cue.done),
    failed => Feel.moment(Haptic.error, Cue.error),
    approval => Feel.moment(Haptic.approval, Cue.approval),
    question => Feel.moment(Haptic.question, Cue.question),
    stopped => Feel.moment(Haptic.stopped, Cue.stopped),
  };

  String get publicText => switch (this) {
    done => appL10n.stateAlertPublicDone,
    failed => appL10n.stateAlertPublicFailed,
    stopped => appL10n.stateAlertPublicStopped,
    approval => appL10n.stateAlertPublicApproval,
    question => appL10n.stateAlertPublicQuestion,
  };
}

class ChatAlert {
  const ChatAlert({
    required this.host,
    required this.sessionId,
    required this.kind,
    required this.key,
    required this.title,
    required this.text,
    this.eventId,
    this.canApprove = false,
    this.fullText,
    this.turnEndKind,
    this.cancelCause,
    this.petText,
    this.petToken,
    this.choices,
    this.reply,
    this.endSeq,
    this.turn,
    this.sourceSessionId,
  });

  final HostRef host;

  final String sessionId;
  final AlertKind kind;

  final String key;

  final String title;

  final String text;
  final String? eventId;

  final bool canApprove;

  final String? fullText;

  final String? turnEndKind;

  final String? cancelCause;

  final String? petText;

  final int? petToken;

  final List<String>? choices;

  final String? reply;

  final int? endSeq, turn;
  final String? sourceSessionId;

  @override
  String toString() => 'ChatAlert(${kind.name} $sessionId "$title" / "$text")';
}

const turnKey = 'turn';

String get untitledSession => appL10n.commonUntitledChat;

String alertTitle(String? title) {
  final t = title == null ? null : _masked(title).trim();
  return t == null || t.isEmpty ? untitledSession : chatTitleShown(t);
}

String _masked(String text) => maskSecrets(text, mark: '•').replaceAll(RegExp('•{6,}'), '••••••');

class TurnOutcome {
  const TurnOutcome({required this.seq, required this.reason, this.reply, this.title, this.turn});

  final int? turn;

  final int seq;
  final TurnEndReason reason;

  final String? reply;

  final String? title;

  AlertKind get kind => switch (reason.kind) {
    'completed' || 'max-tokens' => AlertKind.done,
    'aborted' => AlertKind.stopped,
    _ => AlertKind.failed,
  };

  String get text => _textWithFlatReply(reason.kind == 'completed' ? _flatSnippet(reply) : null);

  String _textWithFlatReply(String? flatReply) {
    switch (reason.kind) {
      case 'completed':
        final preview = _clipSnippet(flatReply, 120);
        return preview == null ? appL10n.stateAlertTurnDone : appL10n.stateAlertCompletedReply(preview);
      case 'max-tokens':
        return appL10n.stateAlertOutputLimit;
      case 'aborted':
        return appL10n.commonStopped;
      case 'blocked':
        return appL10n.stateAlertTurnBlocked;
      case 'interrupted':
        return appL10n.stateAlertEngineRestarted;
      default:
        final code = reason.error?.code;
        if (code == 'MISSING_CREDENTIAL') return appL10n.stateAlertMissingKey;
        final text = turnFailureText(code, message: reason.error?.message);
        return text == turnFailureText(null) ? appL10n.stateAlertTurnFailed : appL10n.stateAlertErrorDetail(text);
    }
  }

  String? _fullTextWithFlatReply(String? flatReply) {
    switch (reason.kind) {
      case 'completed':
        final preview = _clipSnippet(flatReply, 360);
        return preview == null ? null : appL10n.stateAlertCompletedReply(preview);
      case 'error':
        final base = _textWithFlatReply(null);
        final detail = snippet(reason.error?.message, max: 240);
        if (detail == null || base.contains(detail)) return base;
        return '$base\n$detail';
      case 'blocked' || 'interrupted':
        return _textWithFlatReply(null);
      default:
        return null;
    }
  }
}

String? snippet(String? text, {int max = 120}) => _clipSnippet(_flatSnippet(text), max);

String? _flatSnippet(String? text) {
  if (text == null) return null;
  final flat = _masked(text)
      .replaceAll(RegExp(r'```[a-zA-Z0-9_-]*'), ' ')
      .replaceAll(RegExp(r'^\s{0,3}(#{1,6}|>|[-*+]|\d+\.)\s+', multiLine: true), '')
      .replaceAll(RegExp(r'\*\*|__|`'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return flat.isEmpty ? null : flat;
}

String? _clipSnippet(String? flat, int max) {
  if (flat == null || flat.length <= max) return flat;
  final chars = flat.runes.take(max + 1).toList();
  if (chars.length <= max) return flat;
  return '${String.fromCharCodes(chars, 0, max).trimRight()}…';
}

String approvalText(ApprovalRequest request) {
  final action = switch (request.toolName) {
    'bash' || 'pwsh' => appL10n.stateRunCommand,
    'write' => appL10n.stateWriteFile,
    'edit' || 'str_replace_editor' => appL10n.stateEditFile,
    'web_fetch' => appL10n.stateOpenPage,
    'web_search' => appL10n.stateWebSearch,
    final name => appL10n.stateAlertUseTool(name),
  };
  final reason = snippet(
    localizedHostText(request.displayReason, locale: AppLocale.current.toLanguageTag(), fallback: request.reason),
    max: 90,
  );
  return reason == null ? appL10n.stateAlertApprovalAction(action) : appL10n.stateAlertApprovalReason(action, reason);
}

({String text, String fullText})? approvalPreview(ApprovalRequest request, ToolCallPart? call) {
  if (call == null || request.callId != call.id || request.toolName != call.name) return null;
  final args = call.decodedArguments;
  if (args == null) return null;
  final (describe, raw) = switch (call.name) {
    'bash' || 'pwsh' => (appL10n.stateAlertPreviewRun, args['command']),
    'write' => (appL10n.stateAlertPreviewWrite, args['file_path'] ?? args['path']),
    'edit' || 'str_replace_editor' => (appL10n.stateAlertPreviewEdit, args['file_path'] ?? args['path']),
    'web_fetch' => (appL10n.stateAlertPreviewOpen, args['url']),
    _ => (appL10n.stateAlertPreviewUse, null),
  };
  if (raw is! String || raw.trim().isEmpty) return null;
  final first = raw.trim().split('\n').first;
  final paragraph = raw.trim().split(RegExp(r'\n\s*\n')).first;
  return (text: snippet(describe(first), max: 89)!, fullText: snippet(describe(paragraph), max: 4096)!);
}

String questionText(UserQuestionRequest request) {
  final first = request.questions.isEmpty ? null : snippet(request.questions.first.question, max: 90);
  if (first == null) return appL10n.stateAlertQuestion;
  return request.questions.length > 1
      ? appL10n.stateAlertQuestions(first, request.questions.length)
      : appL10n.stateAlertQuestionText(first);
}

String? phoneApprovalPreview(ApprovalRequest request, ToolCallPart? call) {
  if (call == null ||
      request.callId != call.id ||
      request.toolName != call.name ||
      !RegExp(r'^[A-Za-z0-9_.:-]{1,160}$').hasMatch(call.name) ||
      call.arguments.length > 3072) {
    return null;
  }
  final args = call.decodedArguments;
  if (args == null) return null;
  final raw = '${call.name}\n${jsonEncode(args)}';
  if (_masked(raw) != raw) return null;
  final text = raw.replaceAllMapped(
    RegExp('[\\u061c\\u200b-\\u200f\\u202a-\\u202e\\u2066-\\u2069]'),
    (m) => '\\u${m[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
  );
  return text.length <= 4096 ? text : null;
}

const petApprovalMax = 120;

String? petApprovalText(ApprovalRequest request, ToolCallPart? call) {
  if (call == null || request.callId != call.id || request.toolName != call.name) return null;
  final args = call.decodedArguments;
  if (args == null) return null;
  if (!const {'bash', 'pwsh', 'write', 'edit', 'str_replace_editor', 'web_fetch'}.contains(call.name)) return null;
  final text = '${call.name} ${jsonEncode(args)}';
  if (text.runes.elementAtOrNull(petApprovalMax) != null ||
      text.contains(RegExp('[\\u061c\\u200b-\\u200f\\u202a-\\u202e\\u2066-\\u2069]')) ||
      _masked(text) != text) {
    return null;
  }
  return text;
}

List<String>? petChoices(UserQuestionRequest request) {
  if (request.questions.length != 1) return null;
  final q = request.questions.single;
  if (q.question.trim().isEmpty ||
      q.question.runes.length > petApprovalMax ||
      _masked(q.question) != q.question ||
      q.question.contains(RegExp('[\\u061c\\u200b-\\u200f\\u202a-\\u202e\\u2066-\\u2069]'))) {
    return null;
  }
  if (q.multiSelect || q.intent != null || (q.detail?.trim().isNotEmpty ?? false)) return null;
  if (q.options.isEmpty || q.options.length > 3 || q.options.any((o) => o.description?.trim().isNotEmpty ?? false)) {
    return null;
  }
  final labels = [for (final o in q.options) o.label];
  final fits = labels.every(
    (l) =>
        l.isNotEmpty &&
        l.trim() == l &&
        !l.contains(RegExp('[\\r\\n\\t\\u061c\\u200b-\\u200f\\u202a-\\u202e\\u2066-\\u2069]')) &&
        _masked(l) == l &&
        l.runes.length <= 24,
  );
  return fits && labels.toSet().length == labels.length ? labels : null;
}


abstract class AlertSource {
  Stream<HostEvent> get events;

  List<HostEvent> get pendingRequests;

  bool get connected;

  Future<List<SessionSummary>> listSessions();

  Future<TurnOutcome?> lastTurn(String sessionId);

  Future<ToolCallPart?> approvalCall(ApprovalRequest request);
}

class DshAlertSource implements AlertSource {
  DshAlertSource(this.client);

  final DshClient client;

  @override
  Stream<HostEvent> get events =>
      client.mux.hostEventReceipts.where((receipt) => receipt.provenance.current).map((receipt) => receipt.event);

  MuxEventProvenance? provenance(HostEvent event) => client.mux.provenanceFor(event);

  @override
  List<HostEvent> get pendingRequests => client.mux.pendingRequests;

  @override
  bool get connected => client.mux.generation != null;

  @override
  Future<List<SessionSummary>> listSessions() => client.listSessions();

  @override
  Future<ToolCallPart?> approvalCall(ApprovalRequest request) async {
    if (request.callId == null) return null;
    final projections = await client.projections(request.sessionId);
    if (projections == null || projections.asOfSeq < 0) return null;
    final page = await client.history(request.sessionId, throughSeq: projections.asOfSeq, maxMessages: 4);
    for (final event in page.events.reversed) {
      if (event is ToolCallEvent && event.callId == request.callId) {
        return ToolCallPart(id: event.callId, name: event.name, arguments: event.arguments);
      }
      if (event is AssistantMessageEvent) {
        for (final part in event.message.toolCalls) {
          if (part.id == request.callId) return part;
        }
      }
    }
    return null;
  }

  @override
  Future<TurnOutcome?> lastTurn(String sessionId) async {
    final projections = await client.projections(sessionId);
    if (projections == null || projections.asOfSeq < 0) return null;
    final page = await client.history(sessionId, throughSeq: projections.asOfSeq, maxMessages: 1);
    final outcome = outcomeFromEvents(page.events, title: projections.title);
    if (outcome != null || page.events.isEmpty) return outcome;
    final wider = await client.history(sessionId, throughSeq: projections.asOfSeq, maxMessages: 4);
    return outcomeFromEvents(wider.events, title: projections.title);
  }
}

TurnOutcome? outcomeFromEvents(List<SessionLogEvent> events, {String? title}) {
  TurnEndedEvent? end;
  String? reply;
  for (final event in events) {
    switch (event) {
      case TurnEndedEvent():
        end = event;
      case AssistantMessageEvent(:final message):
        final text = message.text;
        if (text.trim().isNotEmpty) reply = text;
      case TurnStartedEvent():
        end = null;
        reply = null;
      default:
        break;
    }
  }
  if (end == null) return null;
  return TurnOutcome(seq: end.seq, reason: end.reason, reply: reply, title: title, turn: end.turn);
}

class _RequestScope {
  _RequestScope(this.sourceSessionId, this.kind, this.provenance);
  final String sourceSessionId;
  final AlertKind kind;
  final MuxEventProvenance? provenance;
  static int _next = 0;
  final int petToken = ++_next;
}

typedef _AlertSession = ({String? title, bool isSubagent, String? parentSessionId});

_AlertSession _alertSession(SessionSummary session) =>
    (title: session.title, isSubagent: session.isSubagent, parentSessionId: session.parentSessionId);

class HostAlertTracker {
  HostAlertTracker({
    required this.host,
    required this.source,
    required this.onAlert,
    required this.onWithdraw,
    required this.onSessionGone,
    this.skipApproval,
    this.onReannounce,
    this.onRequestEpochChanged,
    this.onRunningEdge,
    this.announceDelay = const Duration(milliseconds: 800),
    this.reconcileDelay = const Duration(seconds: 3),
    this.retryDelays = const [
      Duration(milliseconds: 250),
      Duration(milliseconds: 1500),
      Duration(milliseconds: 4000),
    ],
  });

  final HostRef host;
  final AlertSource source;
  final void Function(ChatAlert alert) onAlert;

  final void Function(HostRef host, String sessionId, String key) onWithdraw;
  final void Function(HostRef host, String sessionId) onSessionGone;

  final bool Function(String sessionId)? skipApproval;

  final void Function(ChatAlert alert)? onReannounce;
  final void Function(HostRef host)? onRequestEpochChanged;
  final void Function(String sessionId)? onRunningEdge;
  final Duration announceDelay;

  final Duration reconcileDelay;

  final List<Duration> retryDelays;

  StreamSubscription<HostEvent>? _sub;
  Timer? _reconcile;
  bool _disposed = false;

  final Map<String, _AlertSession> _sessions = {};
  final Map<String, bool> _running = {};
  final Map<String, DateTime> _lastUpdatedAt = {};
  bool _seeded = false;
  final Set<String> _awaitingTurn = {};
  final Map<Timer, Completer<bool>> _retryTimers = {};
  MuxEventProvenance? _readyProvenance;
  final Map<String, int> _statusRevision = {};
  final Set<String> _pendingIdle = {};
  int _revision = 0;
  int _generation = 0;

  final Map<String, String> _requests = {};

  final Map<String, ApprovalRequest> _approvals = {};
  final Map<String, _RequestScope> _requestScopes = {};
  final Map<String, ({ApprovalRequest request, String text})> _phoneApprovals = {};
  final Map<String, ChatAlert> _requestAlerts = {};

  final Set<String> _petApprovals = {};

  final Map<String, UserQuestionRequest> _questions = {};
  Set<String> _stale = const {};

  ApprovalRequest? approvalFor(String eventId) => requestScope(eventId) == null ? null : _approvals[eventId];

  ApprovalRequest? petApprovalFor(String eventId) => _petApprovals.contains(eventId) ? approvalFor(eventId) : null;

  UserQuestionRequest? questionFor(String eventId) => requestScope(eventId) == null ? null : _questions[eventId];

  bool petRequestMatches(String eventId, String sessionId, int token) =>
      requestScope(eventId) != null && _requests[eventId] == sessionId && _requestScopes[eventId]?.petToken == token;

  Object? requestScope(String eventId) {
    final scope = _requestScopes[eventId];
    return _disposed ||
            !source.connected ||
            _stale.contains(eventId) ||
            (scope?.provenance != null && !scope!.provenance!.current)
        ? null
        : scope;
  }

  ({ApprovalRequest request, String text})? phoneApprovalFor(String eventId) =>
      requestScope(eventId) == null ? null : _phoneApprovals[eventId];

  Iterable<ChatAlert> get pendingAlerts =>
      _requestAlerts.entries.where((entry) => requestScope(entry.key) != null).map((entry) => entry.value);

  final Set<String> _turnsSeen = {};
  Future<void>? _listing;

  void start() {
    _sub = source.events.listen(_onEvent, onError: (_) {});
    for (final pending in source.pendingRequests) {
      _onEvent(pending);
    }
    if (source.connected) unawaited(_resync(seedOnly: true));
  }

  void markPromptActivity(String sessionId) {
    if (_disposed) return;
    _awaitingTurn.add(sessionId);
  }

  void _cancelRetryTimers() {
    for (final MapEntry(key: timer, value: completer) in [..._retryTimers.entries]) {
      timer.cancel();
      if (!completer.isCompleted) completer.complete(false);
    }
    _retryTimers.clear();
  }

  Future<bool> _waitRetry(Duration delay, bool Function() stillCurrent) {
    final completer = Completer<bool>();
    late final Timer timer;
    timer = Timer(delay, () {
      _retryTimers.remove(timer);
      if (!completer.isCompleted) completer.complete(stillCurrent());
    });
    _retryTimers[timer] = completer;
    return completer.future;
  }

  Future<void> dispose() async {
    _disposed = true;
    _reconcile?.cancel();
    _cancelRetryTimers();
    await _sub?.cancel();
  }

  void _onEvent(HostEvent event) {
    if (_disposed) return;
    final actual = source;
    final provenance = actual is DshAlertSource ? actual.provenance(event) : null;
    if (actual is DshAlertSource && (provenance == null || !provenance.current)) return;
    switch (event) {
      case HostReadyEvent():
        _cancelRetryTimers();
        _generation++;
        _readyProvenance = provenance;
        _requestScopes.clear();
        _phoneApprovals.clear();
        _approvals.clear();
        _petApprovals.clear();
        _questions.clear();
        _requestAlerts.clear();
        onRequestEpochChanged?.call(host);
        _stale = {..._requests.keys};
        _reconcile?.cancel();
        _reconcile = Timer(reconcileDelay, _dropStale);
        unawaited(_resync());
      case ApprovalRequestedEvent(:final request):
        _onRequest(
          request.eventId,
          request.sessionId,
          AlertKind.approval,
          approvalText(request),
          approval: request,
          provenance: provenance,
        );
      case UserQuestionRequestedEvent(:final request):
        _onRequest(
          request.eventId,
          request.sessionId,
          AlertKind.question,
          questionText(request),
          question: request,
          provenance: provenance,
        );
      case HostRequestCancelledEvent(:final eventId):
        _approvals.remove(eventId);
        _requestScopes.remove(eventId);
        _phoneApprovals.remove(eventId);
        _petApprovals.remove(eventId);
        _questions.remove(eventId);
        _requestAlerts.remove(eventId);
        final session = _requests.remove(eventId);
        if (session != null) onWithdraw(host, session, eventId);
      case SessionStatusEvent(:final sessionId, :final running):
        final was = _running[sessionId];
        _running[sessionId] = running;
        final awaiting = !running && _awaitingTurn.remove(sessionId);
        if (running) {
          _awaitingTurn.remove(sessionId);
          onRunningEdge?.call(sessionId);
        }
        if (running || was != false || awaiting) _statusRevision[sessionId] = ++_revision;
        if (running) _pendingIdle.remove(sessionId);
        if (!running && (was != false || awaiting)) {
          _pendingIdle.add(sessionId);
          unawaited(_onIdle(sessionId, provenance: provenance));
        }
      case SessionAddedEvent(:final summary):
        _sessions[summary.sessionId] = _alertSession(summary);
        _lastUpdatedAt[summary.sessionId] = summary.updatedAt;
      case SessionRemovedEvent(:final sessionId):
        _sessions.remove(sessionId);
        _running.remove(sessionId);
        _lastUpdatedAt.remove(sessionId);
        _awaitingTurn.remove(sessionId);
        _statusRevision[sessionId] = ++_revision;
        _pendingIdle.remove(sessionId);
        _requests.removeWhere((_, s) => s == sessionId);
        _approvals.removeWhere((id, _) => !_requests.containsKey(id));
        _requestScopes.removeWhere((id, _) => !_requests.containsKey(id));
        _phoneApprovals.removeWhere((id, _) => !_requests.containsKey(id));
        _petApprovals.removeWhere((id) => !_requests.containsKey(id));
        _questions.removeWhere((id, _) => !_requests.containsKey(id));
        _requestAlerts.removeWhere((id, _) => !_requests.containsKey(id));
        onSessionGone(host, sessionId);
      default:
        break;
    }
  }

  void _dropStale() {
    for (final id in _stale) {
      _approvals.remove(id);
      _requestScopes.remove(id);
      _phoneApprovals.remove(id);
      _petApprovals.remove(id);
      _questions.remove(id);
      _requestAlerts.remove(id);
      final session = _requests.remove(id);
      if (session != null) onWithdraw(host, session, id);
    }
    _stale = const {};
  }

  void _onRequest(
    String eventId,
    String agentId,
    AlertKind kind,
    String text, {
    ApprovalRequest? approval,
    UserQuestionRequest? question,
    MuxEventProvenance? provenance,
  }) {
    _stale = _stale.difference({eventId});
    if (_requestScopes.containsKey(eventId)) return;
    final reannounce = _requests.containsKey(eventId);
    final scope = _requestScopes[eventId] = _RequestScope(agentId, kind, provenance);
    bool current() =>
        !_disposed &&
        source.connected &&
        identical(_requestScopes[eventId], scope) &&
        (provenance == null || provenance.current);
    _requests[eventId] = agentId;
    unawaited(() async {
      if (announceDelay > Duration.zero) await Future<void>.delayed(announceDelay);
      final root = await _rootOf(agentId);
      if (!current()) return;
      if (kind == AlertKind.approval && (skipApproval?.call(agentId) ?? false)) return;
      _requests[eventId] = root;
      ({String text, String fullText})? preview;
      String? petText;
      if (approval != null) {
        try {
          final call = await source.approvalCall(approval).timeout(const Duration(seconds: 3));
          if (!current()) return;
          preview = approvalPreview(approval, call);
          if (preview != null) petText = petApprovalText(approval, call);
          final phoneText = phoneApprovalPreview(approval, call);
          if (phoneText != null) _phoneApprovals[eventId] = (request: approval, text: phoneText);
        } catch (_) {
        }
        if (!current()) return;
        if (preview != null) _approvals[eventId] = approval;
        if (petText != null) _petApprovals.add(eventId);
      }
      List<String>? choices;
      if (question != null) {
        _questions[eventId] = question;
        final first = question.questions.firstOrNull?.question;
        petText = snippet(first, max: petApprovalMax);
        if (petText != null && petText == snippet(first, max: 1 << 20)) choices = petChoices(question);
      }
      final alert = ChatAlert(
        host: host,
        sessionId: root,
        kind: kind,
        key: eventId,
        title: alertTitle(_sessions[root]?.title),
        text: preview?.text ?? text,
        fullText: preview?.fullText,
        canApprove: preview != null,
        eventId: eventId,
        petText: petText,
        petToken: scope.petToken,
        choices: choices,
        sourceSessionId: agentId,
      );
      _requestAlerts[eventId] = alert;
      if (!current()) return;
      (reannounce ? onReannounce : onAlert)?.call(alert);
    }());
  }

  Future<void> _onIdle(String sessionId, {MuxEventProvenance? provenance}) async {
    final revision = _statusRevision[sessionId];
    final generation = _generation;
    bool current() =>
        !_disposed &&
        source.connected &&
        _generation == generation &&
        _running[sessionId] == false &&
        _statusRevision[sessionId] == revision &&
        (provenance == null || provenance.current);
    final info = await _info(sessionId);
    if (!current()) return;
    if (info?.isSubagent ?? false) {
      _pendingIdle.remove(sessionId);
      return;
    }
    TurnOutcome? outcome;
    for (var attempt = 0; attempt <= retryDelays.length; attempt++) {
      if (!current()) return;
      try {
        outcome = await source.lastTurn(sessionId).timeout(const Duration(seconds: 3));
        break;
      } catch (error) {
        final retryable =
            error is TimeoutException ||
            error is DshTransportException ||
            error is DshCarrierLostException ||
            error is DshProtocolException ||
            error is DshHttpException && (error.statusCode >= 500 || error.statusCode == 408 || error.statusCode == 429) ||
            error is DshRemoteException && (error.code == 'gateway/internal' || error.details['retryable'] == true);
        if (!current()) return;
        if (!retryable) {
          _pendingIdle.remove(sessionId);
          return;
        }
        if (attempt == retryDelays.length) return;
        if (!await _waitRetry(retryDelays[attempt], current)) return;
      }
    }
    if (!current()) return;
    _pendingIdle.remove(sessionId);
    if (outcome == null) return;
    if (!_turnsSeen.add('$sessionId@${outcome.seq}')) return;
    final title = alertTitle(outcome.title ?? info?.title);
    final reply = outcome.kind == AlertKind.done ? _flatSnippet(outcome.reply) : null;
    final alert = ChatAlert(
      host: host,
      sessionId: sessionId,
      kind: outcome.kind,
      key: turnKey,
      title: title,
      text: outcome._textWithFlatReply(reply),
      fullText: outcome._fullTextWithFlatReply(reply),
      turnEndKind: outcome.reason.kind,
      cancelCause: outcome.reason.cancelCause,
      reply: _clipSnippet(reply, 200),
      endSeq: outcome.seq,
      turn: outcome.turn,
      sourceSessionId: sessionId,
    );
    if (!current()) return;
    onAlert(alert);
  }

  Future<void> _resync({bool seedOnly = false}) async {
    final revision = _revision;
    final generation = _generation;
    final provenance = _readyProvenance;
    final List<SessionSummary> list;
    try {
      list = await source.listSessions();
    } catch (_) {
      return;
    }
    if (_disposed || generation != _generation) return;
    final missed = <String>[];
    for (final s in list) {
      if ((_statusRevision[s.sessionId] ?? 0) > revision) continue;
      final prevUpdatedAt = _lastUpdatedAt[s.sessionId];
      _lastUpdatedAt[s.sessionId] = s.updatedAt;
      _sessions[s.sessionId] = _alertSession(s);
      final updatedWhileAway =
          !seedOnly &&
          !s.running &&
          !s.isSubagent &&
          !s.blank &&
          (prevUpdatedAt != null ? s.updatedAt.isAfter(prevUpdatedAt) : _seeded);
      final awaiting = !seedOnly && !s.running && _awaitingTurn.remove(s.sessionId);
      if (!seedOnly &&
          !s.running &&
          (_running[s.sessionId] == true || _pendingIdle.contains(s.sessionId) || awaiting || updatedWhileAway)) {
        missed.add(s.sessionId);
      }
      _running[s.sessionId] = s.running;
      _statusRevision[s.sessionId] = ++_revision;
      if (s.running) {
        _pendingIdle.remove(s.sessionId);
        _awaitingTurn.remove(s.sessionId);
      }
    }
    _seeded = true;
    for (final id in missed) {
      _pendingIdle.add(id);
      unawaited(_onIdle(id, provenance: provenance));
    }
  }

  Future<_AlertSession?> _info(String sessionId) async {
    final known = _sessions[sessionId];
    if (known != null) return known;
    _listing ??= () async {
      try {
        for (final s in await source.listSessions()) {
          _sessions[s.sessionId] = _alertSession(s);
          _lastUpdatedAt.putIfAbsent(s.sessionId, () => s.updatedAt);
          _running.putIfAbsent(s.sessionId, () => s.running);
        }
      } catch (_) {
      }
    }();
    await _listing;
    _listing = null;
    return _sessions[sessionId];
  }

  Future<String> _rootOf(String sessionId) async {
    var id = sessionId;
    for (var depth = 0; depth < 8; depth++) {
      final info = await _info(id);
      final parent = info?.parentSessionId;
      if (info == null || !info.isSubagent || parent == null || parent.isEmpty) return id;
      id = parent;
    }
    return id;
  }
}
