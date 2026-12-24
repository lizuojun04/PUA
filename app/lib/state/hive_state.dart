import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../desktop/platform.dart';
import 'host_projection.dart';
import '../l10n/l10n.dart';
import 'computer_introductions.dart';
import 'computers_state.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'settings_state.dart';

final _hiveNodeProvider = Provider.autoDispose<HiveNode?>((ref) {
  final across = ref.watch(settingsProvider.select((settings) => settings.loaded && settings.hiveAcross));
  if (!across) return null;
  return HiveNode(newHiveId(), may: (_, feed) => _passed.hasMatch(feed));
});

final _passed = RegExp(r'^[^/]+/hive$');

final hiveWatchProvider = Provider.autoDispose.family<HiveWatch, DshClient>((ref, client) {
  final watch = HiveWatch(client.openAgentChannel(node: ref.watch(_hiveNodeProvider)));
  ref.onDispose(() => unawaited(watch.dispose()));
  unawaited(watch.start().then((_) {}, onError: (Object _) {}));
  return watch;
});

final hiveAcrossBridgeProvider = Provider.autoDispose<void>((ref) {
  final across = ref.watch(settingsProvider.select((s) => s.loaded && s.hiveAcross));
  if (!across) return;
  ref.listen(hiveSourcesProvider, (_, _) {});
});

@immutable
class HiveSource {
  const HiveSource({
    required this.host,
    required this.name,
    required this.phone,
    required this.view,
    this.watch,
    this.direct = true,
    this.mobileDevice,
  });

  final HostRef host;
  final String name;

  final bool phone;
  final HiveHostView view;
  final HiveWatch? watch;

  final bool direct;

  final bool? mobileDevice;

  bool get mobile => mobileDevice ?? (phone && !isDesktop);
}

final hiveSourcesProvider = Provider.autoDispose<List<HiveSource>>((ref) => _hiveSources(ref, across: true));

List<HiveSource> _hiveSources(Ref ref, {required bool across}) {
  final active = ref.watch(activeHostProvider);
  final here = isDesktop ? HostRef.thisComputer : HostRef.local;
  final current = ref.watch(activeConnectionProvider).value;
  final local = !isDesktop
      ? ref.watch(localConnectionProvider).value
      : active == here
      ? current
      : ref.watch(remoteConnectionProvider(here)).value;
  final shared = across && ref.watch(settingsProvider.select((s) => s.loaded && s.hiveAcross));
  final direct = <HostRef, HostConnection?>{here: local, if (active != here) active: current};
  if (shared) {
    ref.watch(computerIntroductionsProvider);
    final peers = {
      for (final c in ref.watch(computersProvider).computers) HostRef.computer(c.id),
      for (final c in ref.watch(daemonComputersProvider)) HostRef.computer(c.id),
    };
    for (final peer in peers.difference(direct.keys.toSet())) {
      direct[peer] = ref.watch(remoteConnectionProvider(peer)).value;
    }
  }
  final sources = <HiveSource>[];
  for (final entry in direct.entries) {
    final client = entry.value?.client;
    if (client == null || !client.canReachAgentBackends) continue;
    final watch = ref.watch(hiveWatchProvider(client));
    final view = ref.watch(clientProjectionProvider(client)).value;
    if (view == null || view.devices.isEmpty) continue;
    for (final device in shared ? view.devices : view.devices.take(1)) {
      final own = device.id == view.data['hostId'];
      final localDevice = own && entry.key == here;
      sources.add(
        HiveSource(
          host: own ? entry.key : HostRef.computer(device.id),
          name: localDevice ? (isDesktop ? appL10n.desktopThisComputer : appL10n.commonThisPhone) : device.name,
          phone: localDevice,
          mobileDevice: device.isPhone,
          direct: own,
          view: device,
          watch: watch,
        ),
      );
    }
  }
  return sources;
}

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
