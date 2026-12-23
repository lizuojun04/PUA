import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../desktop/platform.dart';
import '../desktop/this_computer.dart';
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
  return watch;
});

final _hiveViewProvider = StreamProvider.autoDispose.family<HiveHostView, DshClient>((ref, client) {
  final watch = ref.watch(hiveWatchProvider(client));
  final changes = StreamController<HiveHostView>();
  changes.add(watch.view);
  final heard = watch.changes.listen(changes.add);
  ref.onDispose(() {
    unawaited(heard.cancel());
    unawaited(changes.close());
  });
  unawaited(watch.start().then((_) {}, onError: (Object _) {}));
  return changes.stream;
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


List<GatewayDevice> _gatewayDevices(Ref ref) {
  if (!isDesktop) return const [];
  try {
    return ref.watch(thisComputerProvider.select((c) => c.gateway?.devices)) ?? const [];
  } on UnimplementedError {
    return const [];
  }
}

List<HiveSource> _hiveSources(Ref ref, {required bool across}) {
  HiveSource source(HostRef host, HostConnection? connection, {required bool phone}) {
    final client = connection?.client, reach = client != null && client.canReachAgentBackends;
    final view = reach ? ref.watch(_hiveViewProvider(client)).value : null;
    return HiveSource(
      host: host,
      name: phone
          ? (isDesktop ? appL10n.desktopThisComputer : appL10n.commonThisPhone)
          : connection?.name ?? connection?.label ?? view?.name ?? '',
      phone: phone,
      view: view ?? HiveHostView.empty,
      watch: reach ? ref.watch(hiveWatchProvider(client)) : null,
    );
  }

  final active = ref.watch(activeHostProvider), connection = ref.watch(activeConnectionProvider).value;
  final here = isDesktop ? const HostRef.computer('this') : HostRef.local;
  final own = !isDesktop
      ? ref.watch(localConnectionProvider).value
      : active == here
      ? connection
      : ref.watch(remoteConnectionProvider(here)).value;
  final remote = active != here && active.kind != HostKind.local && connection != null && !connection.isLocal;
  final near = [source(here, own, phone: true), if (remote) source(active, connection, phone: false)];
  if (!across) return near;
  ref.watch(computerIntroductionsProvider);
  final hiveAcross = ref.watch(settingsProvider.select((s) => s.loaded && s.hiveAcross));
  if (!hiveAcross) return near;
  final others = {
    for (final ssh in ref.watch(hostsProvider).ssh)
      if (HostRef.ssh(ssh.id) != active) HostRef.ssh(ssh.id),
    for (final computer in ref.watch(computersProvider.select((s) => s.computers.map((c) => c.id).toList())))
      if (HostRef.computer(computer) != active && HostRef.computer(computer) != here) HostRef.computer(computer),
    for (final computer in ref.watch(daemonComputersProvider))
      if (HostRef.computer(computer.id) != active && HostRef.computer(computer.id) != here)
        HostRef.computer(computer.id),
  };
  final direct = [
    ...near,
    for (final host in others) source(host, ref.watch(remoteConnectionProvider(host)).value, phone: false),
  ];

  final gatewayDevices = _gatewayDevices(ref);
  final seenHostIds = <String>{
    for (final s in direct)
      if (s.view.id.isNotEmpty) s.view.id,
  };
  final rawNeighbours = <({HiveHostView view, HiveWatch watch})>[];
  for (final s in direct) {
    final watch = s.watch;
    if (watch == null) continue;
    for (final neighbour in s.view.neighbours) {
      if (neighbour.id.isEmpty || !seenHostIds.add(neighbour.id)) continue;
      rawNeighbours.add((view: neighbour, watch: watch));
    }
  }

  final directComputerNames = {
    for (final s in direct)
      if (!s.phone && s.name.isNotEmpty) s.name.trim().toLowerCase(),
  };
  final unmatchedPhones = [
    for (final d in gatewayDevices)
      if (!d.computer && d.online) d,
  ];
  final unmatchedComputers = [
    for (final d in gatewayDevices)
      if (d.computer && d.online && !directComputerNames.contains(d.name.trim().toLowerCase())) d,
  ];

  GatewayDevice? takeByName(List<GatewayDevice> pool, String name) {
    final lower = name.trim().toLowerCase();
    if (lower.isEmpty) return null;
    for (var i = 0; i < pool.length; i++) {
      if (pool[i].name.trim().toLowerCase() == lower) return pool.removeAt(i);
    }
    return null;
  }

  final matched = List<({GatewayDevice? device, bool mobile})?>.filled(rawNeighbours.length, null);
  for (var i = 0; i < rawNeighbours.length; i++) {
    final neighbour = rawNeighbours[i].view;
    if (takeByName(unmatchedPhones, neighbour.name) case final phone?) {
      matched[i] = (device: phone, mobile: true);
    } else if (takeByName(unmatchedComputers, neighbour.name) case final computer?) {
      matched[i] = (device: computer, mobile: false);
    } else if (neighbour.isPhone ||
        neighbour.name.trim().toLowerCase() == 'localhost' ||
        neighbour.agents.any((a) => a.id == 'dsh')) {
      final phone = unmatchedPhones.isNotEmpty ? unmatchedPhones.removeAt(0) : null;
      if (neighbour.isPhone || phone != null) matched[i] = (device: phone, mobile: true);
    }
  }
  for (var i = 0; i < rawNeighbours.length; i++) {
    if (matched[i] != null) continue;
    if (unmatchedComputers.isEmpty && unmatchedPhones.isNotEmpty) {
      matched[i] = (device: unmatchedPhones.removeAt(0), mobile: true);
    } else if (unmatchedPhones.isEmpty && unmatchedComputers.isNotEmpty) {
      matched[i] = (device: unmatchedComputers.removeAt(0), mobile: false);
    } else {
      matched[i] = (device: null, mobile: false);
    }
  }

  final discovered = <HiveSource>[
    for (var i = 0; i < rawNeighbours.length; i++)
      () {
        final (:view, :watch) = rawNeighbours[i];
        final info = matched[i]!;
        final pairedName = info.device?.name.trim() ?? '';
        final rawName = view.name.trim();
        return HiveSource(
          host: HostRef.computer(view.id),
          name: pairedName.isNotEmpty ? pairedName : (rawName.isNotEmpty ? rawName : view.id),
          phone: false,
          mobileDevice: info.mobile,
          direct: false,
          view: view,
          watch: watch,
        );
      }(),
  ];

  final gatewayOnlyPhones = [
    for (final device in unmatchedPhones)
      HiveSource(
        host: HostRef.computer('device:${device.id}'),
        name: device.name.trim().isNotEmpty ? device.name : appL10n.commonThisPhone,
        phone: false,
        mobileDevice: true,
        direct: false,
        view: HiveHostView.empty,
      ),
  ];

  return [...direct, ...discovered, ...gatewayOnlyPhones];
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
        final sessions = view.sessions.where((s) => s.agent == agent.id);
        final id = '${view.id}/${agent.id}';
        final waiting = sessions.any((s) => s.waiting);
        cells[id] = HiveCell(
          id,
          index,
          agent.id,
          hiveAgentName(agent.id, agent.label),
          sessions.any((s) => s.busy && !s.waiting),
          waiting,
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
