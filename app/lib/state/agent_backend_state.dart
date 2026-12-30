import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException;
import 'dart:math';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import '../share_code/image_shrink.dart';

import 'agent_backends_scan_state.dart';
import 'agent_known_state.dart';
import 'agent_settings_state.dart';
import 'agent_transcript_cache.dart';
import 'attachments.dart' show DraftAttachment;
import 'chat_state.dart' show PendingPrompt, SendMode;
import 'connection_state.dart';
import 'host_projection.dart';
import 'hosts_state.dart';
import 'mobile_runtime.dart';
import 'sessions_state.dart';
import 'workspaces_state.dart';

export 'agent_backends_scan_state.dart'
    show AgentBackendsScanController, AgentBackendsScanState, agentBackendsScanProvider, agentScanClockProvider;

String get _lang => appL10n.localeName.startsWith('zh') ? 'zh' : 'en';

class AgentBackendChoiceController extends Notifier<String?> {
  static String keyFor(HostRef host) => 'agent_backend.${host.kind.name}.${host.id}';
  String _key = '';
  final _choices = <String, String?>{};
  int _seq = 0;

  @override
  String? build() {
    final host = ref.watch(activeHostProvider);
    final key = keyFor(host);
    _key = key;
    ++_seq;
    if (_choices.containsKey(key)) return _choices[key];
    String? initial(Map<String, dynamic> prefs) => prefs['defaultAgent'] as String?;

    final prefs = ref.read(hostPreferencesProvider);
    if (prefs == null) {
      final seq = _seq;
      var initialized = false;
      ref.listen(hostPreferencesProvider, (_, next) {
        if (next == null || seq != _seq || initialized) return;
        initialized = true;
        if (next['defaultAgent'] != null) {
          ++_seq;
          state = initial(next);
        }
      });
    } else if (prefs['defaultAgent'] != null) {
      return initial(prefs);
    }
    unawaited(_load(key, _seq));
    return null;
  }

  Future<void> _load(String key, int seq) async {
    try {
      final stored = (await SharedPreferences.getInstance()).getString(key);
      if (ref.mounted && _key == key && _seq == seq && stored != null && stored.isNotEmpty) state = stored;
    } catch (_) {}
  }

  Future<void> select(String? backendId) => replaceSelection(backendId);

  Future<void> replaceSelection(String? backendId) async {
    ++_seq;
    final key = _key;
    _choices[key] = backendId;
    state = backendId;
    if (backendId != null && key == keyFor(HostRef.local)) {
      final service = ref.read(mobileRuntimeProvider);
      if (service != null) unawaited(service.focus(backendId));
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      backendId == null ? await prefs.remove(key) : await prefs.setString(key, backendId);
    } catch (_) {}
  }
}

final agentBackendChoiceProvider = NotifierProvider<AgentBackendChoiceController, String?>(
  AgentBackendChoiceController.new,
);

class AgentBackendsRefresh extends Notifier<int> {
  @override
  int build() => 0;

  void refresh() => state++;
}

final agentBackendsRefreshProvider = NotifierProvider<AgentBackendsRefresh, int>(AgentBackendsRefresh.new);

final agentBackendsProvider = FutureProvider.autoDispose<AgentBackendsSnapshot?>((ref) {
  final client = ref.watch(chatConnectionProvider.select((c) => c?.client));
  if (client == null || !client.canReachAgentBackends) return null;
  final controller = ref.read(agentBackendsScanProvider.notifier);
  controller.ensureActivated();
  final scan = ref.watch(agentBackendsScanProvider);
  if (!scan.supported) return null;
  if (scan.snapshot != null) return scan.snapshot;
  if (scan.error != null) {
    return Future<AgentBackendsSnapshot?>.error(scan.error!, scan.stackTrace ?? StackTrace.current);
  }
  return Completer<AgentBackendsSnapshot?>().future;
}, retry: (_, _) => null);

final agentFeaturesProvider = Provider.autoDispose.family<AgentFeatures, String>(
  (ref, id) =>
      ref.watch(agentBackendsProvider).value?.backends.where((b) => b.id == id).firstOrNull?.features ??
      const AgentFeatures(),
);

final chatConnectionProvider = Provider<HostConnection?>((ref) {
  if (ref.watch(activeHostProvider.select((host) => host.isLocal))) {
    final service = ref.watch(mobileRuntimeProvider);
    if (service != null) {
      final client = DshClient(service.agents.connect());
      ref.onDispose(() => unawaited(client.close()));
      return HostConnection(client: client, isLocal: true, hasDsh: false);
    }
  }
  return ref.watch(activeConnectionProvider).value;
});

final activeAgentBackendProvider = Provider<String?>((ref) {
  final choice = ref.watch(agentBackendChoiceProvider);
  final connection = ref.watch(chatConnectionProvider);
  if (connection?.client.canReachAgentBackends != true) return null;
  final snapshot = ref.watch(agentBackendsProvider).value;
  final installed = snapshot == null ? ref.watch(knownAgentsProvider) : knownAgentsFromBackends(snapshot.backends);
  if (choice != null &&
      (snapshot == null || snapshot.backends.any((b) => b.id == choice && (b.available || b.isChecking)))) {
    return choice;
  }
  return installed.where((a) => !a.signInMissing).firstOrNull?.id ?? installed.firstOrNull?.id;
});

final sessionEntryProvider = Provider.autoDispose<void>((ref) {
  HostRef? host;
  String? pending;
  void open() {
    final id = pending;
    if (id == null || !ref.mounted || ref.read(activeHostProvider) != host) return;
    final catalog = ref.read(agentBackendsProvider).asData?.value;
    if (catalog == null) return;
    final owner = catalog.backends.where((b) => b.features.sessionSource).firstOrNull;
    if (owner?.isChecking == true) return;
    pending = null;
    if (owner == null || !owner.available) return;
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(owner.id));
    unawaited(ref.read(agentChatProvider.notifier).resume(AgentSessionSummary(id: id, title: '', cwd: '')));
  }

  ref.listen(currentSessionProvider, (_, id) {
    if (ref.read(currentSessionProvider.notifier).selectionRevision == 0) return;
    host = ref.read(activeHostProvider);
    pending = id;
    if (id != null) scheduleMicrotask(open);
  });
  ref.listen(agentBackendsProvider, (_, _) {
    if (pending != null) scheduleMicrotask(open);
  });
});

class DesktopFolder extends Notifier<String?> {
  @override
  String? build() => null;
  void select(String? path) => state = path;
}

final desktopFolderProvider = NotifierProvider<DesktopFolder, String?>(DesktopFolder.new);

final agentNewChatCwdProvider = Provider<String?>((ref) {
  if (ref.watch(activeHostProvider).isThisComputer) return ref.watch(desktopFolderProvider);
  final workspace = ref.watch(selectedWorkspaceProvider);
  if (workspace != null) return workspace.path;
  final connection = ref.watch(chatConnectionProvider);
  if (connection?.isLocal == true) return localWorkspaceDir;
  return connection?.workingDirectory;
});

typedef AgentConversation = ({String sessionId, String cwd, String title});

