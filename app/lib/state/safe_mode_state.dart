import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../runtime/runtime_bridge.dart';
import '../runtime/runtime_state.dart';

final lastKnownGoodProvider = FutureProvider.autoDispose<LastKnownGood>((ref) async {
  ref.watch(localRuntimeProvider.select((s) => (s.status.phase, s.status.mode, s.status.failure?.at)));
  try {
    return await ref.read(runtimeBridgeProvider).lastKnownGood();
  } catch (_) {
    return const LastKnownGood.none();
  }
});

final thirdPartyPluginsProvider = FutureProvider.autoDispose<List<String>>((ref) async {
  ref.watch(localRuntimeProvider.select((s) => (s.status.phase, s.status.mode, s.status.failure?.at)));
  try {
    return await ref.read(runtimeBridgeProvider).thirdPartyPlugins();
  } catch (_) {
    return const [];
  }
});

final safePreflightProvider = FutureProvider.autoDispose<List<SafeHazard>>((ref) async {
  ref.watch(localRuntimeProvider.select((s) => (s.status.phase, s.status.mode)));
  try {
    return await ref.read(runtimeBridgeProvider).safePreflight();
  } catch (_) {
    return const [];
  }
});

class RepairDraftController extends Notifier<String?> {
  @override
  String? build() => null;

  void request(String text) => state = text;

  String? take() {
    final text = state;
    state = null;
    return text;
  }
}

final repairDraftProvider = NotifierProvider<RepairDraftController, String?>(RepairDraftController.new);

String failureOneLiner(RuntimeFailure f) {
  final what = switch (f.kind) {
    FailureKind.launchFailed => appL10n.phoneFailureLaunch,
    FailureKind.startupFailed => appL10n.stateSafeStartupFailed,
    FailureKind.crashedEarly => appL10n.stateSafeCrashedEarly,
    FailureKind.crashedLate => appL10n.stateSafeCrashedLate,
    FailureKind.killed => f.causeUnknown ? appL10n.harmonyEngineUnclean : appL10n.stateSafeKilled,
    FailureKind.noSpace => appL10n.commonStorageFull,
  };
  if (f.causeUnknown) return what;
  final culprits = f.culprits;
  if (f.kind != FailureKind.launchFailed && culprits.isNotEmpty) {
    return appL10n.stateSafeSuspectPlugins(what, culprits.take(3).join(appL10n.stateListSeparator));
  }
  if (f.kind != FailureKind.launchFailed && f.requiredRows.isNotEmpty) {
    return appL10n.stateSafePreflightFailed(what, f.requiredRows.take(3).join(appL10n.stateListSeparator));
  }
  final summary = f.summary;
  if (summary != null && summary.isNotEmpty) {
    return appL10n.stateActionReason(what, summary.length > 120 ? '${summary.substring(0, 119)}…' : summary);
  }
  return what;
}

String repairPrompt(RuntimeStatus status, {bool harmony = false}) {
  final f = status.mainFailure ?? status.failure;
  final what = f == null ? appL10n.stateSafeManualEntry : failureOneLiner(f);
  return harmony ? appL10n.harmonySafeRepairPrompt(what) : appL10n.stateSafeRepairPrompt(what);
}
