library;

import 'json.dart';
import 'session_api.dart';

const cordisInventoryEvents = {
  'cordis/dynamic-package',
  'cordis/dynamic-retract',
  'cordis/request-run',
  'cordis/request-run-resolved',
};

class CordisPackage {
  const CordisPackage({
    required this.packageId,
    required this.name,
    this.purpose = '',
    this.hasHostHalf = false,
    this.hasClientHalf = false,
  });

  static CordisPackage? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['packageId']);
    if (map == null || id == null || id.isEmpty) return null;
    return CordisPackage(
      packageId: id,
      name: asString(map['name'])?.trim() ?? '',
      purpose: asString(map['purpose'])?.trim() ?? '',
      hasHostHalf: map['hasHostHalf'] == true,
      hasClientHalf: map['hasClientHalf'] == true,
    );
  }

  final String packageId;

  final String name;

  final String purpose;

  final bool hasHostHalf;

  final bool hasClientHalf;
}

class CordisRunFailure {
  const CordisRunFailure({required this.phase, required this.message});

  final String phase;
  final String message;
}

class CordisRunAttempt {
  const CordisRunAttempt({
    required this.pluginRunId,
    required this.packageId,
    required this.status,
    this.mode = 'run',
    this.requiresApproval = false,
    this.hostStatus,
    this.clientStatus,
    this.failure,
  });

  static CordisRunAttempt? fromJson(Object? json) {
    final map = asMap(json);
    final runId = asString(map?['pluginRunId']);
    final packageId = asString(map?['packageId']);
    if (map == null || runId == null || packageId == null) return null;
    final error = asMap(map['error']);
    return CordisRunAttempt(
      pluginRunId: runId,
      packageId: packageId,
      status: asString(map['status']) ?? '',
      mode: asString(map['mode']) ?? 'run',
      requiresApproval: map['requiresApproval'] == true,
      hostStatus: asString(asMap(map['host'])?['status']),
      clientStatus: asString(asMap(map['client'])?['status']),
      failure: error == null
          ? null
          : CordisRunFailure(phase: asString(error['phase']) ?? '', message: asString(error['message']) ?? ''),
    );
  }

  final String pluginRunId;
  final String packageId;

  final String status;

  final String mode;
  final bool requiresApproval;

  final String? hostStatus;
  final String? clientStatus;
  final CordisRunFailure? failure;
}

enum CordisPluginStatus {
  idle,

  awaitingApproval,

  starting,

  running,

  failed,
}

class CordisPlugin {
  const CordisPlugin({
    required this.pluginId,
    required this.agentId,
    this.packages = const [],
    this.currentPackageId,
    this.nextPackageId,
    this.activeRunId,
    this.activePackageId,
    this.latestRun,
  });

  static CordisPlugin? fromJson(Object? json) {
    final map = asMap(json);
    final pluginId = asString(map?['pluginId']);
    final agentId = asString(map?['agentId']);
    if (map == null || pluginId == null || pluginId.isEmpty || agentId == null || agentId.isEmpty) {
      return null;
    }
    final active = asMap(map['activeRun']);
    return CordisPlugin(
      pluginId: pluginId,
      agentId: agentId,
      packages: [for (final p in asListOrEmpty(map['packages'])) ?CordisPackage.fromJson(p)],
      currentPackageId: asString(map['currentPackageId']),
      nextPackageId: asString(map['nextPackageId']),
      activeRunId: asString(active?['pluginRunId']),
      activePackageId: asString(active?['packageId']),
      latestRun: CordisRunAttempt.fromJson(map['latestRun']),
    );
  }

  final String pluginId;

  final String agentId;

  final List<CordisPackage> packages;

  final String? currentPackageId;

  final String? nextPackageId;

  final String? activeRunId;
  final String? activePackageId;
  final CordisRunAttempt? latestRun;

  CordisPackage? packageOf(String? id) => id == null ? null : packages.where((p) => p.packageId == id).firstOrNull;

  CordisPackage? get shown => packageOf(nextPackageId) ?? packageOf(currentPackageId) ?? packages.lastOrNull;

  CordisPackage? get active => packageOf(activePackageId);

  String get name {
    final label = shown?.name ?? '';
    return label.isEmpty ? pluginId : label;
  }

  String get purpose => shown?.purpose ?? '';

  bool get running => activeRunId != null;

  bool get hasInterface => packages.any((p) => p.hasClientHalf);

  CordisPluginStatus get status {
    final latest = latestRun;
    if (latest?.status == 'awaiting-approval') return CordisPluginStatus.awaitingApproval;
    if (latest?.status == 'failed' && latest!.packageId == shown?.packageId) return CordisPluginStatus.failed;
    if (!running) {
      return latest?.status == 'starting-host' ? CordisPluginStatus.starting : CordisPluginStatus.idle;
    }
    return CordisPluginStatus.running;
  }

  CordisRunFailure? get failure => status == CordisPluginStatus.failed ? latestRun?.failure : null;
}

enum CordisStopOutcome {
  stopped,

  notRunning,

  missing,
}

extension CordisApi on DshClient {
  bool get canReadCordis => supportsEndpoint('dynamicCordisRunner/inventory');

  Future<List<CordisPlugin>> cordisInventory() async => [
    for (final row in asListOrEmpty(await rpc.call('dynamicCordisRunner/inventory'))) ?CordisPlugin.fromJson(row),
  ];

  Future<CordisStopOutcome> stopCordisPlugin(CordisPlugin plugin) async {
    final value = asMapOrEmpty(
      await rpc.call('dynamicCordisRunner/stopFromPanel', {'agentId': plugin.agentId, 'pluginId': plugin.pluginId}),
    );
    if (value['ok'] == true) return CordisStopOutcome.stopped;
    return value['reason'] == 'not-running' ? CordisStopOutcome.notRunning : CordisStopOutcome.missing;
  }

  Future<bool> removeCordisPlugin(CordisPlugin plugin) async {
    final value = asMapOrEmpty(
      await rpc.call('dynamicCordisRunner/undefineFromPanel', {'agentId': plugin.agentId, 'pluginId': plugin.pluginId}),
    );
    return value['ok'] == true;
  }
}
