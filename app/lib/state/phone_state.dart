import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../phone/phone_channel.dart';
import '../l10n/l10n.dart';
import '../runtime/runtime_bridge.dart';
import '../runtime/runtime_state.dart';
import 'android_features.dart';
import 'connection_state.dart';
import 'engine_control.dart';
import 'hosts_state.dart';

export '../phone/phone_channel.dart';

final phoneChannelProvider = Provider<PhoneChannel>((ref) => PhoneChannel());

class PhoneState {
  const PhoneState({
    this.status = const PhoneStatus.notReady(),
    this.loaded = false,
    this.policies,
    this.retained = const [],
    this.log = const [],
    this.toggling = false,
    this.retryingCleanup = const {},
    this.disclosureAccepted = false,
  });

  final PhoneStatus status;

  final bool loaded;

  final PhonePolicies? policies;

  final List<String> retained;

  final List<PhoneLogEntry> log;

  final bool toggling;

  final Set<int> retryingCleanup;

  final bool disclosureAccepted;

  PhoneState copyWith({
    PhoneStatus? status,
    bool? loaded,
    PhonePolicies? policies,
    List<String>? retained,
    List<PhoneLogEntry>? log,
    bool? toggling,
    Set<int>? retryingCleanup,
    bool? disclosureAccepted,
  }) => PhoneState(
    status: status ?? this.status,
    loaded: loaded ?? this.loaded,
    policies: policies ?? this.policies,
    retained: retained ?? this.retained,
    log: log ?? this.log,
    toggling: toggling ?? this.toggling,
    retryingCleanup: retryingCleanup ?? this.retryingCleanup,
    disclosureAccepted: disclosureAccepted ?? this.disclosureAccepted,
  );
}

class PhoneToggleResult {
  const PhoneToggleResult({required this.ok, this.restarting = false});

  final bool ok;

  final bool restarting;
}

class PhoneController extends Notifier<PhoneState> {
  static const disclosureKey = 'phone_disclosure_v1';

  static const confirmPendingKey = 'phone_confirm_pending';

  StreamSubscription<PhoneStatus>? _sub;
  Future<bool>? _applying;
  int? _statusRevision;

  PhoneChannel get _channel => ref.read(phoneChannelProvider);

  @override
  PhoneState build() {
    ref.onDispose(() => _sub?.cancel());
    unawaited(_loadDisclosure());
    unawaited(refresh());
    return const PhoneState();
  }

