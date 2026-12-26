import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../desktop/platform.dart';
import '../l10n/l10n.dart';

import 'connection_state.dart';
import 'host_projection.dart';
import 'hosts_state.dart';
import 'settings_state.dart';

@immutable
class HiveSource {
  const HiveSource({
    required this.host,
    required this.name,
    required this.phone,
    required this.view,
    this.direct = true,
    this.mobileDevice,
  });

  final HostRef host;
  final String name;

  final bool phone;
  final HiveHostView view;

  final bool direct;

  final bool? mobileDevice;

  bool get mobile => mobileDevice ?? (phone && !isDesktop);
}

final hiveSourcesProvider = Provider.autoDispose<List<HiveSource>>((ref) {
  final active = ref.watch(activeHostProvider);
  final here = isDesktop ? HostRef.thisComputer : HostRef.local;
  final across = ref.watch(settingsProvider.select((s) => s.loaded && s.hiveAcross));
  final desktopClient = across && isDesktop && active != here
      ? ref.watch(remoteConnectionProvider(here)).value?.client
      : null;
  final localView = desktopClient == null ? null : ref.watch(clientProjectionProvider(desktopClient)).value;
  final owner = localView == null ? active : here;
  final view = localView ?? ref.watch(hostProjectionProvider).value;
  if (view == null) return const [];
  final sources = <HiveSource>[];
  for (final device in view.devices) {
    final own = device.id == view.data['hostId'];
    if (!own && !across) continue;
    final local = own && owner == here;
    sources.add(
      HiveSource(
        host: own ? owner : HostRef.computer(device.id),
        name: local ? (isDesktop ? appL10n.desktopThisComputer : appL10n.commonThisPhone) : device.name,
        phone: local,
        mobileDevice: device.isPhone,
        direct: own,
        view: device,
      ),
    );
  }
  return sources;
});

@immutable
class HiveCell {
  const HiveCell(this.id, this.device, this.agent, this.name, this.busy, this.waiting);
  final String id, agent, name;
  final int device;
  final bool busy, waiting;
}

class HiveModel {
  HiveModel.of(List<HiveSource> sources) : devices = [] {
    final seen = <String>{};
    for (final device in sources) {
      final view = device.view;
      if (view.id.isEmpty && device.direct || view.id.isNotEmpty && !seen.add(view.id)) continue;
      final index = devices.length;
      devices.add(device);
      for (final agent in view.agents) {
        final state = view.states[agent.id];
        final id = '${view.id}/${agent.id}';
        cells[id] = HiveCell(
          id,
          index,
          agent.id,
          hiveAgentName(agent.id, agent.label),
          state == 'Working',
          state == 'Waiting',
        );
      }
    }
  }
  final List<HiveSource> devices;
  final cells = <String, HiveCell>{};
  int get busy => cells.values.where((cell) => cell.busy).length;
  int get waiting => cells.values.where((cell) => cell.waiting).length;
}

String hiveAgentName(String id, String label) => switch (id) {
  'dsh' || 'acp:dsh' => 'DSH',
  'claude' => 'Claude',
  'codex' => 'Codex',
  _ => label,
};

final hiveProvider = Provider.autoDispose<HiveModel>((ref) => HiveModel.of(ref.watch(hiveSourcesProvider)));