@immutable
class AgentChatView {
  AgentChatView({
    required this.backendId,
    AgentTranscript? transcript,
    this.revision = 0,
    this.pending,
    this.session,
    this.saved,
    this.pendingMode,
    this.capabilities = const AgentSessionCapabilities(),
    this.opening = false,
    this.waking = false,
    this.loading = false,
    this.stopping = false,
    this.connected = true,
    this.error,
    this.retryable = false,
    this.conversation = 0,
  }) : transcript = transcript ?? AgentTranscript(),
       items = (transcript ?? AgentTranscript()).items,
       turns = (transcript ?? AgentTranscript()).turns,
       approvals = (transcript ?? AgentTranscript()).approvals,
       questions = (transcript ?? AgentTranscript()).questions;

  final String backendId;

  final AgentTranscript transcript;
  final int revision;
  final List<ChatItem> items;
  final List<TurnTrace> turns;
  final List<ApprovalRequest> approvals;
  final List<UserQuestionRequest> questions;

  final PendingPrompt? pending;
  final AgentLiveSession? session;

  final AgentConversation? saved;

  final String? pendingMode;
  final AgentSessionCapabilities capabilities;

  final bool opening;

  final bool waking;

  final bool loading;
  final bool stopping;
  final bool connected;

  final String? error;

  final bool retryable;

  final int conversation;

  bool get started => session != null;

  bool get asleep => session == null && saved != null && !opening;

  String? get sessionId => session?.sessionId ?? saved?.sessionId;

  String? get conversationKey => session?.key ?? (saved == null ? null : '$backendId/${saved!.sessionId}');

  String? get cwd {
    final cwd = transcript.cwd ?? session?.cwd ?? saved?.cwd;
    return cwd == null || cwd.isEmpty ? null : cwd;
  }

  AgentChatView withCapabilities(AgentSessionCapabilities capabilities) => AgentChatView(
    backendId: backendId,
    transcript: transcript,
    revision: revision,
    pending: pending,
    session: session,
    saved: saved,
    pendingMode: pendingMode,
    capabilities: capabilities,
    opening: opening,
    waking: waking,
    loading: loading,
    stopping: stopping,
    connected: connected,
    error: error,
    retryable: retryable,
    conversation: conversation,
  );
  bool get running => transcript.running;

  String? get title {
    final title = transcript.title;
    if (title != null && title.isNotEmpty) return title;
    return session?.title ?? saved?.title;
  }

  String? get model => transcript.model ?? capabilities.model;
  String? get mode => pendingMode ?? transcript.mode ?? capabilities.mode;
  String? get effort => transcript.effort ?? capabilities.effort;
  bool get isBypassMode => agentModeIsBypass(mode);

  bool get steersWhileRunning => capabilities.steer;

  bool get queuesWhileRunning => steersWhileRunning || capabilities.queues;

  bool hostCommand(String text) {
    if (!text.startsWith('/')) return false;
    final token = text.substring(1).split(RegExp(r'\s')).first;
    return capabilities.commands.any((c) => c.enabled && c.execution == 'host' && (c.invocation ?? c.name) == token);
  }

  double? get contextFraction {
    final used = transcript.contextUsed;
    final max = transcript.contextMax;
    if (used == null || max == null || max <= 0) return null;
    return (used / max).clamp(0.0, 1.0);
  }
}

class AgentChatController extends Notifier<AgentChatView> {
  static String _keyPref(HostRef host, String backend) => 'agent_session.${host.kind.name}.${host.id}.$backend';

  static final _recalled = <String, AgentConversation?>{};

  final _transcript = AgentTranscript(language: () => _lang);
  final _toasts = StreamController<String>.broadcast();
  final _panels = StreamController<AgentPanelSession>.broadcast();
  Stream<AgentPanelSession> get panels => _panels.stream;
  final _reviews = StreamController<AgentReviewSession>.broadcast();
  Stream<AgentReviewSession> get reviews => _reviews.stream;

  static const _streamBatchWindow = Duration(milliseconds: 32);

  AgentChannel? _channel;
  StreamSubscription<AgentChannelPush>? _pushes;
  PendingPrompt? _pending;
  Timer? _retryTimer;
  Timer? _flushTimer;
  var _revision = 0;
  var _commandsRevision = 0;
  Completer<void>? _idle;

  AgentTurnTarget? _turn;
  late HostRef _host;
  late String _backend;
  late AgentTranscriptCache _cache;

  List<AgentEvent> _events = [];
  String? _historyInstance;
  int? _olderCursor;
  Object? _pageRequest;
  int _catalogGeneration = 0;
  Future<void>? _catalogRequest;
  Future<void>? get catalogRequest => _catalogRequest;

  bool get hasOlder => state.session != null && _olderCursor != null;
  bool get loadingOlder => _pageRequest != null;

  Future<void> loadOlder() async {
    if (!hasOlder || loadingOlder) return;
    final channel = _channel!;
    final session = state.session!;
    final generation = _generation;
    final request = _pageRequest = Object();
    bool current() =>
        ref.mounted && generation == _generation && _pageRequest == request && state.session?.key == session.key;
    void refresh() => state = _view(stopping: state.stopping, error: state.error, retryable: state.retryable);
    refresh();
    try {
      final page = await channel.olderHistory(session.key, _historyInstance!, _olderCursor!);
      if (!current()) return;
      _olderCursor = page.next;
      if (page.events.isEmpty) return;
      _events = [...page.events, ..._events];
      _settledAt += page.events.length;
      final activity = _transcript.activity;
      _transcript.reset(_events);
      _transcript.activity = activity;
      _transcript.takeToasts();
      _commandsRevision = _transcript.commandsRevision;
      _unsaved = true;
      _save();
    } catch (error) {
      if (current()) _toasts.add(_describe(error));
    } finally {
      if (current()) {
        _pageRequest = null;
        refresh();
      }
    }
  }

  String? _key;

  var _unsaved = false;
  var _settledAt = 0;

  var _touched = false;

  var _generation = 0;
  var _conversation = 0;
  var _reattaching = false;
  Future<bool>? _attaching;

  var _parked = false;

  Future<void> Function()? _again;

  String? _pendingMode;
  String? _uncertain;

  Stream<String> get toasts => _toasts.stream;

  String get _hostKey => '${_host.kind.name}.${_host.id}';

  @override
  AgentChatView build() {
    final backend = ref.watch(activeAgentBackendProvider);
    final client = ref.watch(chatConnectionProvider.select((c) => c?.client));
    _host = ref.watch(activeHostProvider);
    _backend = backend ?? '';
    _cache = ref.read(agentTranscriptCacheProvider);
    final generation = ++_generation;
    _conversation++;
    _parked = false;
    _attaching = null;
    _blank();
    if (backend == null || client == null) return _fresh();

    final channel = client.openAgentChannel();
    _channel = channel;
    _pushes = channel.pushes.listen(_onPush);
    ref.listen(hostProjectionProvider, (_, next) => _syncSession(next.value));
    final lifecycle = AppLifecycleListener(onResume: () => unawaited(_reattach()), onPause: _park);
    ref.onDispose(() {
      lifecycle.dispose();
      _retryTimer?.cancel();
      _cancelFlush();
      _save();
      unawaited(_cache.flush());
      unawaited(_pushes?.cancel());
      unawaited(channel.dispose());
      if (identical(_channel, channel)) _channel = null;
    });
    final name = _keyPref(_host, backend);
    final known = _recalled.containsKey(name);
    final saved = _recalled[name];
    if (known && saved == null) return _fresh();
    unawaited(Future.microtask(() => _restore(channel, generation)));
    return saved == null ? _fresh(loading: true) : _shown(saved);
  }

