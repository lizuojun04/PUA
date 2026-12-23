import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show VoidCallback, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

class _ControlListener {
  _ControlListener(this.sessionId, this.onUpdate, this.onReset);

  final String sessionId;
  final void Function(SessionControlUpdate update) onUpdate;
  final VoidCallback? onReset;
  bool active = true;
}

class SessionControlHub {
  SessionControlHub(this.client) : _generationNumber = client.mux.lastReadyGenerationNumber {
    _stateSub = client.mux.states.listen(_onMuxState);
    _generationSub = client.mux.generations.listen(_onGeneration);
    if (client.mux.state == DshConnectionState.connected) _attachStream();
  }

  final DshClient client;
  StreamSubscription<SessionControlUpdate>? _sub;
  StreamSubscription<DshConnectionState>? _stateSub;
  StreamSubscription<MuxGeneration>? _generationSub;
  Timer? _retryTimer;
  int _retryAttempt = 0;
  bool _authBlocked = false;
  bool _detaching = false;

  @visibleForTesting
  static Duration retryBaseDelay = const Duration(seconds: 1);

  int _generationNumber;
  int _cutSeq = 0;
  Object _resetScope = Object();

  Object get resetScope => _resetScope;
  SessionControlBaseline? _baseline;
  final Map<String, Map<String, SessionControlProjection>> _deltas = {};
  final Map<String, List<_ControlListener>> _bySession = {};
  final Set<_ControlListener> _listeners = {};
  final Map<(String, int, int), Future<SessionProjections?>> _inFlight = {};
  bool _disposed = false;

