import 'dart:async';
import 'dart:async' as dart_async show AsyncError;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xterm/xterm.dart' show Terminal;

import '../l10n/l10n.dart';
import 'connection_state.dart';


abstract class TerminalBackend {
  bool get supported;

  bool get offOnHost;

  Stream<void> get reconnected;

  Future<TerminalEnvironment> environment();
  Future<List<TerminalShell>> shells();
  Future<List<TerminalInfo>> list();

  Future<TerminalInfo> create(String id, {required int cols, required int rows, String? shellPath, String? cwd});
  Future<void> rename(String id, String title);
  Future<void> close(String id);
  Stream<void> retain(String id);
  TerminalAttachment attach(String id, TerminalEnvironment environment);
}

class ClientTerminalBackend implements TerminalBackend {
  ClientTerminalBackend(this.client, this.sessionId);

  final DshClient client;
  final String sessionId;

  bool get _host => sessionId == hostTerminalOwner;

  @override
  bool get supported => _host || client.supportsTerminals;

  @override
  bool get offOnHost => !_host && client.terminalsOffOnHost;

  @override
  Stream<void> get reconnected => client.mux.generations.map((_) {});

  @override
  Future<TerminalEnvironment> environment() => client.terminalEnvironment(sessionId);

  @override
  Future<List<TerminalShell>> shells() => client.terminalShells(sessionId);

  @override
  Future<List<TerminalInfo>> list() => client.listTerminals(sessionId);

  @override
  Future<TerminalInfo> create(String id, {required int cols, required int rows, String? shellPath, String? cwd}) =>
      client.createTerminal(sessionId, id: id, cols: cols, rows: rows, shellPath: shellPath, cwd: cwd);

  @override
  Future<void> rename(String id, String title) => client.renameTerminal(sessionId, id, title);

  @override
  Future<void> close(String id) => client.closeTerminal(sessionId, id);

  @override
  Stream<void> retain(String id) => client.retainTerminal(sessionId, id);

  @override
  TerminalAttachment attach(String id, TerminalEnvironment environment) =>
      client.attachTerminal(sessionId, id, environment: environment);
}

final hostTerminalsProvider = FutureProvider.autoDispose<bool>((ref) async {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  return client != null && await client.hostTerminalsAvailable();
});

final terminalBackendProvider = Provider.autoDispose.family<TerminalBackend?, String>((ref, sessionId) {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  return client == null ? null : ClientTerminalBackend(client, sessionId);
});


enum TerminalPhase {
  starting,

  connecting,

  live,

  disconnected,

  ended,

  missing,

  failed,
}

@immutable
class TerminalTab {
  const TerminalTab({
    required this.id,
    required this.terminal,
    this.title = '',
    this.phase = TerminalPhase.starting,
    this.writable = false,
    this.info,
    this.message,
  });

  final String id;

  final Terminal terminal;
  final String title;
  final TerminalPhase phase;

  final bool writable;
  final TerminalInfo? info;

  final String? message;

  bool get readOnly => phase == TerminalPhase.live && !writable;
  int? get exitCode => info?.exitCode;

  TerminalTab copyWith({
    Terminal? terminal,
    String? title,
    TerminalPhase? phase,
    bool? writable,
    TerminalInfo? info,
    String? message,
    bool clearMessage = false,
  }) => TerminalTab(
    id: id,
    terminal: terminal ?? this.terminal,
    title: title ?? this.title,
    phase: phase ?? this.phase,
    writable: writable ?? this.writable,
    info: info ?? this.info,
    message: clearMessage ? null : message ?? this.message,
  );
}

@immutable
class TerminalWorkspaceState {
  const TerminalWorkspaceState({
    this.loading = true,
    this.supported = true,
    this.offline = false,
    this.error,
    this.tabs = const [],
    this.selectedId,
    this.environment,
  });

  final bool loading;

  final bool supported;

  final bool offline;

  final String? error;
  final List<TerminalTab> tabs;
  final String? selectedId;
  final TerminalEnvironment? environment;

  TerminalTab? get selected {
    for (final tab in tabs) {
      if (tab.id == selectedId) return tab;
    }
    return tabs.isEmpty ? null : tabs.first;
  }

