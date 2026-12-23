import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../runtime/runtime_bridge.dart';
import '../runtime/runtime_state.dart';
import 'android_features.dart' show operatingSystemProvider;

abstract final class EngineControl {
  static Future<bool> restart(ProviderContainer container, {EngineMode? mode}) => _restart(container, mode: mode);

  static Future<bool> _restart(ProviderContainer container, {EngineMode? mode}) async {
    final status = container.read(localRuntimeProvider).status;
    if (status.rootMaintenanceEnabled) return false;
    final runtime = container.read(localRuntimeProvider.notifier);
    final phase = status.phase;
    if (phase == RuntimePhase.running || phase == RuntimePhase.starting || phase == RuntimePhase.stopping) {
      if (!await _stopAndWait(container)) return false;
    }
    if (mode == null) {
      await runtime.start();
    } else {
      await runtime.startIn(mode);
    }
    return true;
  }

  static Future<void> setWorkspaceShare(ProviderContainer container, {required bool enabled}) =>
      container.read(runtimeBridgeProvider).setWorkspaceShare(enabled);

  static Future<void> setRootMaintenance(
    ProviderContainer container, {
    required bool enabled,
    bool restartAfterDisable = false,
  }) async {
    if (enabled) {
      if (!await _stopAndWait(container)) throw PlatformException(code: 'runtime_not_stopped');
      await container.read(runtimeBridgeProvider).setRootMaintenance(true);
      return;
    }
    await container.read(runtimeBridgeProvider).setRootMaintenance(false);
    if (restartAfterDisable) {
      await container.read(localRuntimeProvider.notifier).start();
    }
  }

  static Future<void> setWorkspaceRecovery(ProviderContainer container, {required bool enabled}) async {
    if (container.read(localRuntimeProvider).status.rootMaintenanceEnabled) {
      throw PlatformException(code: 'root_maintenance_active');
    }
    if (!await _stopAndWait(container)) throw PlatformException(code: 'runtime_not_stopped');
    await container.read(runtimeBridgeProvider).setWorkspaceRecovery(enabled);
    if (!await _restart(container)) {
      throw PlatformException(code: 'runtime_not_stopped_after_recovery');
    }
  }

  static Future<void> ensureStarted(ProviderContainer container) async {
    final status = container.read(localRuntimeProvider).status;
    if (status.rootMaintenanceEnabled) return;
    final phase = status.phase;
    if (phase == RuntimePhase.installed || phase == RuntimePhase.error) {
      await container.read(localRuntimeProvider.notifier).start();
    }
  }

  static bool shouldAutoStart(RuntimeStatus status) =>
      !status.rootMaintenanceEnabled &&
      !(status.safeState == SafeModeState.off && !status.autoSafe && status.strikes >= 2);

  static bool startsAtLaunch(RuntimeStatus status) {
    final unclean =
        status.phase == RuntimePhase.error &&
        status.error == null &&
        status.failure?.kind == FailureKind.killed &&
        status.failure!.causeUnknown;
    return (status.phase == RuntimePhase.installed || unclean) && shouldAutoStart(status);
  }

  static Future<void> enterSafeMode(ProviderContainer container, {List<String> moveAside = const []}) async {
    if (moveAside.isEmpty) {
      if (!await _restart(container, mode: EngineMode.safe)) throw PlatformException(code: 'runtime_not_stopped');
      return;
    }
    if (!await _stopAndWait(container)) throw PlatformException(code: 'runtime_not_stopped');
    await container.read(runtimeBridgeProvider).moveAside(moveAside);
    if (!await _restart(container, mode: EngineMode.safe)) {
      throw PlatformException(code: 'runtime_not_stopped_after_recovery');
    }
  }

  static Future<void> leaveSafeMode(ProviderContainer container) => restart(container, mode: EngineMode.normal);

  static Future<LastKnownGood> restoreLastKnownGood(ProviderContainer container) async {
    final status = container.read(localRuntimeProvider).status;
    final busy =
        status.phase == RuntimePhase.running ||
        status.phase == RuntimePhase.starting ||
        status.phase == RuntimePhase.stopping;
    final safeRunning =
        status.inSafeMode && status.phase == RuntimePhase.running && container.read(operatingSystemProvider) != 'ohos';
    if (busy && !safeRunning && !await _stopAndWait(container)) {
      throw PlatformException(code: 'runtime_not_stopped');
    }
    final changed = await container.read(runtimeBridgeProvider).restoreLastKnownGood();
    if (!await _restart(container, mode: EngineMode.normal)) {
      throw PlatformException(code: 'runtime_not_stopped_after_recovery');
    }
    return changed;
  }

  static Future<List<String>> disableThirdPartyPlugins(ProviderContainer container) async {
    final status = container.read(localRuntimeProvider).status;
    final busy =
        status.phase == RuntimePhase.running ||
        status.phase == RuntimePhase.starting ||
        status.phase == RuntimePhase.stopping;
    final safeRunning =
        status.inSafeMode && status.phase == RuntimePhase.running && container.read(operatingSystemProvider) != 'ohos';
    if (busy && !safeRunning && !await _stopAndWait(container)) {
      throw PlatformException(code: 'runtime_not_stopped');
    }
    final disabled = await container.read(runtimeBridgeProvider).disableThirdPartyPlugins();
    if (!await _restart(container, mode: EngineMode.normal)) {
      throw PlatformException(code: 'runtime_not_stopped_after_recovery');
    }
    return disabled;
  }

  static Future<bool> _stopAndWait(ProviderContainer container) async {
    bool stoppedNow() {
      final phase = container.read(localRuntimeProvider).status.phase;
      return !phase.isBusy && phase != RuntimePhase.running;
    }

    final stopped = Completer<bool>();
    final sub = container.listen<RuntimePhase>(localRuntimeProvider.select((s) => s.status.phase), (_, next) {
      if (!next.isBusy && next != RuntimePhase.running && !stopped.isCompleted) {
        stopped.complete(true);
      }
    });
    try {
      if (stoppedNow()) return true;
      if (container.read(localRuntimeProvider).status.phase != RuntimePhase.stopping) {
        await container.read(localRuntimeProvider.notifier).stop();
      }
      if (stoppedNow()) return true;
      return await stopped.future.timeout(const Duration(seconds: 20), onTimeout: () => false);
    } finally {
      sub.close();
    }
  }
}
