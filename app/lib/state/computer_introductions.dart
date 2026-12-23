import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'computers_state.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'settings_state.dart';

class ComputerIntroducer {
  static const prefsKey = 'computers_introduced';

  final _failed = <String>{};
  bool _running = false;

  static String _pair(String a, String b) => a.compareTo(b) < 0 ? '$a|$b' : '$b|$a';

  Future<List<String>> run(Map<String, DshConnection> agents) async {
    if (_running || agents.length < 2) return const [];
    _running = true;
    final done = <String>[];
    try {
      final prefs = await SharedPreferences.getInstance();
      final introduced = {...?prefs.getStringList(prefsKey)};
      final ids = agents.keys.toList()..sort();
      for (var i = 0; i < ids.length; i++) {
        for (var j = i + 1; j < ids.length; j++) {
          final key = _pair(ids[i], ids[j]);
          if (introduced.contains(key) || _failed.contains(key)) continue;
          try {
            await _introduce(agents[ids[i]]!, ids[j], agents[ids[j]]!);
            introduced.add(key);
            done.add(key);
            await prefs.setStringList(prefsKey, introduced.toList());
          } on Object {
            _failed.add(key);
          }
        }
      }
    } finally {
      _running = false;
    }
    return done;
  }

  Future<void> _introduce(DshConnection first, String secondId, DshConnection second) async {
    var state = await first.gatewayState();
    if (state.devices.any((device) => device.id == secondId)) return;
    state = await first.gatewayDo('pair');
    final link = state.pairing?.link ?? (throw StateError('no pairing link'));
    await second.gatewayDo('join', link: link);
  }
}

final computerIntroducerProvider = Provider<ComputerIntroducer>((ref) => ComputerIntroducer());

final computerIntroductionsProvider = Provider.autoDispose<void>((ref) {
  final across = ref.watch(settingsProvider.select((s) => s.loaded && s.hiveAcross));
  if (!across) return;
  final hosts = <String, Future<DshConnection?> Function()>{};
  for (final computer in ref.watch(computersProvider.select((s) => s.computers.map((c) => c.id).toList()))) {
    final connection = ref.watch(remoteConnectionProvider(HostRef.computer(computer))).value;
    if (connection?.client.agentHost case final host?) hosts[computer] = host;
  }
  if (hosts.length < 2) return;
  unawaited(() async {
    final agents = <String, DshConnection>{};
    for (final MapEntry(:key, :value) in hosts.entries) {
      try {
        if (await value() case final connection?) agents[key] = connection;
      } on Object catch (_) {}
    }
    await ref.read(computerIntroducerProvider).run(agents);
  }());
});