  TerminalWorkspaceState copyWith({
    bool? loading,
    String? error,
    bool clearError = false,
    List<TerminalTab>? tabs,
    String? selectedId,
    TerminalEnvironment? environment,
  }) => TerminalWorkspaceState(
    loading: loading ?? this.loading,
    supported: supported,
    offline: offline,
    error: clearError ? null : error ?? this.error,
    tabs: tabs ?? this.tabs,
    selectedId: selectedId ?? this.selectedId,
    environment: environment ?? this.environment,
  );
}

abstract final class TerminalCopy {
  static String get offline => appL10n.commonEngineUnreachable;
  static String get limit => appL10n.stateTerminalLimit;
  static String get startFailed => appL10n.stateTerminalStartFailed;
  static String get disabledOnHost => appL10n.stateTerminalDisabledOnHost;

  static bool isDisabledOnHost(Object error) => switch (error) {
    DshRemoteException(code: 'TERMINAL_DISABLED') => true,
    ParallelWaitError(:final errors) => switch (errors) {
      (final dart_async.AsyncError? a, final dart_async.AsyncError? b) => [
        a?.error,
        b?.error,
      ].nonNulls.any(isDisabledOnHost),
      _ => false,
    },
    _ => false,
  };
}


class _Link {
  _Link(this.id);

  final String id;
  String? shellPath;
  String? cwd;
  TerminalAttachment? attachment;
  StreamSubscription<TerminalFrame>? frames;
  StreamSubscription<void>? retain;
  bool retained = false;

  bool wanted = false;

  void Function()? onRetained;

  int generation = 0;

  void detach() {
    unawaited(frames?.cancel());
    frames = null;
    final old = attachment;
    attachment = null;
    if (old != null) unawaited(old.close());
  }

  void dispose() {
    generation++;
    detach();
    unawaited(retain?.cancel());
    retain = null;
    retained = false;
    onRetained = null;
  }
}

class TerminalWorkspace extends Notifier<TerminalWorkspaceState> {
  TerminalWorkspace(this.sessionId);

  final String sessionId;

  static const _shellKey = 'terminal.shell';

  TerminalBackend? _backend;
  final Map<String, _Link> _links = {};
  StreamSubscription<void>? _reconnects;
  List<TerminalShell>? _shells;
  (int, int)? _viewSize;
  Completer<void>? _sized;

  @visibleForTesting
  static Duration viewSizeWait = const Duration(milliseconds: 400);

  @visibleForTesting
  static Duration resizeSettle = const Duration(milliseconds: 150);
  final Map<String, Timer> _resizes = {};

  int _epoch = 0;

  @override
  TerminalWorkspaceState build() {
    final backend = ref.watch(terminalBackendProvider(sessionId));
    final epoch = ++_epoch;
    _backend = backend;
    ref.onDispose(() => _teardown(epoch));
    if (backend == null) return const TerminalWorkspaceState(loading: false, offline: true);
    if (!backend.supported) return const TerminalWorkspaceState(loading: false, supported: false);
    _reconnects = backend.reconnected.listen((_) => reconnectAll());
    if (backend.offOnHost) return TerminalWorkspaceState(loading: false, error: TerminalCopy.disabledOnHost);
    scheduleMicrotask(() => _load(epoch));
    return const TerminalWorkspaceState();
  }

  void _teardown(int epoch) {
    if (epoch == _epoch) _epoch++;
    unawaited(_reconnects?.cancel());
    _reconnects = null;
    for (final link in _links.values) {
      link.dispose();
    }
    _links.clear();
    for (final timer in _resizes.values) {
      timer.cancel();
    }
    _resizes.clear();
    _shells = null;
    final sized = _sized;
    _sized = null;
    if (sized != null && !sized.isCompleted) sized.complete();
  }

  bool _stale(int epoch) => epoch != _epoch || !ref.mounted;


  String? startIn;

  Future<void> _load(int epoch) async {
    final backend = _backend;
    if (backend == null || _stale(epoch)) return;
    try {
      final (environment, list) = await (backend.environment(), backend.list()).wait;
      if (_stale(epoch)) return;
      final tabs = [
        for (final info in list)
          TerminalTab(
            id: info.id,
            terminal: _placeholder(info.id),
            title: info.title,
            phase: info.running ? TerminalPhase.connecting : TerminalPhase.ended,
            info: info,
          ),
      ];
      final running = tabs.where((t) => t.info?.running ?? false);
      state = state.copyWith(
        loading: false,
        clearError: true,
        environment: environment,
        tabs: tabs,
        selectedId: (running.isEmpty ? tabs.firstOrNull : running.first)?.id,
      );
      for (final tab in tabs) {
        final link = _links.putIfAbsent(tab.id, () => _Link(tab.id));
        if (tab.id == state.selectedId) {
          _connect(tab.id);
        } else {
          _hold(link);
        }
      }
      if (tabs.isEmpty) await newTerminal();
    } on Object catch (error) {
      if (_stale(epoch)) return;
      final message = TerminalCopy.isDisabledOnHost(error) ? TerminalCopy.disabledOnHost : TerminalCopy.offline;
      state = state.copyWith(loading: false, error: message);
    }
  }

