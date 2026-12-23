import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'agent_backend_state.dart';
import 'agent_settings_state.dart';
import 'agent_known_state.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'primary_agent.dart';

typedef AgentMaintenance = ({String line, bool removing});

class AgentInstalls extends Notifier<Map<String, AgentMaintenance>> {
  Object _host = Object();

  @override
  Map<String, AgentMaintenance> build() {
    ref.watch(activeHostProvider);
    _host = Object();
    return const {};
  }

  Future<String?> install(AgentBackendInfo backend) => _run(backend);

  Future<String?> update(AgentBackendInfo backend, String version, {bool exact = false}) =>
      _run(backend, version: version, exact: exact);

  Future<String?> reload(AgentBackendInfo backend) => _run(backend, reload: true);

  Future<String?> uninstall(AgentBackendInfo backend, String target) => _run(backend, target: target);

  Future<String?> toggleExternal(AgentBackendInfo backend) => _run(backend, enable: !backend.externalEnabled!);

  Future<String?> _run(
    AgentBackendInfo backend, {
    String? target,
    bool? enable,
    String? version,
    bool reload = false,
    bool exact = false,
  }) async {
    final connection = ref.read(activeConnectionProvider).value;
    if (connection == null || state.containsKey(backend.id)) {
      return target == null && enable == null && !reload && version == null ? null : appL10n.agentUninstallChanged;
    }
    final host = _host;
    void put(String? line) {
      if (!ref.mounted || !identical(host, _host)) return;
      state = line == null
          ? ({...state}..remove(backend.id))
          : {...state, backend.id: (line: line, removing: target != null)};
    }

    put('');
    String? failure;
    try {
      if (target == null && enable == null) {
        failure = await installAgentBackend(
          connection.client,
          backend.id,
          onLine: put,
          version: version,
          reload: reload,
          exact: exact,
        );
        if (failure == null &&
            version == null &&
            !reload &&
            ref.mounted &&
            identical(host, _host) &&
            ref.read(knownAgentsProvider).isEmpty &&
            ref.read(agentBackendChoiceProvider) == null) {
          await ref.read(agentBackendChoiceProvider.notifier).select(backend.id);
        }
      } else {
        final channel = connection.client.openAgentChannel();
        try {
          if (enable != null) {
            await channel.setExternalEnabled(backend.id, enable);
          } else {
            await channel.uninstallBackend(backend.id, target!);
          }
        } finally {
          unawaited(channel.dispose());
        }
        if (enable != true && ref.mounted && identical(host, _host)) {
          final primary = await ref.read(primaryAgentProvider.future);
          if (ref.mounted && identical(host, _host) && primary == backend.id) {
            await ref.read(primaryAgentProvider.notifier).select(null);
          }
        }
        if (enable != true &&
            ref.mounted &&
            identical(host, _host) &&
            (ref.read(agentBackendChoiceProvider) == backend.id ||
                ref.read(activeAgentBackendProvider) == backend.id)) {
          final next = ref.read(knownAgentsProvider).where((agent) => agent.id != backend.id).firstOrNull;
          await ref.read(agentBackendChoiceProvider.notifier).replaceSelection(next?.id);
        }
      }
    } catch (error) {
      failure = switch (error) {
        DshRemoteException(code: 'agent-backends/agent-busy') =>
          target == null && enable == null ? appL10n.harnessBusy : appL10n.agentUninstallBusy,
        DshRemoteException(code: 'agent-backends/uninstall-unavailable') => appL10n.agentUninstallChanged,
        DshRemoteException(code: 'agent-backends/unsupported') => appL10n.agentSettingsUpdateUnsupported(backend.label),
        DshException(:final message) => message,
        _ => '$error',
      };
    }
    put(null);
    if (ref.mounted && identical(host, _host)) {
      ref.invalidate(agentUpdatesProvider);
      ref.read(agentBackendsRefreshProvider.notifier).refresh();
    }
    return failure;
  }
}

final agentInstallsProvider = NotifierProvider<AgentInstalls, Map<String, AgentMaintenance>>(AgentInstalls.new);

final agentUpdatesProvider = StreamProvider.autoDispose<Map<String, AgentUpdateInfo>>((ref) async* {
  final connection = ref.watch(activeConnectionProvider).value;
  final supported = ref.watch(agentBackendsProvider.select((snapshot) => snapshot.value?.maintenanceRevision != null));
  if (connection == null || !supported) {
    yield const {};
    return;
  }
  final channel = connection.client.openAgentChannel();
  final disposed = Completer<void>();
  ref.onDispose(() {
    disposed.complete();
    unawaited(channel.dispose());
  });
  int? revision;
  var checked = DateTime.now();
  try {
    while (ref.mounted) {
      final expired = DateTime.now().difference(checked).inDays >= 1;
      final snapshot = await channel.backendUpdates(ifRevision: expired ? null : revision);
      if (!ref.mounted) return;
      if (snapshot.updates case final updates?) {
        if (revision != null) ref.read(agentBackendsRefreshProvider.notifier).refresh();
        revision = snapshot.revision;
        checked = DateTime.now();
        yield updates;
      }
      if (!ref.mounted) return;
      await disposed.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    }
  } on DshRemoteException catch (error) {
    if (error.code != 'agent-backends/unsupported') rethrow;
    yield const {};
  }
}, retry: (_, _) => null);
