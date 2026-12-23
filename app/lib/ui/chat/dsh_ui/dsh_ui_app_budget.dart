import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../plugins/islands/island_budget.dart' show maxLiveIslands;
import '../../plugins/islands/island_platform.dart';

@immutable
class DshAppSlot {
  const DshAppSlot({required this.id, required this.visible, required this.pinned, required this.used});

  final int id;

  final bool visible;

  final bool pinned;

  final int used;
}

List<int>? dshAppEvictions(List<DshAppSlot> live, int max, {required bool user}) {
  final excess = live.length + 1 - max;
  if (excess <= 0) return const [];
  final candidates = [
    for (final s in live)
      if (!s.pinned && (user || !s.visible)) s,
  ]..sort((a, b) => a.visible == b.visible ? a.used.compareTo(b.used) : (a.visible ? 1 : -1));
  if (candidates.length < excess) return null;
  return [for (final s in candidates.take(excess)) s.id];
}

class DshAppTicket {
  DshAppTicket._(this._budget, this.id, this._onEvict);

  final DshAppBudget _budget;
  final int id;
  final VoidCallback _onEvict;
  bool visible = true;
  bool pinned = false;
  int used = 0;
  bool _released = false;

  bool get released => _released;

  void touch() => used = ++_budget._clock;

  void release() {
    if (_released) return;
    _released = true;
    _budget._release(this);
  }
}

class DshAppBudget extends ChangeNotifier {
  // ignore: prefer_initializing_formals
  DshAppBudget({int max = 2}) : _max = max, _ready = true;

  DshAppBudget.forDevice([IslandPlatform? platform]) : _max = 1, _ready = false {
    final islands = platform ?? IslandPlatform.instance;
    unawaited(_size(islands));
    _trims = islands.events.listen((event) {
      if (event is IslandTrimMemory && event.low) _trim();
    });
  }

  static DshAppBudget instance = DshAppBudget.forDevice();

  int get max => _max;
  int _max;

  bool get ready => _ready;
  bool _ready;

  StreamSubscription<IslandPlatformEvent>? _trims;
  final _live = <DshAppTicket>[];
  int _clock = 0;
  int _ids = 0;

  int get liveCount => _live.length;

  DshAppTicket? request({required VoidCallback onEvict, bool user = false, bool evict = true}) {
    final slots = [for (final t in _live) DshAppSlot(id: t.id, visible: t.visible, pinned: t.pinned, used: t.used)];
    final out = evict ? dshAppEvictions(slots, max, user: user) : (slots.length < max ? const <int>[] : null);
    if (out == null) return null;
    for (final id in out) {
      final ticket = _live.firstWhere((t) => t.id == id);
      ticket._released = true;
      _live.remove(ticket);
      ticket._onEvict();
    }
    final ticket = DshAppTicket._(this, ++_ids, onEvict)..touch();
    _live.add(ticket);
    return ticket;
  }

  void _release(DshAppTicket ticket) {
    if (_live.remove(ticket)) scheduleMicrotask(notifyListeners);
  }

  Future<void> _size(IslandPlatform islands) async {
    var device = IslandDevice.unknown;
    try {
      device = await islands.device();
    } catch (_) {
    }
    _max = maxLiveIslands(device);
    _ready = true;
    notifyListeners();
  }

  void _trim() {
    for (final ticket in [..._live]) {
      if (ticket.visible || ticket.pinned) continue;
      ticket._released = true;
      _live.remove(ticket);
      ticket._onEvict();
    }
  }

  @override
  void dispose() {
    unawaited(_trims?.cancel());
    super.dispose();
  }
}
