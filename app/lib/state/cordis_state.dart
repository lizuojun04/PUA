import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'connection_state.dart';

enum CordisReach {
  offline,

  unsupported,

  available,
}

final cordisReachProvider = Provider.autoDispose<CordisReach>((ref) {
  final client = ref.watch(activeConnectionProvider).value?.client;
  if (client == null) return CordisReach.offline;
  return client.canReadCordis ? CordisReach.available : CordisReach.unsupported;
});

final cordisInventoryProvider = FutureProvider.autoDispose<List<CordisPlugin>?>((ref) async {
  final client = ref.watch(activeConnectionProvider).value?.client;
  if (client == null || !client.canReadCordis) return null;
  final sub = client.hostEvents.listen((event) {
    if (event is HostReadyEvent || (event is UnknownHostEvent && cordisInventoryEvents.contains(event.event))) {
      ref.invalidateSelf();
    }
  });
  ref.onDispose(() => unawaited(sub.cancel()));
  return client.cordisInventory();
});

({List<CordisPlugin> current, List<CordisPlugin> others}) cordisGroups(
  List<CordisPlugin> plugins,
  String? currentSessionId,
) {
  List<CordisPlugin> blockingFirst(Iterable<CordisPlugin> rows) => [
    ...rows.where((p) => p.status == CordisPluginStatus.awaitingApproval),
    ...rows.where((p) => p.status != CordisPluginStatus.awaitingApproval),
  ];
  bool mine(CordisPlugin p) => currentSessionId != null && p.agentId == currentSessionId;
  return (current: blockingFirst(plugins.where(mine)), others: blockingFirst(plugins.where((p) => !mine(p))));
}

String cordisStatusLabel(CordisPluginStatus status) => switch (status) {
  CordisPluginStatus.idle => appL10n.stateNotRunning,
  CordisPluginStatus.awaitingApproval => appL10n.stateCordisPending,
  CordisPluginStatus.starting => appL10n.stateCordisStarting,
  CordisPluginStatus.running => appL10n.commonRunning,
  CordisPluginStatus.failed => appL10n.stateCordisRunFailed,
};

String cordisFailureText(CordisRunFailure failure) => switch (failure.phase) {
  'approval' => appL10n.stateCordisNoApproval,
  'host-load' || 'host-apply' => appL10n.stateCordisBackendFailed,
  'client-load' || 'client-apply' => appL10n.stateCordisClientLoadFailed,
  'client-render' => appL10n.stateCordisRenderFailed,
  _ => appL10n.stateCordisFailed,
};
