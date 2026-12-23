import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'chat_error_text.dart';
import 'chat_state.dart';
import 'connection_state.dart';

abstract interface class GoalBackend {
  bool get canRead;

  bool get canChange;

  Future<GoalView?> read(String sessionId);
  Future<GoalView> edit(String sessionId, GoalRef ref, String objective);
  Future<GoalView> pause(String sessionId, GoalRef ref);
  Future<GoalView> resume(String sessionId, GoalRef ref);
  Future<GoalRef> clear(String sessionId, GoalRef ref);

  Stream<GoalActivationChange> get activationChanges;

  Stream<void> get hostReady;
}

class DshGoalBackend implements GoalBackend {
  DshGoalBackend(this.client);

  final DshClient client;

  @override
  bool get canRead => client.canReadGoal;

  @override
  bool get canChange => client.canChangeGoal;

  @override
  Future<GoalView?> read(String sessionId) => client.goal(sessionId);

  @override
  Future<GoalView> edit(String sessionId, GoalRef ref, String objective) =>
      client.editGoal(sessionId, ref, objective: objective);

  @override
  Future<GoalView> pause(String sessionId, GoalRef ref) => client.pauseGoal(sessionId, ref);

  @override
  Future<GoalView> resume(String sessionId, GoalRef ref) => client.resumeGoal(sessionId, ref);

  @override
  Future<GoalRef> clear(String sessionId, GoalRef ref) => client.clearGoal(sessionId, ref);

  @override
  Stream<GoalActivationChange> get activationChanges => client.goalActivationChanges;

  @override
  Stream<void> get hostReady => client.hostEvents.where((e) => e is HostReadyEvent);
}

final goalBackendProvider = Provider<GoalBackend?>((ref) {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  return client == null ? null : DshGoalBackend(client);
});

@immutable
class DockGoal {
  const DockGoal({required this.projection, this.activation, this.busy = false, this.canChange = true});

  final GoalProjection projection;

  final GoalActivation? activation;

  final bool busy;

  final bool canChange;

  GoalSnapshot get goal => projection.goal;
  GoalRef get ref => goal.ref;
  GoalPhase get phase => goal.phase;

  bool get disarmed => phase == GoalPhase.active && activation == GoalActivation.disarmed;

  bool get stopped => phase == GoalPhase.paused || disarmed;

  bool get canPause => phase == GoalPhase.active && !disarmed;

  bool get canResume => phase == GoalPhase.paused || disarmed;

  @override
  bool operator ==(Object other) =>
      other is DockGoal &&
      other.projection == projection &&
      other.activation == activation &&
      other.busy == busy &&
      other.canChange == canChange;

  @override
  int get hashCode => Object.hash(projection, activation, busy, canChange);
}

class GoalDockController extends Notifier<DockGoal?> {
  GoalDockController(this.sessionId);

  final String sessionId;

  GoalProjection? _logged;

  GoalView? _ahead;

  GoalRef? _cleared;

  ({GoalRef ref, GoalActivation? activation})? _activation;

  bool _busy = false;
  bool _running = false;

  int _readEpoch = 0;
  int _eventEpoch = 0;

  GoalBackend? get _backend => ref.read(goalBackendProvider);

  @override
  DockGoal? build() {
    final backend = ref.watch(goalBackendProvider);
    _ahead = null;
    _cleared = null;
    _activation = null;
    _busy = false;
    _readEpoch++;
    if (backend != null) {
      final changes = backend.activationChanges
          .where((c) => c.sessionId == sessionId)
          .listen(_onActivation, onError: (Object _) {});
      final ready = backend.hostReady.listen((_) => _onHostReady(), onError: (Object _) {});
      ref.onDispose(() {
        unawaited(changes.cancel());
        unawaited(ready.cancel());
      });
    }
    final chat = ref.read(chatProvider(sessionId));
    _logged = chat.goal;
    _running = chat.running;
    ref.listen(
      chatProvider(sessionId).select((s) => (goal: s.goal, running: s.running)),
      (_, next) => _onChat(next.goal, next.running),
    );
    _ensureActivation();
    return _compose();
  }

  void _publish() {
    if (ref.mounted) state = _compose();
  }

  GoalProjection? get _current {
    final logged = _logged;
    final ahead = _ahead;
    if (ahead != null &&
        logged != null &&
        logged.goal.id == ahead.goal.id &&
        logged.goal.revision < ahead.goal.revision) {
      return ahead.projection;
    }
    return logged;
  }

  DockGoal? _compose() {
    final current = _current;
    if (current == null || current.goal.phase == GoalPhase.complete) {
      return null;
    }
    final cleared = _cleared;
    if (cleared != null && cleared.id == current.goal.id && current.goal.revision < cleared.revision) {
      return null;
    }
    final known = _activation;
    return DockGoal(
      projection: current,
      activation: known != null && known.ref == current.goal.ref ? known.activation : null,
      busy: _busy,
      canChange: _backend?.canChange ?? false,
    );
  }