  void _blank() {
    _cancelFlush();
    _transcript.reset(const []);
    _events = [];
    _pageRequest = null;
    _historyInstance = null;
    _olderCursor = null;
    _catalogRequest = null;
    _key = null;
    _unsaved = false;
    _settledAt = 0;
    _touched = false;
    _pending = null;
    _uncertain = null;
    _turn = null;
    _again = null;
    _pendingMode = null;
    _commandsRevision = 0;
  }

  AgentChatView _fresh({bool loading = false, bool connected = true, String? error}) => AgentChatView(
    backendId: _backend,
    transcript: _transcript,
    revision: ++_revision,
    loading: loading,
    connected: connected,
    error: error,
    conversation: _conversation,
  );

  AgentChatView _shown(AgentConversation saved, {bool connected = true}) {
    _blank();
    final key = _key = '$_backend/${saved.sessionId}';
    final kept = _cache.peek(_hostKey, key);
    if (kept != null && kept.isNotEmpty) _take(kept);
    return AgentChatView(
      backendId: _backend,
      transcript: _transcript,
      revision: ++_revision,
      saved: saved,
      opening: true,
      loading: _events.isEmpty,
      connected: connected,
      conversation: _conversation,
    );
  }

  void _take(List<AgentEvent> events) {
    _transcript.reset(events);
    _events = events;
    _settledAt = events.length;
    _touched = false;
    _commandsRevision = _transcript.commandsRevision;
    _rest();
  }

  Future<void> _fill(int generation) async {
    final key = _key;
    if (key == null || _events.isNotEmpty) return;
    final kept = await _cache.read(_hostKey, key);
    if (!ref.mounted || generation != _generation || key != _key) return;
    if (kept == null || kept.isEmpty || _events.isNotEmpty || state.session != null) return;
    _take(kept);
    state = _view(opening: state.opening, waking: state.waking, error: state.error, retryable: state.retryable);
  }

  Future<void> _restore(AgentChannel channel, int generation) async {
    final backend = _backend;
    final name = _keyPref(_host, backend);
    if (!_recalled.containsKey(name)) {
      try {
        final stored = (await SharedPreferences.getInstance()).getString(name);
        _recalled.putIfAbsent(name, () => _decode(stored, backend));
      } catch (_) {}
    }
    if (!ref.mounted || generation != _generation || !identical(channel, _channel)) return;
    final saved = _recalled[name];
    if (saved == null) {
      if (state.loading) state = _view();
      return;
    }
    if (state.saved != saved) state = _shown(saved);
    await _open(saved, generation, wake: _Wake.never, quiet: true);
    if (ref.mounted && _generation == generation) _syncSession(ref.read(hostProjectionProvider).value);
  }

  static AgentConversation? _decode(String? stored, String backend) {
    if (stored == null || stored.isEmpty) return null;
    if (!stored.startsWith('{')) {
      final prefix = '$backend/';
      return stored.startsWith(prefix) ? (sessionId: stored.substring(prefix.length), cwd: '', title: '') : null;
    }
    final map = jsonDecode(stored) as Map;
    final id = map['sessionId'];
    if (id is! String || id.isEmpty) return null;
    return (sessionId: id, cwd: map['cwd'] as String? ?? '', title: map['title'] as String? ?? '');
  }

  Future<void> _remember(AgentConversation? saved) async {
    final name = _keyPref(_host, _backend);
    if (_recalled.containsKey(name) && _recalled[name] == saved) return;
    _recalled[name] = saved;
    try {
      final prefs = await SharedPreferences.getInstance();
      saved == null
          ? await prefs.remove(name)
          : await prefs.setString(
              name,
              jsonEncode({'sessionId': saved.sessionId, 'cwd': saved.cwd, 'title': saved.title}),
            );
    } catch (_) {}
  }

  AgentConversation _conversationOf(AgentLiveSession session) {
    final known = _recalled[_keyPref(_host, _backend)];
    final same = known != null && known.sessionId == session.sessionId;
    final title = _transcript.title;
    return (
      sessionId: session.sessionId,
      cwd: same && known.cwd.isNotEmpty ? known.cwd : session.cwd,
      title: title != null && title.isNotEmpty ? title : session.title ?? (same ? known.title : ''),
    );
  }

  Future<AgentAttachment?> _attach(AgentChannel channel, AgentConversation saved) async {
    try {
      return await channel.attach('$_backend/${saved.sessionId}', deferCatalog: true);
    } on DshRemoteException catch (error) {
      if (!_notLive(error)) rethrow;
      return null;
    }
  }

  Future<AgentSessionPreview?> _preview(AgentChannel channel, AgentConversation saved, int generation) async {
    try {
      return await channel.preview(
        _backend,
        saved.sessionId,
        cwd: saved.cwd.isEmpty ? null : saved.cwd,
        onFirstPage: (page) {
          if (!ref.mounted || !identical(channel, _channel) || generation != _generation) return;
          if (!state.opening || state.session != null || _events.isNotEmpty || page.events.isEmpty) return;
          _take(List.of(page.events));
          state = _view(opening: true, waking: state.waking);
        },
      );
    } catch (_) {
      return null;
    }
  }

  Future<AgentAttachment> _resume(AgentChannel channel, AgentConversation saved, {String? mode}) => channel.resume(
    _backend,
    saved.sessionId,
    cwd: saved.cwd.isEmpty ? null : saved.cwd,
    lang: _lang,
    mode: mode,
    deferCatalog: true,
  );

  Future<bool> _open(AgentConversation saved, int generation, {required _Wake wake, bool quiet = false}) async {
    final channel = _channel;
    if (channel == null) return false;
    final filling = _fill(generation);
    try {
      final explicit = wake == _Wake.always;
      final canPreview = !explicit && _previewBeforeWake;
      final early = canPreview && !(ref.read(hostProjectionProvider).value?.live.any((row) => row.key == _key) ?? false)
          ? _preview(channel, saved, generation)
          : null;
      var attachment = explicit ? await _resume(channel, saved, mode: _pendingMode) : await _attach(channel, saved);
      if (attachment == null) {
        await filling;
        if (!ref.mounted || !identical(channel, _channel) || generation != _generation) return false;
        if (canPreview || (wake == _Wake.unlessKept && _events.isEmpty)) {
          final recent = await (early ?? _preview(channel, saved, generation));
          if (!ref.mounted || !identical(channel, _channel) || generation != _generation) return false;
          if (recent != null && recent.events.isNotEmpty && !_sameLog(_events, recent.events)) {
            _take(recent.hasEarlier ? joinAgentHistory(_events, recent.events) : List.of(recent.events));
            _unsaved = true;
            _save();
          }
        }
        if (wake == _Wake.never || (wake == _Wake.unlessKept && _events.isNotEmpty)) {
          if (_events.isEmpty && quiet) {
            _conversation++;
            _blank();
            state = _fresh();
            unawaited(_remember(null));
          } else {
            _sleep(saved);
          }
          return true;
        }
        if (_events.isNotEmpty && !state.waking) state = _view(opening: true, waking: true);
        attachment = await _resume(channel, saved, mode: _pendingMode);
      }
      if (!ref.mounted || !identical(channel, _channel)) return false;
      if (generation != _generation && !(state.session == null && state.saved?.sessionId == saved.sessionId)) {
        _letGo(channel, attachment);
        return false;
      }
      _adopt(attachment);
      return true;
    } catch (error) {
      if (!ref.mounted || !identical(channel, _channel) || generation != _generation) return false;
      _openFailed(saved, error, wake: wake, quiet: quiet);
      return false;
    }
  }

