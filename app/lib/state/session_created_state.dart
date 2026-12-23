import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'connection_state.dart';
import 'hosts_state.dart';

typedef SessionCreatedFetcher = Future<DateTime?> Function(String sessionId);

final sessionCreatedFetcherProvider = Provider<SessionCreatedFetcher?>((ref) {
  final conn = ref.watch(activeConnectionProvider).value;
  if (conn == null) return null;
  return (sessionId) async {
    final page = await conn.client.history(sessionId, throughSeq: 0, maxMessages: 1);
    for (final event in page.events) {
      if (event.seq == 0 && event.time.millisecondsSinceEpoch > 0) return event.time;
    }
    return null;
  };
});

class SessionCreatedController extends Notifier<Map<String, DateTime>> {
  String _key = '';
  bool _loaded = false;
  final Set<String> _asking = {};
  final Set<String> _failed = {};
  final List<String> _queue = [];
  int _workers = 0;
  Timer? _flush;

  static String keyFor(HostRef host) => 'drawer.created.${host.kind.name}.${host.id}';

  static const parallel = 2;

  @override
  Map<String, DateTime> build() {
    final key = keyFor(ref.watch(activeHostProvider));
    ref.watch(sessionCreatedFetcherProvider);
    _key = key;
    _loaded = false;
    _asking.clear();
    _failed.clear();
    _queue.clear();
    ref.onDispose(() => _flush?.cancel());
    unawaited(_load(key));
    return const {};
  }

  Future<void> _load(String key) async {
    final stored = <String, DateTime>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      final map = raw == null ? null : jsonDecode(raw);
      if (map is Map) {
        for (final MapEntry(:key, :value) in map.entries) {
          if (key is String && value is int) stored[key] = DateTime.fromMillisecondsSinceEpoch(value);
        }
      }
    } catch (_) {
    }
    if (_key != key || !ref.mounted) return;
    _loaded = true;
    state = {...stored, ...state};
    _pump();
  }

  void ensure(Iterable<String> ids) {
    for (final id in ids) {
      if (state.containsKey(id) || _asking.contains(id) || _failed.contains(id)) continue;
      _asking.add(id);
      _queue.add(id);
    }
    _pump();
  }

  void _pump() {
    if (!_loaded) return;
    final fetch = ref.read(sessionCreatedFetcherProvider);
    if (fetch == null) return;
    final owner = ref;
    while (_workers < parallel && _queue.isNotEmpty) {
      final id = _queue.removeAt(0);
      if (state.containsKey(id)) {
        _asking.remove(id);
        continue;
      }
      _workers++;
      unawaited(() async {
        DateTime? at;
        try {
          at = await fetch(id);
        } catch (_) {
          at = null;
        }
        _workers--;
        if (!ref.mounted) return;
        if (owner.mounted) {
          _asking.remove(id);
          if (at == null) {
            _failed.add(id);
          } else {
            state = {...state, id: at};
            _scheduleSave();
          }
        }
        _pump();
      }());
    }
  }

  void _scheduleSave() {
    _flush?.cancel();
    final key = _key;
    _flush = Timer(const Duration(milliseconds: 400), () async {
      final snapshot = {for (final MapEntry(:key, :value) in state.entries) key: value.millisecondsSinceEpoch};
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(key, jsonEncode(snapshot));
      } catch (_) {
      }
    });
  }
}

final sessionCreatedProvider = NotifierProvider<SessionCreatedController, Map<String, DateTime>>(
  SessionCreatedController.new,
);