  static bool _isRetryableStreamError(Object error) {
    if (error is DshTransportException || error is DshCarrierLostException) return true;
    if (error is DshRemoteException) {
      return error.code == 'RPC_TIMEOUT' ||
          error.code == 'gateway/timeout' ||
          error.code == 'gateway/unavailable' ||
          error.code == 'gateway/internal';
    }
    return false;
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void _scheduleRetry() {
    if (_disposed || _sub != null || _retryTimer != null || _authBlocked) return;
    if (_listeners.isEmpty || client.mux.state != DshConnectionState.connected) return;
    final shift = _retryAttempt > 4 ? 4 : _retryAttempt;
    _retryAttempt++;
    final delay = retryBaseDelay * (1 << shift);
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (_disposed || _sub != null || _authBlocked) return;
      if (_listeners.isEmpty || client.mux.state != DshConnectionState.connected) return;
      _attachStream();
    });
  }

  void _attachStream() {
    if (_disposed || _sub != null || _detaching) return;
    _cancelRetry();
    StreamSubscription<SessionControlUpdate>? sub;
    var ended = false;
    void detach({Object? error}) {
      ended = true;
      final wasCurrent = sub == null || identical(_sub, sub);
      if (sub != null && identical(_sub, sub)) _sub = null;
      if (!wasCurrent || _disposed) return;
      _authBlocked = error == null || !_isRetryableStreamError(error);
      _cancelRetry();
      if (!_authBlocked) _scheduleRetry();
      _detaching = true;
      try {
        _clearCut();
      } finally {
        _detaching = false;
        if (_listeners.isEmpty) {
          _cancelRetry();
        } else if (!_authBlocked) {
          _scheduleRetry();
        }
      }
    }

    sub = client.watchSessionControl().listen(
      _onUpdate,
      onError: (Object error) => detach(error: error),
      onDone: detach,
      cancelOnError: true,
    );
    if (!ended) _sub = sub;
  }

  void _clearCut() {
    _cutSeq++;
    _resetScope = Object();
    _baseline = null;
    _deltas.clear();
    for (final entry in List.of(_listeners)) {
      if (_disposed) return;
      if (!entry.active) continue;
      try {
        entry.onReset?.call();
      } catch (error, stack) {
        scheduleMicrotask(() => Zone.current.handleUncaughtError(error, stack));
      }
    }
  }

  void _reconcileConnection() {
    final current = client.mux.lastReadyGenerationNumber;
    if (current != _generationNumber) {
      _generationNumber = current;
      _authBlocked = false;
      _retryAttempt = 0;
      _cancelRetry();
      _clearCut();
    } else if (_generationNumber > 0 &&
        client.mux.state != DshConnectionState.connected &&
        (_baseline != null || _deltas.isNotEmpty)) {
      _clearCut();
    }
  }

  void _onMuxState(DshConnectionState state) {
    if (_disposed) return;
    if (state != DshConnectionState.connected) {
      _cancelRetry();
      _clearCut();
      return;
    }
    _authBlocked = false;
    _retryAttempt = 0;
    _reconcileConnection();
    if (_sub == null) _attachStream();
  }

  void _onGeneration(MuxGeneration generation) {
    if (_disposed) return;
    _authBlocked = false;
    _retryAttempt = 0;
    _reconcileConnection();
    if (_sub == null) _attachStream();
  }

  bool hasResidentBaseline(String sessionId) {
    _reconcileConnection();
    return _baseline?.projections.containsKey(sessionId) ?? false;
  }

  bool hasResidentProjection(String sessionId, String key) {
    _reconcileConnection();
    return (_baseline?.projections[sessionId]?.has(key) ?? false) || (_deltas[sessionId]?.containsKey(key) ?? false);
  }

  VoidCallback subscribe(
    String sessionId,
    void Function(SessionControlUpdate update) onUpdate, {
    VoidCallback? onReset,
  }) {
    final entry = _ControlListener(sessionId, onUpdate, onReset);
    void cancel() {
      if (!entry.active) return;
      entry.active = false;
      _listeners.remove(entry);
      final list = _bySession[sessionId];
      list?.remove(entry);
      if (list != null && list.isEmpty) _bySession.remove(sessionId);
      if (_listeners.isEmpty && !_detaching) _cancelRetry();
    }

    if (_disposed) {
      entry.active = false;
      return cancel;
    }

    _listeners.add(entry);
    _reconcileConnection();
    if (_sub == null && _retryTimer == null && !_authBlocked && client.mux.state == DshConnectionState.connected) {
      _attachStream();
    }
    if (_baseline == null && !(_deltas[sessionId]?.isNotEmpty ?? false)) {
      _bySession.putIfAbsent(sessionId, () => []).add(entry);
      return cancel;
    }

    scheduleMicrotask(() {
      if (!entry.active || _disposed) return;
      _reconcileConnection();
      if (_baseline case final baseline?) {
        entry.onUpdate(baseline);
        if (!entry.active || _disposed) return;
      }
      final sessionDeltas = _deltas[sessionId];
      if (sessionDeltas != null && sessionDeltas.isNotEmpty) {
        final sorted = sessionDeltas.values.toList()..sort((a, b) => a.seq.compareTo(b.seq));
        for (final delta in sorted) {
          if (!entry.active || _disposed) return;
          entry.onUpdate(delta);
        }
      }
      if (entry.active && !_disposed) {
        _bySession.putIfAbsent(sessionId, () => []).add(entry);
      }
    });
    return cancel;
  }

  Future<SessionProjections?> projections(String sessionId, {bool fresh = false}) {
    if (fresh) return client.projections(sessionId);
    _reconcileConnection();
    final key = (sessionId, client.mux.lastReadyGenerationNumber, _cutSeq);
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final future = client.projections(sessionId);
    _inFlight[key] = future;
    void clear() {
      if (identical(_inFlight[key], future)) _inFlight.remove(key);
    }

    future.then<void>((_) => clear(), onError: (Object _, StackTrace _) => clear());
    return future;
  }

  void _onUpdate(SessionControlUpdate update) {
    if (_disposed) return;
    _retryAttempt = 0;
    _cancelRetry();
    _reconcileConnection();
    switch (update) {
      case SessionControlBaseline():
        _cutSeq++;
        _baseline = update;
        _deltas.clear();
        final targets = [for (final list in _bySession.values) ...list];
        for (final entry in targets) {
          if (_disposed) return;
          if (entry.active) entry.onUpdate(update);
        }
      case SessionControlProjection(:final sessionId, :final key, :final seq):
        final sessionDeltas = _deltas.putIfAbsent(sessionId, () => {});
        final previous = sessionDeltas[key];
        if (previous == null || seq > previous.seq) {
          sessionDeltas[key] = update;
        }
        final list = _bySession[sessionId];
        if (list == null || list.isEmpty) return;
        for (final entry in List.of(list)) {
          if (_disposed) return;
          if (entry.active) entry.onUpdate(update);
        }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelRetry();
    for (final entry in _listeners) {
      entry.active = false;
    }
    _listeners.clear();
    _bySession.clear();
    _deltas.clear();
    _inFlight.clear();
    final stateSub = _stateSub;
    final generationSub = _generationSub;
    final sub = _sub;
    _stateSub = null;
    _generationSub = null;
    _sub = null;
    unawaited(stateSub?.cancel());
    unawaited(generationSub?.cancel());
    unawaited(sub?.cancel());
  }
}

final sessionControlHubProvider = Provider.autoDispose.family<SessionControlHub, DshClient>((ref, client) {
  final hub = SessionControlHub(client);
  ref.onDispose(hub.dispose);
  return hub;
});
