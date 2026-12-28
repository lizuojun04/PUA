import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hosts_state.dart';

final observedHostNamesProvider = NotifierProvider<ObservedHostNames, Map<String, String>>(ObservedHostNames.new);

// Routes may change, and several routes may lead to the same daemon.
class ObservedHostNames extends Notifier<Map<String, String>> {
  static const _key = 'host_names';
  final _routes = <String, String>{};
  final _names = <String, String>{};
  late final Future<void> ready;
  SharedPreferences? _prefs;

  static String route(HostRef host) => '${host.kind.name}:${host.id}';

  Map<String, String> _labels() => _routes.map((route, id) => MapEntry(route, _names[id]!));

  @override
  Map<String, String> build() {
    ready = _load();
    return const {};
  }

  Future<void> _load() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      final saved = _prefs!.getString(_key);
      if (saved == null || !ref.mounted) return;
      final data = jsonDecode(saved) as Map;
      _names.addAll(Map<String, String>.from(data['names'] as Map));
      _routes.addAll(Map<String, String>.from(data['routes'] as Map));
      state = _labels();
    } on Object {
      _names.clear();
      _routes.clear();
    }
  }

  Future<void> remember(HostRef host, String id, String name) async {
    await ready;
    final key = route(host);
    if (!ref.mounted || (_routes[key] == id && _names[id] == name)) return;
    _routes[key] = id;
    _names[id] = name;
    state = _labels();
    try {
      await _prefs?.setString(_key, jsonEncode({'routes': _routes, 'names': _names}));
    } on Object {
      // Offline labels are best effort. Only the Host can persist a rename.
    }
  }
}