  void _syncSession(AgentHostUpdate? view) {
    final saved = state.saved;
    if (view == null || saved == null || !state.asleep || _parked || _reattaching) return;
    final key = '$_backend/${saved.sessionId}';
    final record = (view.data['library'] as Map?)?[key] as Map?;
    if (record?['deleted'] == true) {
      _cache.drop(_hostKey, key);
      _generation++;
      _conversation++;
      _blank();
      state = _fresh();
      unawaited(_remember(null));
      return;
    }
    if (view.live.any((row) => row.key == key)) {
      state = _view(opening: true);
      unawaited(_open(saved, _generation, wake: _Wake.never));
    } else if (record?['title'] case final String title when title != state.title) {
      _transcript.title = title;
      final changed = (sessionId: saved.sessionId, cwd: saved.cwd, title: title);
      state = _view(saved: changed);
      unawaited(_remember(changed));
    }
  }

  void _sleep(AgentConversation saved) {
    _rest();
    _again = null;
    state = _view(session: null, saved: saved, connected: true);
  }

  Future<void> wake() async {
    final saved = state.saved;
    if (saved == null || state.session != null || state.opening) return;
    state = _view(opening: true, waking: true, loading: true);
    await _open(saved, _generation, wake: _Wake.always);
  }

  void _letGo(AgentChannel channel, AgentAttachment attachment) {
    final key = attachment.session.key;
    if (key != state.conversationKey) unawaited(channel.detach(key).catchError((_) {}));
  }

  void _openFailed(AgentConversation saved, Object error, {required _Wake wake, required bool quiet}) {
    _rest();
    switch (_problemOf(error)) {
      case final problem && (_Problem.offline || _Problem.timeout):
        _again = () => _open(saved, _generation, wake: wake);
        final late = problem == _Problem.timeout;
        state = _view(
          session: null,
          saved: saved,
          connected: false,
          error: late ? appL10n.agentOpenTimeout : null,
          retryable: late,
        );
        if (!_reattaching) _retry(const Duration(seconds: 2));
      case _Problem.gone:
        unawaited(_remember(null));
        _cache.drop(_hostKey, '$_backend/${saved.sessionId}');
        if (_events.isEmpty) {
          _conversation++;
          _blank();
          state = _fresh(error: quiet ? null : appL10n.agentOpenGone);
        } else {
          state = _view(session: null, saved: saved, connected: true, error: appL10n.agentOpenGone);
        }
      default:
        _again = () => _open(saved, _generation, wake: wake);
        state = _view(
          session: null,
          saved: saved,
          connected: true,
          error: _openError(error, resume: true),
          retryable: true,
        );
    }
  }

  Future<void> retry() async {
    final again = _again;
    if (again == null) return;
    state = _view(opening: true, loading: true);
    await again();
  }

  void _park() {
    if (!ref.mounted) return;
    _save();
    unawaited(_cache.flush());
    final session = state.session;
    final channel = _channel;
    if (session == null || channel == null || _parked || !state.connected) return;
    if (_transcript.running || _pending != null || state.approvals.isNotEmpty || state.questions.isNotEmpty) return;
    _parked = true;
    _retryTimer?.cancel();
    unawaited(channel.detach(session.key).catchError((_) {}));
  }

  void _adopt(AgentAttachment attachment) {
    final session = attachment.session;
    _turn = session.turn;
    _pageRequest = null;
    _historyInstance = attachment.historyInstance;
    _olderCursor = _historyInstance == null ? null : 0;
    final kept = _historyInstance == null && _key == session.key ? _events : const <AgentEvent>[];
    final events = joinAgentHistory(kept, attachment.events);
    if (_touched || _key != session.key || !_sameLog(_events, events)) {
      _transcript.reset(events);
      _touched = false;
      _unsaved = true;
    }
    _transcript.activity = session.activity;
    _events = events;
    _settledAt = _events.length;
    _key = session.key;
    _again = null;
    _pendingMode = null;
    _commandsRevision = _transcript.commandsRevision;
    if (attachment.capabilities.mode case final mode?) _transcript.mode = mode;
    _settlePending();
    final error = _deliveryError(attachment.submissions);
    state = _view(session: session, saved: null, capabilities: attachment.capabilities, connected: true, error: error);
    unawaited(_remember(_conversationOf(session)));
    _save();
    _catalogRequest = null;
    if (attachment.catalogPending) {
      _catalogRequest = _loadCatalog(session);
    } else {
      unawaited(ref.read(agentChatDefaultsProvider(_backend).notifier).learn(attachment.capabilities));
    }
  }

  Future<void> _loadCatalog(AgentLiveSession session) async {
    final channel = _channel!;
    final commandsRevision = _commandsRevision;
    final catalog = ++_catalogGeneration;
    try {
      var caps = await channel.capabilities(session.key);
      if (catalog != _catalogGeneration) return;
      if (!ref.mounted || !identical(channel, _channel) || !identical(state.session, session)) return;
      if (_commandsRevision != commandsRevision) caps = caps.copyWith(commands: state.capabilities.commands);
      state = state.withCapabilities(caps);
      unawaited(ref.read(agentChatDefaultsProvider(_backend).notifier).learn(caps));
    } catch (error) {
      if (ref.mounted && identical(state.session, session) && catalog == _catalogGeneration) {
        _toasts.add(_describe(error));
      }
    } finally {
      if (catalog == _catalogGeneration) _catalogRequest = null;
    }
  }

  static bool _sameLog(List<AgentEvent> a, List<AgentEvent> b) {
    if (a.length != b.length || a.isEmpty) return false;
    for (var i = a.length - 1; i >= 0 && i >= a.length - 16; i--) {
      if (jsonEncode(a[i]) != jsonEncode(b[i])) return false;
    }
    return jsonEncode(a.first) == jsonEncode(b.first);
  }

  void _save() {
    final key = _key;
    if (key == null || !_unsaved || _events.isEmpty) return;
    _events = settleAgentEvents(_events);
    _settledAt = _events.length;
    _unsaved = false;
    _cache.write(_hostKey, key, _events);
  }

  void _rest() {
    if (!_transcript.running) return;
    _transcript.status = 'idle';
    _touched = true;
  }

  void _ended() {
    final session = state.session;
    if (session == null) return;
    _transcript.status = 'disposed';
    _transcript.clearRequests();
    if (_idle != null && !_idle!.isCompleted) _idle!.complete();
    _touched = true;
    _turn = null;
    state = _view(session: null, saved: _conversationOf(session));
    _save();
  }

  Future<void> _session(AgentChannel channel, int generation) async {
    final saved = state.saved;
    if (saved == null) return _create(channel, generation);
    final attachment = await _resume(channel, saved, mode: _pendingMode);
    if (!ref.mounted || !identical(channel, _channel)) throw const _Superseded();
    if (generation != _generation) {
      _letGo(channel, attachment);
      throw const _Superseded();
    }
    final pendingMode = _pendingMode;
    _adopt(attachment);
    if (pendingMode != null && state.mode != pendingMode) await setMode(pendingMode);
  }