  Future<void> _loadDisclosure() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final accepted = prefs.getBool(disclosureKey) ?? false;
      if (ref.mounted && accepted) {
        state = state.copyWith(disclosureAccepted: true);
      }
    } catch (_) {
    }
  }

  Future<bool> refresh() async {
    final ready = await refreshStatus();
    if (!ref.mounted || !ready) return false;
    await Future.wait([refreshPolicies(), refreshLog()]);
    return ready;
  }

  Future<bool> refreshStatus() async {
    final revisionAtRequest = _statusRevision;
    final status = await _channel.status();
    if (!ref.mounted) return false;
    if (!status.ready) {
      if (_statusRevision != revisionAtRequest) return false;
      if (_statusRevision != null) {
        state = state.copyWith(status: state.status.copyWith(ready: false, error: status.error), loaded: true);
      } else {
        _apply(status);
      }
      return false;
    }
    final accepted = _apply(status);
    if (accepted) {
      _sub ??= _channel.statusChanges.listen(_apply, onError: (_) {});
    }
    return accepted;
  }

  bool _apply(PhoneStatus status) {
    if (!ref.mounted) return false;
    final revision = status.statusRevision;
    if (status.statusRevisionPresent && revision == null) return false;
    final previous = _statusRevision;
    if (previous != null && (revision == null || revision <= previous)) return false;
    if (revision != null) _statusRevision = revision;
    final taskEnded = state.status.task.active && !status.task.active;
    state = state.copyWith(status: status, loaded: true);
    if (taskEnded) unawaited(refreshLog());
    return true;
  }

  Future<void> refreshPolicies() async {
    final policies = await _channel.getPolicies();
    if (!ref.mounted) return;
    if (policies == null) {
      final current = state.policies;
      if (current != null) {
        state = state.copyWith(policies: current.withLocalOcrEnabled(null).withAutoDismissEnabled(null));
      }
      return;
    }
    state = state.copyWith(policies: policies);
    if (await _pendingConfirmMode() != null && ref.mounted) {
      unawaited(applyPendingConfirmMode());
    }
  }

  Future<void> refreshLog({int limit = 50}) async {
    final log = await _channel.actionLog(limit: limit);
    if (!ref.mounted) return;
    final sorted = [...log];
    if (sorted.every((e) => e.time != null)) {
      sorted.sort((a, b) => b.time!.compareTo(a.time!));
    }
    state = state.copyWith(log: List.unmodifiable(sorted));
  }

  Future<void> acceptDisclosure() async {
    state = state.copyWith(disclosureAccepted: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(disclosureKey, true);
    } catch (_) {}
  }

  Future<PhoneToggleResult> setEnabled(bool enabled) async {
    if (state.toggling) return const PhoneToggleResult(ok: false);
    final runtime = ref.read(localRuntimeProvider).status;
    if (enabled && runtime.inSafeMode) {
      return const PhoneToggleResult(ok: false);
    }
    state = state.copyWith(toggling: true);
    var restarting = false;
    try {
      final ok = await _channel.setEnabled(enabled);
      if (!ref.mounted) return PhoneToggleResult(ok: ok);
      if (!ok) return const PhoneToggleResult(ok: false);
      state = state.copyWith(status: state.status.copyWith(enabled: enabled));
      final now = ref.read(localRuntimeProvider).status;
      if (!now.inSafeMode && (now.phase == RuntimePhase.running || now.phase == RuntimePhase.starting)) {
        restarting = true;
        unawaited(EngineControl.restart(ref.container));
      }
      unawaited(refreshStatus());
      return PhoneToggleResult(ok: true, restarting: restarting);
    } finally {
      if (ref.mounted) state = state.copyWith(toggling: false);
    }
  }

  Future<bool> openAccessibilitySettings() => _channel.openAccessibilitySettings();

  Future<PhoneResult> grantSecureSettings() => _thenRefresh(_channel.grantSecureSettings());

  Future<bool> openAppDetails() => _channel.openAppDetails();

  Future<ScreenTestResult> testScreen() => _channel.testScreen();

  Future<bool> stopTask({int? taskId}) async {
    final id = taskId ?? (state.status.taskProtocol == 1 ? state.status.task.id : null);
    if (state.status.taskProtocol == 1 && id == null) return false;
    final ok = await _channel.stopTask(taskId: id);
    unawaited(refreshStatus());
    return ok;
  }

  Future<bool?> retryTaskCleanup(int taskId) async {
    if (state.retryingCleanup.contains(taskId)) return null;
    state = state.copyWith(retryingCleanup: {...state.retryingCleanup, taskId});
    try {
      return await _channel.retryTaskCleanup(taskId);
    } finally {
      if (ref.mounted) {
        state = state.copyWith(retryingCleanup: {...state.retryingCleanup}..remove(taskId));
        unawaited(refreshStatus());
      }
    }
  }

  Future<bool> acknowledgeTaskInterruption(String batchToken) async {
    final ok = await _channel.acknowledgeTaskInterruption(batchToken);
    await refreshStatus();
    return ok;
  }

  Future<bool> retryTaskInterruptionStorage() async {
    final ok = await _channel.retryTaskInterruptionStorage();
    await refreshStatus();
    return ok;
  }

  Future<bool> resumeTask(int taskId) async {
    final ok = await _channel.resumeTask(taskId);
    unawaited(refreshStatus());
    return ok;
  }

  Future<bool> pauseTask(int taskId, bool paused) async {
    final ok = await _channel.pauseTask(taskId, paused);
    unawaited(refreshStatus());
    return ok;
  }

  Future<PhoneResult> setBackgroundMode(PhoneBackgroundMode mode) => _thenRefresh(_channel.setBackgroundMode(mode));

  Future<PhoneResult> setBackgroundViewport(PhoneBackgroundViewport preset) =>
      _thenRefresh(_channel.setBackgroundViewport(preset));

  Future<PhoneResult> setBackgroundParallelLimit(int limit) async {
    final result = await _channel.setBackgroundParallelLimit(limit);
    if (ref.mounted) await refreshStatus();
    return result;
  }

  Future<bool> setBackgroundPreview(bool enabled) => _thenRefresh(_channel.setBackgroundPreview(enabled));

  Future<PhoneResult> setPrivilegedMode(PhonePrivilegedMode mode) =>
      _ifSupported(mode, () => _channel.setPrivilegedMode(mode));

  Future<PhoneResult> setBackgroundKeep(PhonePrivilegedMode mode, bool enabled) =>
      _ifSupported(mode, () => _channel.setBackgroundKeep(mode, enabled));

  Future<PhoneResult> prepareRoot() => _ifSupported(PhonePrivilegedMode.root, _channel.prepareRoot);

  Future<PhoneResult> _ifSupported(PhonePrivilegedMode mode, Future<PhoneResult> Function() action) =>
      state.status.background.supportedModes.contains(mode)
      ? _thenRefresh(action())
      : Future.value(PhoneResult(false, appL10n.phonePrivilegedUpgrade));

  Future<bool> requestPrivilegedPermission(PhonePrivilegedMode mode) {
    final background = state.status.background;
    if (mode != PhonePrivilegedMode.shizuku && mode != PhonePrivilegedMode.sui) return Future.value(false);
    if (!background.supportedModes.contains(mode)) return Future.value(false);
    final provider = mode == PhonePrivilegedMode.sui ? 'sui' : background.shizuku.provider;
    return provider == null ? requestShizukuPermission() : _thenRefresh(_channel.requestPrivilegedPermission(provider));
  }

  Future<bool> requestShizukuPermission() => _thenRefresh(_channel.requestShizukuPermission());

  Future<PhoneResult> adbStartPairing() => _thenRefresh(_channel.adbStartPairing());

  Future<PhoneResult> adbPair(String code, {int? port}) => _thenRefresh(_channel.adbPair(code, port: port));

  Future<PhoneResult> adbConnect({int? port}) => _thenRefresh(_channel.adbConnect(port: port));

  Future<bool> setRule(String package, AppRule rule) async {
    final current = state.policies;
    if (current == null) return false;
    final next = current.withRule(package, rule);
    final ok = await _channel.setPolicies(next);
    if (!ok || !ref.mounted) return false;
    state = state.copyWith(
      policies: _acceptedPolicyWrite(next),
      retained: state.retained.contains(package) ? state.retained : [...state.retained, package],
    );
    return true;
  }

  Future<bool> setAlwaysAllow({required bool enabled, required List<String> packages}) async {
    final current = state.policies;
    if (current == null) return false;
    final next = current.withAlwaysAllow(enabled: enabled, packages: packages);
    final ok = await _channel.setPolicies(next);
    if (!ok || !ref.mounted) return false;
    state = state.copyWith(policies: _acceptedPolicyWrite(next));
    return true;
  }

  Future<bool> setConfirmMode(PhoneConfirmMode mode) async {
    final current = state.policies;
    if (current == null) return false;
    final next = current.withConfirmMode(mode);
    final ok = await _channel.setPolicies(next);
    if (!ok || !ref.mounted) return false;
    state = state.copyWith(policies: _acceptedPolicyWrite(next));
    await _clearPendingConfirmMode();
    return true;
  }

  PhonePolicies? _acceptedPolicyWrite(PhonePolicies written) {
    final current = state.policies;
    if (current == null) return null;
    return PhonePolicies(
      denyPackages: written.denyPackages,
      confirmEveryWritePackages: written.confirmEveryWritePackages,
      alwaysAllowEnabled: written.alwaysAllowEnabled,
      alwaysAllowPackages: written.alwaysAllowPackages,
      confirmMode: written.confirmMode,
      labels: current.labels,
      defaultDeny: current.defaultDeny,
      defaultConfirm: current.defaultConfirm,
      unlocks: current.unlocks,
      localOcrEnabled: current.localOcrEnabled,
      autoDismissEnabled: current.autoDismissEnabled,
    );
  }

  Future<bool> setLocalOcrEnabled(bool enabled) async {
    if (state.policies?.localOcrEnabled == null) return false;
    final ok = await _channel.setLocalOcrEnabled(enabled);
    if (!ref.mounted) return ok;
    final readback = await _channel.getPolicies();
    if (!ref.mounted) return ok;
    final current = state.policies;
    if (current != null) {
      state = state.copyWith(policies: current.withLocalOcrEnabled(readback?.localOcrEnabled));
    }
    return ok;
  }

  Future<bool> setAutoDismissEnabled(bool enabled) async {
    if (state.policies?.autoDismissEnabled == null) return false;
    final ok = await _channel.setAutoDismissEnabled(enabled);
    if (!ref.mounted) return ok;
    final readback = await _channel.getPolicies();
    if (!ref.mounted) return ok;
    final current = state.policies;
    if (current != null) {
      state = state.copyWith(policies: current.withAutoDismissEnabled(readback?.autoDismissEnabled));
    }
    return ok;
  }

  Future<bool> chooseConfirmMode(PhoneConfirmMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(confirmPendingKey, mode.name);
    } catch (_) {
      return _applyPending(mode);
    }
    await _applying;
    return applyPendingConfirmMode();
  }

  Future<bool> applyPendingConfirmMode() => _applying ??= () async {
    try {
      final mode = await _pendingConfirmMode();
      return mode == null || await _applyPending(mode);
    } finally {
      _applying = null;
    }
  }();

  Future<bool> _applyPending(PhoneConfirmMode mode) async {
    if (state.policies == null) {
      await refreshStatus();
      if (!ref.mounted || !state.status.ready) return false;
      final policies = await _channel.getPolicies();
      if (!ref.mounted || policies == null) return false;
      state = state.copyWith(policies: policies);
    }
    return setConfirmMode(mode);
  }

  Future<PhoneConfirmMode?> _pendingConfirmMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return PhoneConfirmMode.values.asNameMap()[prefs.getString(confirmPendingKey)];
    } catch (_) {
      return null;
    }
  }

  Future<void> _clearPendingConfirmMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(confirmPendingKey)) await prefs.remove(confirmPendingKey);
    } catch (_) {}
  }

  Future<bool> setUnlock(PhoneUnlock unlock, bool on) async {
    if (state.policies == null) return false;
    if (on) {
      await refreshStatus();
      if (!ref.mounted || state.status.anyTaskBusy) return false;
    }
    final ok = await _channel.setUnlock(unlock, on);
    if (!ok || !ref.mounted) return false;
    final current = state.policies;
    if (current != null) state = state.copyWith(policies: current.withUnlock(unlock, on));
    return true;
  }

  Future<T> _thenRefresh<T>(Future<T> call) async {
    final result = await call;
    if (ref.mounted) unawaited(refreshStatus());
    return result;
  }

}

