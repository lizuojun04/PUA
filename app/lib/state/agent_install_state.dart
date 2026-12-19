// Agent installs running on the active Host. Kept here rather than in a page
// so an install outlives the sheet or page that started it (agy is a 100 MB
// download) and every surface listing the agent shows the same progress.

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
  /// The Host these installs run on; one started on another Host no longer
  /// reports here.
  Object _host = Object();

  @override
  Map<String, AgentMaintenance> build() {
    ref.watch(activeHostProvider);
    _host = Object();
    return const {};
  }

  /// Installs [backend] and looks for it again. Null when it is there
  /// afterwards, else what went wrong in a line ('' when the Host gave none).
  /// A second call while one runs returns null at once.
  Future<String?> install(AgentBackendInfo backend) => _run(backend);

  Future<String?> uninstall(AgentBackendInfo backend, String target) => _run(backend, target: target);

  Future<String?> toggleExternal(AgentBackendInfo backend) => _run(backend, enable: !backend.externalEnabled!);

  Future<String?> _run(AgentBackendInfo backend, {String? target, bool? enable}) async {
    final connection = ref.read(activeConnectionProvider).value;
    if (connection == null || state.containsKey(backend.id)) {
      return target == null && enable == null ? null : appL10n.agentUninstallChanged;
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
        failure = await installAgentBackend(connection.client, backend.id, onLine: put);
        if (failure == null &&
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
        DshRemoteException(code: 'agent-backends/agent-busy') => appL10n.agentUninstallBusy,
        DshRemoteException(code: 'agent-backends/uninstall-unavailable' || 'agent-backends/unknown-op') =>
          appL10n.agentUninstallChanged,
        DshRemoteException(code: 'agent-backends/unsupported') => appL10n.agentSettingsUpdateUnsupported(backend.label),
        DshException(:final message) => message,
        _ => '$error',
      };
    }
    put(null);
    if (ref.mounted && identical(host, _host)) ref.read(agentBackendsRefreshProvider.notifier).refresh();
    return failure;
  }
}

final agentInstallsProvider = NotifierProvider<AgentInstalls, Map<String, AgentMaintenance>>(AgentInstalls.new);
