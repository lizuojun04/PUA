import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'runtime_bridge.dart' show RuntimeBackgroundTask;
import 'runtime_state.dart';

import '../state/chat_state.dart';
import '../state/hosts_state.dart';
import '../state/notify_state.dart' show appForegroundProvider;
import '../state/sessions_state.dart';

abstract final class BackgroundPausePolicy {
  static const suspendedAfter = Duration(seconds: 10);

  static bool onReturn({
    required Duration away,
    required bool local,
    required bool wasRunning,
    required bool running,
    bool keptRunning = false,
    bool continued = false,
  }) => local && wasRunning && running && !keptRunning && !continued && away >= suspendedAfter;
}

class BackgroundPauseController extends Notifier<bool> {
  @visibleForTesting
  static Duration shownFor = const Duration(seconds: 8);

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  DateTime? _since;
  bool _wasRunning = false;

  bool _taskHeld = false;
  bool _taskLost = false;
  Timer? _timer;

  @override
  bool build() {
    ref.listen(appForegroundProvider, (_, foreground) => _onScreen(foreground));
    ref.listen(activeHostProvider, (_, host) {
      if (!host.isLocal) dismiss();
    });
    ref.listen(localRuntimeProvider.select((runtime) => runtime.status.backgroundTask), (_, task) => _onTask(task));
    ref.onDispose(() => _timer?.cancel());
    return false;
  }

  bool get _turnRunning {
    final sessionId = ref.read(currentSessionProvider);
    return sessionId != null && ref.exists(chatProvider(sessionId)) && ref.read(chatProvider(sessionId)).running;
  }

  void _onTask(RuntimeBackgroundTask? task) {
    if (_since == null) return;
    if (task?.longRunning == true) {
      _taskHeld = true;
    } else if (_taskHeld && task?.foreground != true) {
      _taskLost = true;
    }
  }

  void _onScreen(bool foreground) {
    if (!foreground) {
      dismiss();
      _since = now();
      _wasRunning = _turnRunning;
      _taskHeld = _taskLost = false;
      return;
    }
    final since = _since;
    _since = null;
    if (since == null) return;
    final due = BackgroundPausePolicy.onReturn(
      away: now().difference(since),
      local: ref.read(activeHostProvider).isLocal,
      wasRunning: _wasRunning,
      running: _turnRunning,
      keptRunning: _taskHeld && !_taskLost,
      continued: ref.read(localRuntimeProvider).status.continuedRun,
    );
    if (!due) return;
    state = true;
    _timer = Timer(shownFor, dismiss);
  }

  void dismiss() {
    _timer?.cancel();
    _timer = null;
    state = false;
  }
}

final backgroundPauseProvider = NotifierProvider<BackgroundPauseController, bool>(BackgroundPauseController.new);