  Future<void> _create(AgentChannel channel, int generation, {List<String> additionalDirectories = const []}) async {
    final attachment = await channel.create(
      _backend,
      additionalDirectories: additionalDirectories,
      cwd: _cwd(),
      lang: _lang,
    );
    if (!ref.mounted || !identical(channel, _channel)) throw const _Superseded();
    if (generation != _generation) {
      _letGo(channel, attachment);
      throw const _Superseded();
    }
    _adopt(attachment);
  }

  void _retry(Duration delay) {
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () async {
      if (!ref.mounted || state.connected || _parked) return;
      if (!await _reattach() && ref.mounted) _retry(delay < const Duration(seconds: 30) ? delay * 2 : delay);
    });
  }

  Future<bool> _reattach() => _attaching ??= _attachAgain().whenComplete(() => _attaching = null);

  Future<bool> _attachAgain() async {
    if ((state.connected && !_parked) || _channel == null) return true;
    _parked = false;
    final session = state.session;
    final shown = session == null ? state.saved : _conversationOf(session);
    if (shown == null) {
      state = _view(opening: state.opening, connected: true);
      return true;
    }
    _reattaching = true;
    try {
      if (await _open(shown, _generation, wake: _Wake.never)) return true;
    } finally {
      _reattaching = false;
    }
    if (!ref.mounted) return true;
    if (!state.connected && !(_retryTimer?.isActive ?? false)) _retry(const Duration(seconds: 2));
    return state.connected;
  }

  void _cancelFlush() {
    _flushTimer?.cancel();
    _flushTimer = null;
  }

  void _scheduleFlush() {
    _flushTimer ??= Timer(_streamBatchWindow, () {
      _flushTimer = null;
      if (ref.mounted) state = _view(stopping: state.stopping && _transcript.running);
    });
  }

  static bool _isStreamDelta(AgentEvent event) => switch (event['type']) {
    'assistant.delta' || 'tool.output' || 'task.output' => true,
    _ => false,
  };

  void _onPush(AgentChannelPush push) {
    switch (push) {
      case AgentEventsPush(:final key, :final events, :final turn, :final reset) when key == state.session?.key:
        if (events.any((event) => event['type'] == 'configuration.changed' && event['parentCallId'] == null)) {
          _catalogRequest = _loadCatalog(state.session!);
        }
        final sameTurn = _turn == turn;
        _turn = turn;
        final restart = lastAgentReset(events);
        if (restart >= 0) {
          _pageRequest = null;
          _historyInstance = events[restart]['historyInstance'] as String?;
          _olderCursor = _historyInstance == null ? null : 0;
          _transcript.apply(events);
          _events = events.skip(restart + 1).toList();
          _settledAt = _events.length;
        } else if (reset) {
          _events = joinAgentHistory(_events, events);
          _transcript.reset(_events);
          _settledAt = _events.length;
        } else {
          _transcript.apply(events);
          _events.addAll(events);
        }
        _transcript.activity = push.activity;
        _unsaved = true;
        final hadPending = _pending != null;
        _settlePending();
        final pendingSettled = hadPending && _pending == null;
        var hasToast = false;
        for (final toast in _transcript.takeToasts()) {
          hasToast = true;
          _toasts.add(toast.text);
        }
        final commandsChanged = _transcript.commandsRevision != _commandsRevision;
        final stopping = state.stopping && sameTurn && _transcript.running;
        final pureDelta =
            !reset &&
            events.isNotEmpty &&
            events.every(_isStreamDelta) &&
            _transcript.running &&
            !pendingSettled &&
            !hasToast &&
            !commandsChanged &&
            stopping == state.stopping &&
            state.error == null &&
            !state.opening &&
            !state.loading &&
            !state.waking;
        if (pureDelta) {
          _scheduleFlush();
        } else {
          state = _view(stopping: stopping, error: _deliveryError(events));
        }
        if (!_transcript.running) {
          _save();
          unawaited(_remember(_conversationOf(state.session!)));
          if (_idle != null && !_idle!.isCompleted) _idle!.complete();
        } else if (_events.length - _settledAt > 4096) {
          _events = settleAgentEvents(_events);
          _settledAt = _events.length;
        }
        if (commandsChanged) {
          _commandsRevision = _transcript.commandsRevision;
          final changed = events.where((e) => e['type'] == 'commands.changed' && e['parentCallId'] == null).lastOrNull;
          if (changed?['commands'] case final List rows) {
            _applyCommands(rows.map(AgentCommand.fromJson).toList());
          }
        }
      case AgentClosedPush(:final key) when key == state.session?.key:
        _ended();
      case AgentChannelDown():
        state = _view(opening: state.opening, loading: state.loading, connected: false);
        _retry(const Duration(seconds: 2));
      default:
        break;
    }
  }

  String? _deliveryError(List<AgentEvent> receipts) {
    if (_uncertain == null) return null;
    final receipt = receipts.where((r) => r['clientMessageId'] == _uncertain).lastOrNull;
    if (receipt?['state'] == 'accepted' || _transcript.recorded(_uncertain!)) {
      _uncertain = null;
      return null;
    }
    if (receipt?['state'] == 'refused') {
      _uncertain = null;
      return (receipt?['result'] as Map?)?['reason'] as String? ?? appL10n.agentBackendBusy;
    }
    return appL10n.agentSubmitUnsure;
  }

  void _settlePending() {
    final pending = _pending;
    if (pending != null && _transcript.recorded(pending.requestId)) _pending = null;
  }

  AgentChatView _view({
    Object? session = _same,
    Object? saved = _same,
    AgentSessionCapabilities? capabilities,
    bool? connected,
    bool? opening,
    bool waking = false,
    bool? loading,
    bool? stopping,
    String? error,
    bool retryable = false,
  }) {
    _cancelFlush();
    return AgentChatView(
      backendId: _backend,
      transcript: _transcript,
      revision: ++_revision,
      pending: _pending,
      session: identical(session, _same) ? state.session : session as AgentLiveSession?,
      saved: identical(saved, _same) ? state.saved : saved as AgentConversation?,
      pendingMode: _pendingMode,
      capabilities: capabilities ?? state.capabilities,
      opening: opening ?? false,
      waking: waking && (opening ?? false),
      loading: (loading ?? false) && _events.isEmpty,
      stopping: stopping ?? false,
      connected: connected ?? state.connected,
      error: error,
      retryable: retryable && error != null,
      conversation: _conversation,
    );
  }

  String? _cwd() => ref.read(agentNewChatCwdProvider);

  Future<bool> send(String text, {bool steer = false, List<DraftAttachment> images = const []}) async {
    final channel = _channel;
    final trimmed = text.trim();
    if (channel == null || (trimmed.isEmpty && images.isEmpty) || _pending != null) return false;
    if (images.isEmpty && trimmed == '/login' && await _login(channel)) return true;
    final running = state.running && !state.hostCommand(trimmed);
    if (running && !state.queuesWhileRunning) {
      state = _view(error: appL10n.agentBackendBusy);
      return false;
    }
    final generation = _generation;
    if (!await _reattach()) {
      if (ref.mounted && generation == _generation) state = _view(error: appL10n.agentBackendOffline);
      return false;
    }
    if (!ref.mounted || generation != _generation) return false;
    final id = 'm${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Random().nextInt(1 << 20)}';
    final insert =
        running &&
        steer &&
        (images.any((file) => file.isImage) ? state.capabilities.steerImages : state.steersWhileRunning);
    _pending = PendingPrompt(
      requestId: id,
      text: trimmed,
      time: DateTime.now(),
      mode: running ? (insert ? SendMode.steer : SendMode.queue) : SendMode.now,
      attachments: images,
    );
    state = _view(opening: state.session == null, waking: state.saved != null);
    var submitted = false;
    try {
      if (state.session == null) await _session(channel, generation);
      final key = state.session!.key;
      final shots = [
        for (final draft in images)
          if (draft.isImage) draft,
      ];
      final pictures = shots.isEmpty
          ? const <AgentInputImage>[]
          : await fitAgentImages(shots, state.capabilities.imageLimits);
      final files = <String>[];
      final attachments = <Map<String, Object>>[];
      for (final draft in images.where((draft) => !draft.isImage)) {
        final audio = state.capabilities.audio
            ? const {
                'wav': 'audio/wav',
                'mp3': 'audio/mpeg',
                'm4a': 'audio/mp4',
                'ogg': 'audio/ogg',
                'flac': 'audio/flac',
              }[draft.name.split('.').last.toLowerCase()]
            : null;
        if (audio != null || state.capabilities.embeddedContext) {
          attachments.add({
            'name': draft.name,
            'kind': audio == null ? 'file' : 'audio',
            'mediaType': audio ?? draft.mediaType ?? 'application/octet-stream',
            'base64': base64Encode(draft.bytes),
          });
        } else {
          files.add(await channel.putFile(key, draft.name, draft.bytes));
        }
      }
      Future<AgentSubmitReceipt> submit(String key) => channel.submit(
        key,
        [if (trimmed.isNotEmpty) trimmed, ...files].join('\n'),
        attachments: attachments,
        clientMessageId: id,
        placement: running ? (insert ? 'steer' : 'followup') : 'turn',
        images: pictures,
      );
      AgentSubmitReceipt receipt;
      try {
        submitted = true;
        receipt = await submit(key);
      } on DshRemoteException catch (error) {
        if (!_notLive(error)) rethrow;
        submitted = false;
        if (!ref.mounted || generation != _generation) return false;
        _ended();
        state = _view(opening: true, waking: true);
        await _session(channel, generation);
        submitted = true;
        receipt = await submit(state.session!.key);
      }
      if (!receipt.accepted) {
        _pending = null;
        state = _view(error: receipt.reason ?? appL10n.agentBackendBusy);
        return false;
      }
      if (receipt.panel case final target? when ref.mounted && generation == _generation && state.session != null) {
        _panels.add(AgentPanelSession(channel, state.session!.key, target));
      }
      if (receipt.review case final target? when ref.mounted && generation == _generation && state.session != null) {
        _reviews.add(AgentReviewSession(channel, state.session!.key, target));
      }
      if (running || receipt.command) {
        _pending = null;
        state = _view();
      }
      return true;
    } on _Superseded {
      return false;
    } on AgentImageProblem catch (problem) {
      _pending = null;
      state = _view(error: problem.message);
      return false;
    } catch (error) {
      if (!ref.mounted || generation != _generation) return submitted;
      _pending = null;
      if (_notLive(error)) _ended();
      if (state.session == null) _rest();
      final unsure =
          submitted &&
          switch (_problemOf(error)) {
            _Problem.unsure || _Problem.timeout || _Problem.offline => true,
            _ => false,
          };
      if (unsure) _uncertain = id;
      final message = !submitted && state.session == null
          ? _openError(error, resume: state.saved != null)
          : unsure
          ? appL10n.agentSubmitUnsure
          : _describe(error);
      state = _view(error: message);
      return submitted;
    }
  }

  String get _label =>
      ref.read(agentBackendsProvider).value?.backends.where((b) => b.id == _backend).firstOrNull?.label ?? _backend;

  Future<bool> _login(AgentChannel channel) async {
    try {
      if (state.session == null) {
        if (!await _reattach()) return false;
        state = _view(opening: true, waking: state.saved != null);
        await _session(channel, _generation);
      }
      if (!state.capabilities.login) return false;
      unawaited(
        channel.login(state.session!.key).catchError((Object error) {
          if (ref.mounted) state = _view(error: _describe(error));
        }),
      );
    } on _Superseded {
      return true;
    } catch (error) {
      if (ref.mounted) state = _view(error: _describe(error));
    }
    return true;
  }

  Future<void> stop() async {
    final key = state.session?.key;
    if (key == null || state.stopping) return;
    final target = _turn;
    final generation = _generation;
    state = _view(stopping: true);
    try {
      await _channel!.cancel(key, turn: target).timeout(const Duration(seconds: 9));
      unawaited(
        Future<void>.delayed(const Duration(seconds: 7), () async {
          if (!ref.mounted ||
              generation != _generation ||
              state.session?.key != key ||
              !state.stopping ||
              _turn != target) {
            return;
          }
          final session = state.session!;
          state = _view(connected: false);
          await _open(_conversationOf(session), generation, wake: _Wake.never);
        }),
      );
    } catch (error) {
      if (!ref.mounted || generation != _generation || state.session?.key != key || _turn != target) return;
      if (_notLive(error)) return _ended();
      state = _view(error: _describe(error));
    }
  }

  Future<bool> interruptAndSend(String text, {List<DraftAttachment> images = const []}) async {
    if (state.running) {
      final generation = _generation;
      final ended = Completer<void>();
      _idle = ended;
      await stop();
      await ended.future.timeout(const Duration(seconds: 8), onTimeout: () {});
      if (identical(_idle, ended)) _idle = null;
      if (!ref.mounted || generation != _generation || state.running || state.error != null) return false;
    }
    return send(text, images: images);
  }

  void dismissError() {
    if (state.error != null) state = _view(opening: state.opening, loading: state.loading, stopping: state.stopping);
  }

  Future<void> respond(ApprovalRequest request, ApprovalDecision decision, {String? message}) async {
    final kind = switch (decision) {
      ApprovalDecision.allowOnce => 'allow-once',
      _ => 'reject',
    };
    await _respond(request, kind, message: message);
  }

  Future<void> respondOption(ApprovalRequest request, AgentPermissionOption option) =>
      _respond(request, option.kind, optionId: option.id);

  Future<void> _respond(ApprovalRequest request, String kind, {String? optionId, String? message}) async {
    final key = state.session?.key;
    if (key == null) return;
    await _guard(() async {
      final already = await _channel!.respondPermission(
        key,
        request.eventId,
        kind,
        optionId: optionId,
        message: kind == 'reject' ? message : null,
      );
      if (already == null) return;
      _toasts.add(already.startsWith('allow') ? appL10n.agentAlreadyAllowed : appL10n.agentAlreadyRefused);
    });
  }

  Future<void> answer(UserQuestionRequest request, List<QuestionAnswer> answers) async {
    final key = state.session?.key;
    if (key == null) return;
    final byId = {for (final answer in answers) answer.id: answer};
    await _guard(
      () => _channel!.answerQuestion(key, request.eventId, [
        for (final question in request.questions)
          (selected: byId[question.id]?.selected ?? const <String>[], custom: byId[question.id]?.custom),
      ]),
    );
  }

  Future<void> dismissQuestion(UserQuestionRequest request) async {
    final key = state.session?.key;
    if (key == null) return;
    await _guard(() => _channel!.answerQuestion(key, request.eventId, null));
  }

  Future<void> setModel(String model) => _control((key) async {
    if (!await _channel!.setModel(key, model)) return;
    _transcript.model = model;
    state = _view(capabilities: state.capabilities.copyWith(model: model));
    final caps = await _channel!.capabilities(key);
    if (ref.mounted && state.session?.key == key) state = _view(capabilities: caps);
  });

  void setPendingMode(String? mode) {
    if (state.started || state.saved == null) return;
    _pendingMode = mode;
    state = _view(
      opening: state.opening,
      waking: state.waking,
      loading: state.loading,
      stopping: state.stopping,
      error: state.error,
      retryable: state.retryable,
    );
  }

  Future<String?> setMode(String mode) async {
    final key = state.session?.key;
    final channel = _channel;
    if (key == null || channel == null) return null;
    try {
      final result = await channel.setMode(key, mode);
      if (!ref.mounted || state.session?.key != key) return null;
      _transcript.mode = result;
      state = _view(
        capabilities: state.capabilities.copyWith(mode: result),
        stopping: state.stopping,
      );
      return null;
    } catch (error) {
      if (!ref.mounted) return null;
      if (_notLive(error)) _ended();
      final message = _describe(error);
      state = _view(error: message);
      return message;
    }
  }

  Future<void> setEffort(String? effort) => _control((key) async {
    await _channel!.setEffort(key, effort);
    _transcript.effort = effort;
    state = _view(capabilities: state.capabilities.copyWith(effort: effort));
  });

  Future<ToolChatItem> loadToolDetail(String instance, String callId) async {
    final channel = _channel, key = _key;
    if (channel == null || key == null) throw const DshClosedException('No session attached');
    final result = await channel.request('tool-detail', {'key': key, 'instanceId': instance, 'callId': callId});
    if (!ref.mounted || channel != _channel || key != _key) throw const DshClosedException('Session changed');
    final detail = AgentTranscript(language: () => _lang);
    detail.apply((result as Map)['events'].cast<AgentEvent>());
    return detail.items.whereType<ToolChatItem>().single;
  }

  Future<void> compact() => _control((key) => _channel!.compact(key));

  Future<void> init() => _control((key) => _channel!.init(key));

  Future<AgentHandoff> handoff() => _channel!.handoff(state.session!.key);

  Future<void> stopTask(String taskId) => _control((key) => _channel!.stopTask(key, taskId));

  Future<String?> taskOutput(String taskId) async {
    final key = state.session?.key;
    if (key == null || _channel == null) return null;
    try {
      return await _channel!.taskOutput(key, taskId);
    } catch (_) {
      return null;
    }
  }

  Future<void> configure(String option, Object value) => _control((key) => _channel!.configure(key, option, value));
  Future<void> setGoal(String objective, {int? tokenBudget, String action = 'set'}) =>
      _control((key) => _channel!.setGoal(key, objective, tokenBudget: tokenBudget, action: action));
  Future<void> goalAction(String action) =>
      _control((key) => _channel!.request('goal', {'key': key, 'action': action}));
  Future<void> pauseGoal() => _control(_channel!.pauseGoal);
  Future<void> resumeGoal() => _control(_channel!.resumeGoal);
  Future<void> clearGoal() => _control(_channel!.clearGoal);

  Future<void> stopSubagent(String agentId) => _control((key) async => _channel!.stopSubagent(key, agentId));

  Future<AgentSubagentPage?> subagentHistory(String agentId, {AgentSubagentPage? before}) async {
    final key = state.session?.key;
    if (key == null || _channel == null || !state.capabilities.subagentHistory) return null;
    try {
      return await _channel!.subagentHistory(key, agentId, before: before);
    } catch (_) {
      return null;
    }
  }

  Future<void> changeSession(String id, String action, [Object? value]) async {
    final channel = _channel!;
    final key = '$_backend/$id';
    final host = _hostKey;
    await channel.request('organize', {'backend': _backend, 'sessionId': id, 'action': action, 'value': ?value});
    if (!ref.mounted || channel != _channel) return;
    if (state.conversationKey == key) {
      if (action == 'delete' || (action == 'archived' && value == true)) {
        await newChat();
      } else if (action == 'rename' && state.asleep) {
        _take([
          ..._events,
          {'type': 'session.title', 'title': value, 'source': 'user'},
        ]);
        _unsaved = true;
        state = _view();
        _save();
        await _remember((sessionId: id, cwd: state.cwd ?? '', title: value as String));
      }
    }
    if (action == 'delete' || (action == 'rename' && state.conversationKey != key)) _cache.drop(host, key);
  }

  Future<void> forkConversation({AssistantChatItem? through, AgentSessionSummary? source}) async {
    final channel = _channel!;
    final key = state.conversationKey;
    final id = source?.id ?? state.sessionId;
    if (id == null) throw StateError('session-unavailable');
    final anchor = through?.rowKey;
    if (through != null && (anchor == null || !anchor.startsWith('a:') || through.streaming || through.interrupted)) {
      throw StateError('reply-unavailable');
    }
    final response = await channel.request('organize', {
      'backend': _backend,
      'sessionId': id,
      'action': 'fork',
      if (anchor != null) 'through': anchor.substring(2),
      'value': '${appL10n.agentForkTitle} · ${source?.title ?? state.title ?? appL10n.commonNewChat}',
    });
    if (ref.mounted && channel == _channel && state.conversationKey == key) {
      await resume(AgentSessionSummary.fromJson(response));
    }
  }

  Future<void> renameSession(String title) => _control((key) => _channel!.rename(key, title));

  Future<void> reconnectMcp(String server) => _channel!.reconnectMcpServer(state.session!.key, server);
  Future<void> setMcpEnabled(String server, {required bool enabled}) =>
      _channel!.setMcpServerEnabled(state.session!.key, server, enabled: enabled);

  Future<AgentContextUsage?> contextUsage() async {
    final key = state.session?.key;
    if (key == null || _channel == null) return null;
    try {
      final usage = await _channel!.harnessUsage(key);
      if (!ref.mounted || state.session?.key != key) return null;
      if (usage.weeklyLeft != null) {
        state = _view(
          capabilities: state.capabilities.copyWith(weeklyLeft: usage.weeklyLeft, weeklyReset: usage.weeklyReset),
        );
      }
      return usage.context;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object?>?> account() async {
    final key = state.session?.key;
    if (key == null || _channel == null || !state.capabilities.account) return null;
    try {
      return await _channel!.account(key);
    } catch (_) {
      return null;
    }
  }

  Future<AgentInventory?> inventory() async {
    final key = state.session?.key;
    if (key == null || _channel == null) return null;
    return _channel!.inventory(key);
  }

  Future<String> instructionFile(String path) => _channel!.instructionFile(state.session!.key, path);

  Future<void> saveInstructionFile(String path, String text) =>
      _channel!.saveInstructionFile(state.session!.key, path, text);

  Future<List<int>?> image(String key, String id) async {
    final connection = ref.read(chatConnectionProvider);
    if (state.conversationKey != key || connection == null) return null;
    try {
      return await connection.client.agentImage(key, id);
    } catch (_) {
      return null;
    }
  }

  void _applyCommands(List<AgentCommand> commands) {
    state = _view(
      capabilities: state.capabilities.copyWith(commands: commands),
      opening: state.opening,
      stopping: state.stopping,
      error: state.error,
      retryable: state.retryable,
    );
    unawaited(ref.read(agentChatDefaultsProvider(_backend).notifier).learnCommands(commands));
  }

  Future<void> _control(Future<void> Function(String key) action) async {
    final key = state.session?.key;
    if (key == null || _channel == null) return;
    await _guard(() => action(key));
  }

  bool get _previewBeforeWake => ref.read(agentFeaturesProvider(_backend)).previewBeforeWake;

  Future<void> newChatWithDirectories(List<String> directories) async {
    final channel = _channel;
    if (channel == null) return;
    final next = _generation + 1;
    await newChat();
    if (ref.mounted && next == _generation && channel == _channel) {
      await _guard(() => _create(channel, next, additionalDirectories: directories));
    }
  }

  Future<void> newChat() async {
    final key = state.session?.key;
    _generation++;
    _save();
    _conversation++;
    _blank();
    state = _fresh(connected: state.connected);
    await _remember(null);
    if (key != null) await _guard(() => _channel!.detach(key), quiet: true);
  }

  Future<void> resume(AgentSessionSummary summary) async {
    final channel = _channel;
    if (channel == null) return;
    final here = summary.id == state.sessionId;
    if (here && (state.session != null || state.opening || (!_previewBeforeWake && _events.isNotEmpty))) return;
    final previous = state.session?.key;
    final generation = ++_generation;
    final saved = (sessionId: summary.id, cwd: summary.cwd, title: summary.title);
    if (here) {
      _pending = null;
      state = _view(saved: saved, opening: true, loading: true);
    } else {
      _save();
      _conversation++;
      state = _shown(saved, connected: state.connected);
    }
    unawaited(_remember(saved));
    if (previous != null) unawaited(channel.detach(previous).catchError((_) {}));
    await _open(saved, generation, wake: _Wake.unlessKept);
  }

  Future<void> _guard(Future<void> Function() action, {bool quiet = false}) async {
    try {
      await action();
    } catch (error) {
      if (!ref.mounted) return;
      if (_notLive(error)) _ended();
      if (!quiet) state = _view(error: _describe(error));
    }
  }

  String _openError(Object error, {required bool resume}) {
    final message = _describe(error);
    if (!resume && (_problemOf(error) == _Problem.timeout || message.contains('session/new timed out'))) {
      return appL10n.agentCreateTimeout(_label);
    }
    if (message.trim().toLowerCase() == 'internal error') {
      return resume ? appL10n.agentResumeFailed(_label) : appL10n.agentCreateFailed(_label);
    }
    return message;
  }

  static bool _notLive(Object error) => error is DshRemoteException && error.code == 'agent-backends/not-live';

  String _describe(Object error) => switch (_problemOf(error)) {
    _Problem.tooMany => appL10n.agentOpenTooMany,
    _Problem.notInstalled => appL10n.agentOpenNotInstalled(_label),
    _Problem.signIn => appL10n.agentOpenSignIn(_label),
    _Problem.timeout => appL10n.agentOpenTimeout,
    _Problem.offline => appL10n.agentBackendOffline,
    _Problem.gone => appL10n.agentOpenGone,
    _Problem.ended => appL10n.agentSessionEnded,
    _Problem.unsure => appL10n.agentSubmitUnsure,
    _Problem.other => switch (error) {
      DshException(:final message) when message.isNotEmpty => message,
      _ => '$error',
    },
  };
}

enum _Wake { never, unlessKept, always }

class _Superseded implements Exception {
  const _Superseded();
}

enum _Problem { tooMany, notInstalled, signIn, timeout, offline, gone, ended, unsure, other }

final _saysGone = RegExp(
  r'(找不到|未找到).*(会话|转录)|(session|thread|conversation|transcript)[^.]* not found|no conversation found',
  caseSensitive: false,
);
final _saysNotInstalled = RegExp(r'未安装|未找到|not installed|was not found|command not found|ENOENT', caseSensitive: false);
final _saysSignIn = RegExp(
  r'未登录|请先登录|not (logged|signed) in|log ?in required|sign in to|unauthori[sz]ed|authentication (failed|required)',
  caseSensitive: false,
);

_Problem _problemOf(Object error) {
  if (error is DshRemoteException) {
    switch (error.code.substring(error.code.indexOf('/') + 1)) {
      case 'too-many-sessions':
        return _Problem.tooMany;
      case 'not-installed':
        return _Problem.notInstalled;
      case 'login-required':
        return _Problem.signIn;
      case 'not-found':
        return _Problem.gone;
      case 'not-live':
        return _Problem.ended;
      case 'submission-unknown':
        return _Problem.unsure;
      case 'failed' || 'agents-unavailable':
        final message = error.message;
        if (_saysGone.hasMatch(message)) return _Problem.gone;
        if (_saysNotInstalled.hasMatch(message)) return _Problem.notInstalled;
        if (_saysSignIn.hasMatch(message)) return _Problem.signIn;
    }
    return _Problem.other;
  }
  if (error is TimeoutException || (error is DshTransportException && error.message.contains('timed out'))) {
    return _Problem.timeout;
  }
  if (error is DshProtocolException) return _Problem.other;
  if (error is DshException || error is IOException) return _Problem.offline;
  return _Problem.other;
}

const _same = Object();

class AgentImageProblem implements Exception {
  const AgentImageProblem(this.message);
  final String message;
}

const _agentImageSide = 2048;

const _agentImageMinSide = 512;

Future<List<AgentInputImage>> fitAgentImages(List<DraftAttachment> images, AgentImageLimits? limits) async {
  if (limits != null && images.length > limits.maxImagesPerMessage) {
    throw AgentImageProblem(appL10n.chatAttachmentLimit(limits.maxImagesPerMessage));
  }
  final count = max(1, images.length);
  final share = limits == null
      ? 2 * 1024 * 1024 ~/ count
      : min(limits.maxImageBytes, limits.maxMessageImageBytes ~/ count);
  var side = limits == null
      ? _agentImageSide
      : min(_agentImageSide, min(limits.maxImageDimension, sqrt(limits.maxImagePixels).floor()));
  while (true) {
    final fitted = <AgentInputImage>[];
    for (final image in images) {
      final shrunk = await shrinkImage(image.bytes, maxSide: side);
      if (shrunk == null) throw AgentImageProblem(appL10n.chatReadImageFailed);
      if (shrunk.bytes.length > share) break;
      fitted.add((mediaType: shrunk.mediaType, bytes: shrunk.bytes, name: image.name.length > 256 ? null : image.name));
    }
    if (fitted.length == images.length) return fitted;
    if (side <= _agentImageMinSide) throw AgentImageProblem(appL10n.agentImagesTooLarge);
    side = max(_agentImageMinSide, (side * 0.75).round());
  }
}

final agentChatProvider = NotifierProvider<AgentChatController, AgentChatView>(AgentChatController.new);

class AgentDraft extends Notifier<String?> {
  @override
  String? build() => null;

  void put(String? text) => state = text;
}

final agentDraftProvider = NotifierProvider<AgentDraft, String?>(AgentDraft.new);

Future<void> continueInAgent(WidgetRef ref, String backend, String text) async {
  final name = AgentChatController._keyPref(ref.read(activeHostProvider), backend);
  AgentChatController._recalled[name] = null;
  try {
    (await SharedPreferences.getInstance()).remove(name);
  } catch (_) {}
  ref.read(agentDraftProvider.notifier).put(text);
  await ref.read(agentBackendChoiceProvider.notifier).select(backend);
}