  Future<void> reload() async {
    if (_backend == null || state.loading) return;
    state = state.copyWith(loading: true, clearError: true);
    await _load(_epoch);
  }


  void select(String id) {
    if (state.selectedId == id || _tab(id) == null) return;
    state = state.copyWith(selectedId: id);
    _show(id);
  }

  void _show(String id) {
    final tab = _tab(id);
    if (tab == null) return;
    final link = _links[id];
    final startable = switch (tab.phase) {
      TerminalPhase.starting || TerminalPhase.failed || TerminalPhase.missing => false,
      _ => true,
    };
    if (startable && (link == null || !link.wanted)) _connect(id);
  }

  Future<void> newTerminal({String? shellPath, String? replacing, String? cwd}) async {
    final backend = _backend;
    if (backend == null) return;
    final id = newTerminalId();
    final tab = TerminalTab(id: id, terminal: _placeholder(id));
    final tabs = [...state.tabs];
    final at = replacing == null ? -1 : tabs.indexWhere((t) => t.id == replacing);
    if (at >= 0) {
      tabs[at] = tab;
      _closeQuietly(replacing!);
    } else {
      tabs.add(tab);
    }
    state = state.copyWith(tabs: tabs, selectedId: id);
    _links[id] = _Link(id)
      ..shellPath = shellPath
      ..cwd = cwd ?? startIn;
    if (shellPath != null) unawaited(_rememberShell(shellPath));
    await _create(id);
  }

  Future<void> retry(String id) async {
    final tab = _tab(id);
    if (tab == null) return;
    if (tab.phase == TerminalPhase.failed) {
      await _create(id);
    } else {
      reconnect(id);
    }
  }

  void closeTab(String id) {
    final index = state.tabs.indexWhere((t) => t.id == id);
    if (index < 0) return;
    final tabs = [...state.tabs]..removeAt(index);
    var selected = state.selectedId;
    if (selected == id) {
      selected = tabs.isEmpty ? null : tabs[index.clamp(0, tabs.length - 1)].id;
    }
    state = TerminalWorkspaceState(
      loading: false,
      tabs: tabs,
      selectedId: selected,
      environment: state.environment,
      error: state.error,
    );
    _closeQuietly(id);
    if (selected != null) _show(selected);
  }

  Future<bool> rename(String id, String title) async {
    final backend = _backend;
    final tab = _tab(id);
    final next = title.trim();
    if (backend == null || tab == null || next.isEmpty || next == tab.title) return false;
    final epoch = _epoch;
    final previous = tab.title;
    _update(id, (t) => t.copyWith(title: next));
    try {
      var end = next.length > 120 ? 120 : next.length;
      if (end < next.length) {
        final before = next.codeUnitAt(end - 1);
        final after = next.codeUnitAt(end);
        if (before >= 0xD800 && before <= 0xDBFF && after >= 0xDC00 && after <= 0xDFFF) end--;
      }
      await backend.rename(id, next.substring(0, end));
      return true;
    } on Object {
      if (_stale(epoch)) return false;
      _update(id, (t) => t.copyWith(title: previous));
      return false;
    }
  }

  Future<List<TerminalShell>> shells() async {
    final cached = _shells;
    if (cached != null) return cached;
    final backend = _backend;
    if (backend == null) return const [];
    final epoch = _epoch;
    final shells = await backend.shells();
    if (_stale(epoch)) return const [];
    return _shells = shells;
  }


  void reconnect(String id) {
    final tab = _tab(id);
    if (tab == null || tab.phase == TerminalPhase.starting || tab.phase == TerminalPhase.failed) return;
    _connect(id);
  }

