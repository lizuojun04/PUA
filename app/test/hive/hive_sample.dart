import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';

const hiveNow = 1797415200000;

List<HiveSource> hiveSample() => [
  const HiveSource(
    host: HostRef.local,
    name: 'Home',
    phone: true,
    view: HiveHostView(
      id: 'home',
      name: 'Home',
      agents: [(id: 'codex', label: 'Codex')],
      states: {'codex': 'Working'},
      sessions: [(agent: 'codex', busy: true, waiting: false)],
    ),
  ),
  const HiveSource(
    host: HostRef.computer('other'),
    name: 'Lab',
    phone: false,
    view: HiveHostView(
      id: 'lab',
      name: 'Lab',
      agents: [(id: 'acp:dsh', label: 'DSH')],
      states: {'acp:dsh': 'Waiting'},
      sessions: [(agent: 'acp:dsh', busy: true, waiting: true)],
    ),
  ),
];
List<HiveSource> hiveSampleAcross() => hiveSample();