final phoneProvider = NotifierProvider<PhoneController, PhoneState>(PhoneController.new);

const _phoneSettingsObservingChannel = MethodChannel('dsh/phone/settings_observing');

final phoneSettingsObservingProvider = Provider.autoDispose<void>((ref) {
  if (ref.watch(operatingSystemProvider) != 'android') return;

  Future<void> setObserving(bool observing) async {
    try {
      await _phoneSettingsObservingChannel.invokeMethod<void>(
        'setSettingsObserving',
        {'observing': observing},
      );
    } on MissingPluginException catch (_) {} on PlatformException catch (_) {}
  }

  unawaited(setObserving(true));
  ref.onDispose(() => unawaited(setObserving(false)));
});

enum PhoneBlocker {
  notReady,

  safeMode,

  remoteHost,
}

final phoneBlockerProvider = Provider<PhoneBlocker?>((ref) {
  final phone = ref.watch(phoneProvider.select((s) => (s.loaded, s.status.ready)));
  if (phone.$1 && !phone.$2) return PhoneBlocker.notReady;
  if (ref.watch(localRuntimeProvider.select((s) => s.status.inSafeMode))) {
    return PhoneBlocker.safeMode;
  }
  if (!ref.watch(activeHostProvider).isLocal) return PhoneBlocker.remoteHost;
  return null;
});