  void reconnectAll() {
    if (state.tabs.isEmpty && state.error != null) {
      unawaited(reload());
      return;
    }
    for (final tab in state.tabs) {
      final link = _links[tab.id];
      if (tab.phase == TerminalPhase.disconnected) {
        _connect(tab.id);
      } else if (link != null && !link.wanted && link.retain == null && tab.phase != TerminalPhase.missing) {
        _hold(link);
      }
    }
  }

  void send(String id, String data) => _links[id]?.attachment?.write(data);

  void resize(String id, int cols, int rows) {
    _viewSize = (cols, rows);
    final sized = _sized;
    if (sized != null && !sized.isCompleted) sized.complete();
    _resizes.remove(id)?.cancel();
    if (resizeSettle == Duration.zero) {
      _links[id]?.attachment?.resize(cols, rows);
      return;
    }
    _resizes[id] = Timer(resizeSettle, () {
      _resizes.remove(id);
      _links[id]?.attachment?.resize(cols, rows);
    });
  }


  TerminalTab? _tab(String id) {
    for (final tab in state.tabs) {
      if (tab.id == id) return tab;
    }
    return null;
  }

  void _update(String id, TerminalTab Function(TerminalTab tab) change) {
    final tabs = state.tabs;
    final index = tabs.indexWhere((t) => t.id == id);
    if (index < 0) return;
    state = state.copyWith(tabs: [...tabs]..[index] = change(tabs[index]));
  }

  Terminal _placeholder(String id) => _emulator(id, null, null);

  Terminal _emulator(String id, TerminalInfo? info, String? screen) {
    final scrollback = state.environment?.scrollback ?? TerminalEnvironment.defaults.scrollback;
    final terminal = Terminal(maxLines: (scrollback < 200 ? 200 : scrollback) + 200);
    if (info != null) terminal.resize(info.cols, info.rows);
    if (screen != null && screen.isNotEmpty) terminal.write(screen);
    terminal.onOutput = (data) => send(id, data);
    terminal.onResize = (cols, rows, _, _) => resize(id, cols, rows);
    return terminal;
  }

  Future<void> _create(String id) async {
    final backend = _backend;
    final link = _links[id];
    if (backend == null || link == null) return;
    final epoch = _epoch;
    _update(id, (t) => t.copyWith(phase: TerminalPhase.starting, clearMessage: true));
    final environment = state.environment ?? TerminalEnvironment.defaults;
    try {
      final shellPath = link.shellPath ?? await _preferredShell(backend);
      link.shellPath = shellPath;
      await _measured();
      if (_stale(epoch) || !_links.containsKey(id)) return;
      final (cols, rows) = _viewSize ?? (80, 24);
      final info = await backend.create(
        id,
        cols: cols.clamp(2, environment.maxCols),
        rows: rows.clamp(1, environment.maxRows),
        shellPath: shellPath,
        cwd: link.cwd,
      );
      if (_stale(epoch) || !_links.containsKey(id)) return;
      _update(id, (t) => t.copyWith(info: info, title: info.title));
      _connect(id);
    } on DshRemoteException catch (error) {
      if (_stale(epoch)) return;
      final message = switch (error.code) {
        'terminal/limit-reached' => TerminalCopy.limit,
        'TERMINAL_DISABLED' => TerminalCopy.disabledOnHost,
        _ => TerminalCopy.startFailed,
      };
      _update(id, (t) => t.copyWith(phase: TerminalPhase.failed, message: message));
    } on Object {
      if (_stale(epoch)) return;
      _update(id, (t) => t.copyWith(phase: TerminalPhase.failed, message: TerminalCopy.offline));
    }
  }

  Future<void> _measured() async {
    if (_viewSize != null || viewSizeWait == Duration.zero) return;
    final sized = _sized ??= Completer<void>();
    final timer = Timer(viewSizeWait, () {
      if (!sized.isCompleted) sized.complete();
    });
    await sized.future;
    timer.cancel();
  }

  void _hold(_Link link) {
    final backend = _backend;
    if (backend == null || link.retain != null) return;
    link.retained = false;
    link.retain = backend
        .retain(link.id)
        .listen(
          (_) {
            if (link.retained) return;
            link.retained = true;
            final pending = link.onRetained;
            link.onRetained = null;
            pending?.call();
          },
          onError: (Object error) {
            link
              ..retained = false
              ..retain = null
              ..onRetained = null;
            if (link.wanted) {
              _onError(link, link.generation, error);
            } else if (error is DshRemoteException && error.code == 'terminal/unavailable') {
              _update(link.id, (t) => t.copyWith(phase: TerminalPhase.missing, writable: false));
            }
          },
          onDone: () {
            link
              ..retained = false
              ..retain = null;
          },
        );
  }

