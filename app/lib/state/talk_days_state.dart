import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'visit_days_state.dart';

@immutable
class TalkDays {
  const TalkDays({this.days = const {}, this.seenDay, this.seenTurns = 0, this.filling = false, this.loaded = false});

  final Map<int, int> days;

  final int? seenDay;
  final int seenTurns;

  final bool filling;

  final bool loaded;

  TalkDays copyWith({Map<int, int>? days, int? seenDay, int? seenTurns, bool? filling}) => TalkDays(
    days: days ?? this.days,
    seenDay: seenDay ?? this.seenDay,
    seenTurns: seenTurns ?? this.seenTurns,
    filling: filling ?? this.filling,
    loaded: true,
  );
}

final talkDaysProvider = NotifierProvider<TalkDaysController, TalkDays>(TalkDaysController.new);

class TalkDaysController extends Notifier<TalkDays> {
  static const _daysKey = 'talk.days';
  static const _seenKey = 'talk.seen';
  static const _sinceKey = 'talk.since';

  static const _keep = 400;

  SharedPreferences? _prefs;
  final _ready = Completer<void>();

  late DateTime _built;

  int _early = 0;

  Map<int, int> _saved = const {};
  Set<String> _filled = const {};
  DateTime? _since;

  DateTime _now() => ref.read(visitClockProvider)();

  Future<void> get ready => _ready.future;

  DateTime get since => _since ?? _now();

  @override
  TalkDays build() {
    _built = _now();
    unawaited(_load());
    return const TalkDays();
  }

  Future<void> _load() async {
    final SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } on Object {
      return;
    }
    if (!ref.mounted) return;
    _prefs = prefs;
    var since = prefs.getInt(_sinceKey);
    if (since == null) {
      since = _built.millisecondsSinceEpoch;
      unawaited(prefs.setInt(_sinceKey, since));
    }
    _since = DateTime.fromMillisecondsSinceEpoch(since);
    final (saved, filled) = _decode(prefs.getString(_daysKey));
    _saved = saved;
    _filled = filled;
    final seen = prefs.getString(_seenKey)?.split(':');
    state = TalkDays(
      days: _saved,
      seenDay: seen?.length == 2 ? int.tryParse(seen![0]) : null,
      seenTurns: seen?.length == 2 ? int.tryParse(seen![1]) ?? 0 : 0,
      loaded: true,
    );
    if (_early > 0) {
      final early = _early;
      _early = 0;
      _add(early);
    }
    _ready.complete();
  }

  static (Map<int, int>, Set<String>) _decode(String? json) {
    if (json == null) return (const {}, const {});
    try {
      final record = jsonDecode(json);
      if (record is! Map) return (const {}, const {});
      final days = record['days'];
      final filled = record['filled'];
      return (
        {
          if (days is Map)
            for (final MapEntry(:key, :value) in days.entries)
              if (int.tryParse('$key') case final day? when value is int && value > 0) day: value,
        },
        {if (filled is List) ...filled.whereType<String>()},
      );
    } on FormatException {
      return (const {}, const {});
    }
  }

  void count({DateTime? at}) {
    if (!state.loaded) {
      _early++;
      return;
    }
    _add(1, dayKey(at ?? _now()));
  }

  void _add(int turns, [int? day]) {
    day ??= dayKey(_now());
    _saved = {..._saved, day: (_saved[day] ?? 0) + turns};
    state = state.copyWith(days: {...state.days, day: (state.days[day] ?? 0) + turns});
    _save();
  }

  void _save() {
    final now = _now();
    final oldest = dayKey(DateTime(now.year, now.month, now.day - _keep));
    _saved = {
      for (final MapEntry(:key, :value) in _saved.entries)
        if (key >= oldest) key: value,
    };
    unawaited(
      _prefs?.setString(
        _daysKey,
        jsonEncode({
          'days': {for (final e in _saved.entries) '${e.key}': e.value},
          'filled': _filled.toList(),
        }),
      ),
    );
  }

  Future<void> seen(int day, int turns) async {
    if (state.seenDay == day && state.seenTurns == turns) return;
    state = state.copyWith(seenDay: day, seenTurns: turns);
    await _prefs?.setString(_seenKey, '$day:$turns');
  }

  bool filled(String source) => _filled.contains(source);

  void fill(String source, Map<int, int> turns, {bool done = false}) {
    if (_filled.contains(source)) return;
    Map<int, int> plus(Map<int, int> into) => {
      ...into,
      for (final MapEntry(:key, :value) in turns.entries) key: (into[key] ?? 0) + value,
    };
    if (!done) {
      state = state.copyWith(days: plus(_saved));
      return;
    }
    _saved = plus(_saved);
    _filled = {..._filled, source};
    _save();
    state = state.copyWith(days: _saved);
  }

  set filling(bool value) {
    if (state.filling == value) return;
    state = TalkDays(
      days: value ? state.days : _saved,
      seenDay: state.seenDay,
      seenTurns: state.seenTurns,
      filling: value,
      loaded: state.loaded,
    );
  }
}