final phoneConfirmPendingProvider = Provider<void>((ref) {
  unawaited(() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(PhoneController.confirmPendingKey) == null) return;
    } catch (_) {
      return;
    }
    if (!ref.mounted) return;
    await ref.read(phoneProvider.notifier).applyPendingConfirmMode();
  }());
});

final phoneStopWatcherProvider = Provider<void>((ref) {
  final channel = ref.watch(phoneChannelProvider);
  StreamSubscription<PhoneStatus>? sub;
  var disposed = false;
  int? statusRevision;
  bool acceptStatus(PhoneStatus status) {
    if (!status.ready) return false;
    final revision = status.statusRevision;
    if (status.statusRevisionPresent && revision == null) return false;
    final previous = statusRevision;
    if (previous != null && (revision == null || revision <= previous)) return false;
    if (revision != null) statusRevision = revision;
    return true;
  }

  ref.onDispose(() {
    disposed = true;
    unawaited(sub?.cancel());
  });
  unawaited(() async {
    final status = await channel.status();
    if (disposed || !acceptStatus(status)) return;
    var userStopped = status.task.stopped && (status.task.stopSource == null || status.task.stopSource == 'USER');
    var active = status.task.active;
    var launch = status.callerCapability?.launch;
    var modernSeen =
        status.callerCapability?.modernSeen == true ||
        status.task.ownerSessionId != null ||
        status.tasks.any((task) => task.sessionId != null);
    var versioned = status.taskProtocol == 1 || launch != null;
    sub = channel.statusChanges.listen((s) {
      if (disposed || !acceptStatus(s)) return;
      final capability = s.callerCapability;
      final previousLaunch = launch;
      if (capability != null && previousLaunch != null && capability.launch < previousLaunch) return;
      final modernTasks = s.task.ownerSessionId != null || s.tasks.any((task) => task.sessionId != null);
      if (capability != null && (previousLaunch == null || capability.launch > previousLaunch)) {
        launch = capability.launch;
        modernSeen = (previousLaunch == null && modernSeen) || capability.modernSeen || modernTasks;
        versioned = true;
        userStopped = s.task.stopped && (s.task.stopSource == null || s.task.stopSource == 'USER');
        active = s.task.active;
        return;
      }
      modernSeen = modernSeen || capability?.modernSeen == true || modernTasks;
      versioned = versioned || s.taskProtocol == 1 || capability != null;
      final interrupted = s.task.interrupted ?? (active || s.task.active);
      final userStop = s.task.stopped && (s.task.stopSource == null || s.task.stopSource == 'USER');
      if (userStop && !userStopped && interrupted && !modernSeen && (capability != null || !versioned)) {
        unawaited(_cancelLocalTurns(ref));
      }
      userStopped = s.task.stopped && (userStopped || userStop);
      active = s.task.active;
    }, onError: (_) {});
  }());
});

Future<void> _cancelLocalTurns(Ref ref) async {
  final client = ref.read(localConnectionProvider).value?.client;
  if (client == null) return;
  try {
    for (final s in await client.listSessions()) {
      if (s.running) {
        await client.cancel(s.sessionId).catchError((Object _) {});
      }
    }
  } catch (_) {
  }
}