  void _connect(String id) {
    final backend = _backend;
    final link = _links.putIfAbsent(id, () => _Link(id));
    if (backend == null) return;
    link
      ..detach()
      ..wanted = true;
    final token = ++link.generation;
    _update(id, (t) => t.copyWith(phase: TerminalPhase.connecting, writable: false));

    void attach() {
      if (token != link.generation) return;
      final attachment = backend.attach(id, state.environment ?? TerminalEnvironment.defaults);
      link.attachment = attachment;
      link.frames = attachment.frames.listen(
        (frame) => _onFrame(link, token, frame),
        onError: (Object error) => _onError(link, token, error),
        onDone: () => _onDone(link, token),
      );
    }

    if (link.retained && link.retain != null) {
      attach();
      return;
    }
    link.onRetained = attach;
    _hold(link);
  }

  void _onFrame(_Link link, int token, TerminalFrame frame) {
    if (token != link.generation) return;
    final id = link.id;
    final writable = link.attachment?.writable ?? false;
    switch (frame) {
      case TerminalSnapshot(:final info, :final screen):
        _update(
          id,
          (t) => t.copyWith(
            terminal: _emulator(id, info, screen),
            info: info,
            title: info.title,
            phase: info.running ? TerminalPhase.live : TerminalPhase.ended,
            writable: writable,
          ),
        );
      case TerminalOutput(:final data):
        _tab(id)?.terminal.write(data);
      case TerminalStatus(:final info):
        _update(
          id,
          (t) => t.copyWith(
            info: info,
            title: info.title,
            phase: info.running ? TerminalPhase.live : TerminalPhase.ended,
            writable: writable,
          ),
        );
      case TerminalAck(:final refusal):
        if (refusal != null) _update(id, (t) => t.copyWith(writable: false));
    }
  }

  void _onError(_Link link, int token, Object error) {
    if (token != link.generation) return;
    link.detach();
    final missing = error is DshRemoteException && error.code == 'terminal/unavailable';
    final off = TerminalCopy.isDisabledOnHost(error) ? TerminalCopy.disabledOnHost : null;
    _update(link.id, (t) {
      if (missing) return t.copyWith(phase: TerminalPhase.missing, writable: false);
      if (t.info != null && !t.info!.running) return t.copyWith(phase: TerminalPhase.ended, writable: false);
      return t.copyWith(phase: TerminalPhase.disconnected, writable: false, message: off, clearMessage: off == null);
    });
  }

  void _onDone(_Link link, int token) {
    if (token != link.generation) return;
    link.detach();
    _update(link.id, (t) => t.copyWith(phase: TerminalPhase.ended, writable: false));
  }

  void _closeQuietly(String id) {
    _links.remove(id)?.dispose();
    final backend = _backend;
    if (backend != null) unawaited(backend.close(id).catchError((Object _) {}));
  }

  Future<String?> _preferredShell(TerminalBackend backend) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final remembered = prefs.getString(_shellKey);
      if (remembered == null) return null;
      final installed = await shells();
      return installed.any((s) => s.path == remembered) ? remembered : null;
    } on Object {
      return null;
    }
  }

  Future<void> _rememberShell(String path) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_shellKey, path);
    } on Object catch (_) {}
  }
}

final terminalWorkspaceProvider = NotifierProvider.autoDispose
    .family<TerminalWorkspace, TerminalWorkspaceState, String>(TerminalWorkspace.new);


class TerminalFontSize extends Notifier<double> {
  static const min = 8.0;
  static const max = 24.0;
  static const fallback = 13.0;
  static const _key = 'terminal.fontSize';

  Timer? _save;

  @override
  double build() {
    ref.onDispose(() => _save?.cancel());
    unawaited(_restore());
    return fallback;
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getDouble(_key);
      if (saved != null && ref.mounted) state = saved.clamp(min, max);
    } on Object catch (_) {}
  }

  void set(double size) {
    final next = (size.clamp(min, max) * 2).roundToDouble() / 2;
    if (next == state) return;
    state = next;
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 400), () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setDouble(_key, next);
      } on Object catch (_) {}
    });
  }
}

final terminalFontSizeProvider = NotifierProvider<TerminalFontSize, double>(TerminalFontSize.new);