  void _onChat(GoalProjection? logged, bool running) {
    final runningChanged = running != _running;
    _running = running;
    if (logged != _logged) {
      _logged = logged;
      final ahead = _ahead;
      if (ahead != null &&
          (logged == null || logged.goal.id != ahead.goal.id || logged.goal.revision >= ahead.goal.revision)) {
        _ahead = null;
      }
      final cleared = _cleared;
      if (cleared != null &&
          (logged == null || logged.goal.id != cleared.id || logged.goal.revision >= cleared.revision)) {
        _cleared = null;
      }
    }
    _ensureActivation(force: runningChanged);
    _publish();
  }

  void _onActivation(GoalActivationChange change) {
    _eventEpoch++;
    _readEpoch++;
    final changed = change.ref;
    _activation = changed == null ? null : (ref: changed, activation: change.activation);
    _publish();
  }

  void _onHostReady() {
    _eventEpoch++;
    _ensureActivation(force: true);
  }

  void _ensureActivation({bool force = false}) {
    final current = _current;
    if (current == null || current.goal.phase != GoalPhase.active) return;
    final goalRef = current.goal.ref;
    final known = _activation;
    if (known != null && known.ref == goalRef && !force) return;
    if (known == null || known.ref != goalRef) {
      _activation = (ref: goalRef, activation: null);
    }
    unawaited(_read(goalRef));
  }

  Future<void> _read(GoalRef goalRef) async {
    final backend = _backend;
    if (backend == null || !backend.canRead) return;
    final read = ++_readEpoch;
    final events = _eventEpoch;
    try {
      final view = await backend.read(sessionId);
      if (!ref.mounted || read != _readEpoch || events != _eventEpoch) return;
      if (view == null || view.ref != goalRef) return;
      _activation = (ref: view.ref, activation: view.activation);
      _publish();
    } catch (e) {
      debugPrint('goals/get: $e');
    }
  }


  Future<String?> edit(String objective) {
    final text = objective.trim();
    if (text.isEmpty) return Future.value(appL10n.stateGoalEmpty);
    return _mutate(appL10n.commonSaveFailed, (b, r) => b.edit(sessionId, r, text));
  }

  Future<String?> pause() => _mutate(appL10n.stateGoalPauseFailed, (b, r) => b.pause(sessionId, r));

  Future<String?> resume() => _mutate(appL10n.stateGoalResumeFailed, (b, r) => b.resume(sessionId, r));

  Future<String?> clear() async {
    final shown = state;
    final backend = _backend;
    if (shown == null) return null;
    if (backend == null) return appL10n.stateGoalClearOffline;
    if (_busy) return null;
    _setBusy(true);
    try {
      final tombstone = await backend.clear(sessionId, shown.ref);
      if (ref.mounted) _cleared = tombstone;
      return null;
    } catch (e) {
      return goalErrorText(e, action: appL10n.stateGoalClearFailed);
    } finally {
      _setBusy(false);
    }
  }

  Future<String?> _mutate(String action, Future<GoalView> Function(GoalBackend backend, GoalRef ref) call) async {
    final shown = state;
    final backend = _backend;
    if (shown == null) return null;
    if (backend == null) return appL10n.stateGoalActionOffline(action);
    if (_busy) return null;
    _setBusy(true);
    try {
      final view = await call(backend, shown.ref);
      if (ref.mounted) {
        _eventEpoch++;
        _ahead = view;
        _activation = (ref: view.ref, activation: view.activation);
      }
      return null;
    } catch (e) {
      return goalErrorText(e, action: action);
    } finally {
      _setBusy(false);
    }
  }

  void _setBusy(bool busy) {
    if (!ref.mounted) return;
    _busy = busy;
    _publish();
  }
}

final goalDockProvider = NotifierProvider.autoDispose.family<GoalDockController, DockGoal?, String>(
  GoalDockController.new,
);

String goalErrorText(Object error, {required String action}) {
  if (error is DshRemoteException) {
    final reason = switch (error.code) {
      'GOAL_STALE_REVISION' => appL10n.stateGoalStale,
      'GOAL_NOT_FOUND' => appL10n.stateGoalMissing,
      'GOAL_AGENT_NOT_LIVE' => appL10n.stateGoalChatNotReady,
      'GOAL_INVALID_OBJECTIVE' || 'GOAL_INVALID_EDIT' => appL10n.stateGoalEmpty,
      'GOAL_INVALID_TRANSITION' when error.message.contains('exhausted') => appL10n.stateGoalTurnsExhausted,
      'GOAL_INVALID_TRANSITION' => appL10n.stateGoalStateChanged,
      _ => null,
    };
    if (reason != null) {
      debugPrint('$action: $error');
      return appL10n.stateActionReason(action, reason);
    }
  }
  return chatErrorText(error, action: action);
}
