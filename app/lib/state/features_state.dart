import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart';

DshClient? _client(Ref ref) => ref.watch(activeConnectionProvider).value?.client;

void _refreshOn(Ref ref, DshClient client, Set<String> events) {
  final sub = client.hostEvents.listen((event) {
    if (event is HostReadyEvent || (event is UnknownHostEvent && events.contains(event.event))) {
      ref.invalidateSelf();
    }
  });
  ref.onDispose(() => unawaited(sub.cancel()));
}


final schedulesProvider = FutureProvider.autoDispose<List<ScheduleTask>?>((ref) async {
  final client = _client(ref);
  if (client == null) return null;
  _refreshOn(ref, client, const {'schedule/changed'});
  final tasks = await client.scheduleCatalog();
  tasks.sort((a, b) {
    if (a.active != b.active) return a.active ? -1 : 1;
    final at = a.scheduledAt ?? DateTime(9999);
    final bt = b.scheduledAt ?? DateTime(9999);
    return a.active ? at.compareTo(bt) : bt.compareTo(at);
  });
  return tasks;
});

final scheduleHistoryProvider = FutureProvider.autoDispose.family<ScheduleHistory, ScheduleTask>((ref, task) async {
  final client = _client(ref);
  if (client == null) return const ScheduleHistory();
  return client.scheduleHistory(task);
});


final jobsProvider = StreamProvider.autoDispose.family<List<JobInfo>, String>((ref, sessionId) {
  final client = _client(ref);
  if (client == null) return const Stream.empty();
  _refreshOn(ref, client, const {});
  if (client.mux.state != DshConnectionState.connected) return const Stream.empty();
  return client.watchJobs(sessionId).map((jobs) {
    final sorted = [...jobs]
      ..sort((a, b) {
        if (a.live != b.live) return a.live ? -1 : 1;
        final at = a.startedAt ?? DateTime(0);
        final bt = b.startedAt ?? DateTime(0);
        return bt.compareTo(at);
      });
    return sorted;
  });
});


final skillsProvider = FutureProvider.autoDispose.family<List<SkillInfo>?, String>((ref, sessionId) async {
  final client = _client(ref);
  if (client == null) return null;
  _refreshOn(ref, client, const {'commands/change', 'plugin-manager/changed'});
  final skills = await client.listSkills(sessionId);
  return skills..sort((a, b) => a.name.compareTo(b.name));
});


final agentPresetsProvider = FutureProvider.autoDispose<List<AgentPresetInfo>?>((ref) async {
  final client = _client(ref);
  if (client == null) return null;
  _refreshOn(ref, client, const {'agent-preset/selected', 'settings/document-updated'});
  return client.listAgentPresets();
});

final agentPresetDocumentProvider = FutureProvider.autoDispose.family<AgentPresetDocument, String>((ref, id) async {
  final client = _client(ref);
  if (client == null) throw const DshClosedException('not connected');
  return client.readAgentPreset(id);
});


class PermissionOption {
  const PermissionOption(this.value, this.name, [this.description]);
  final String value;
  final String name;
  final String? description;
}

class PermissionState {
  const PermissionState({
    required this.options,
    required this.hostDefault,
    this.defaultOptions,
    this.current,
    this.defaultRevision,
    this.invalidDefault = false,
  });

  final List<PermissionOption> options;
  final List<PermissionOption>? defaultOptions;
  final bool invalidDefault;

  final String hostDefault;

  final String? current;

  final int? defaultRevision;
}

final permissionStateProvider = FutureProvider.autoDispose.family<PermissionState?, String?>((ref, sessionId) async {
  final client = _client(ref);
  if (client == null) return null;
  _refreshOn(ref, client, const {'permission-presets/catalog-changed', 'settings/document-updated'});
  final section = await client.settingsSection('permission').catchError((Object _) => null);
  final stored = section?.value['defaultPreset'];
  final catalog = await client.permissionPresets().catchError((Object error) {
    if (stored == 'auto' &&
        error is DshRemoteException &&
        error.message.contains('permission: unknown default preset')) {
      return (
        options: <({String value, String name, String? description})>[],
        defaultOptions: <({String value, String name, String? description})>[],
        defaultPreset: 'auto',
      );
    }
    throw error;
  });
  final projections = sessionId == null ? null : await client.projections(sessionId).catchError((Object _) => null);
  return PermissionState(
    options: [for (final o in catalog.options) PermissionOption(o.value, o.name, o.description)],
    defaultOptions: [for (final o in catalog.defaultOptions) PermissionOption(o.value, o.name, o.description)],
    hostDefault: stored is String ? stored : catalog.defaultPreset,
    current: projections?.permissionPreset,
    defaultRevision: section?.writable == true ? section?.revision : null,
    invalidDefault: stored == 'auto' && catalog.options.isEmpty,
  );
});
