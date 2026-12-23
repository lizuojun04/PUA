import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';


const easterEggStorageKey = 'dsh_easter_egg_v1';

const easterEggRequiredKnocks = 10;

const easterEggKnockWindow = Duration(milliseconds: 2200);

enum EasterEggBadgeId {
  chimneyKnocker('chimney_knocker'),
  nightWatch('night_watch'),
  horizonVoyager('horizon_voyager'),
  workshopCreator('workshop_creator');

  const EasterEggBadgeId(this.wireId);

  final String wireId;

  static EasterEggBadgeId? fromWire(String raw) {
    for (final id in values) {
      if (id.wireId == raw) return id;
    }
    return null;
  }
}

class EasterEggState {
  const EasterEggState({
    this.unlockedAtMs,
    this.callsign,
    this.visitedHorizon = false,
    this.badges = const {},
  });

  final int? unlockedAtMs;

  final String? callsign;

  final bool visitedHorizon;

  final Map<EasterEggBadgeId, int> badges;

  bool get isUnlocked => unlockedAtMs != null;
  int get unlockedCount => badges.length;
  bool hasBadge(EasterEggBadgeId id) => badges.containsKey(id);
  int? badgeUnlockedAtMs(EasterEggBadgeId id) => badges[id];

  List<String> get unlockedBadgeWireIds => [
    for (final id in EasterEggBadgeId.values)
      if (badges.containsKey(id)) id.wireId,
  ];

  EasterEggState copyWith({
    int? unlockedAtMs,
    String? callsign,
    bool? visitedHorizon,
    Map<EasterEggBadgeId, int>? badges,
  }) => EasterEggState(
    unlockedAtMs: unlockedAtMs ?? this.unlockedAtMs,
    callsign: callsign ?? this.callsign,
    visitedHorizon: visitedHorizon ?? this.visitedHorizon,
    badges: badges == null ? this.badges : Map.unmodifiable(badges),
  );

  Map<String, Object?> toJson() => {
    if (unlockedAtMs != null) 'unlockedAtMs': unlockedAtMs,
    if (callsign != null) 'callsign': callsign,
    'visitedHorizon': visitedHorizon,
    'badges': {for (final e in badges.entries) e.key.wireId: e.value},
  };

  static EasterEggState fromJsonString(String? raw) {
    if (raw == null || raw.isEmpty) return const EasterEggState();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const EasterEggState();
      final unlockedRaw = decoded['unlockedAtMs'];
      final unlockedAtMs = unlockedRaw is int ? unlockedRaw : null;
      final callsignRaw = decoded['callsign'];
      final callsign = callsignRaw is String && callsignRaw.isNotEmpty
          ? callsignRaw
          : (unlockedAtMs == null ? null : deriveEasterEggCallsign(unlockedAtMs));
      final badgesMap = <EasterEggBadgeId, int>{};
      if (decoded['badges'] case final Map<Object?, Object?> rawBadges) {
        for (final entry in rawBadges.entries) {
          final key = entry.key;
          final val = entry.value;
          if (key is String && val is int) {
            final badge = EasterEggBadgeId.fromWire(key);
            if (badge != null) badgesMap[badge] = val;
          }
        }
      }
      return EasterEggState(
        unlockedAtMs: unlockedAtMs,
        callsign: callsign,
        visitedHorizon: decoded['visitedHorizon'] == true,
        badges: Map.unmodifiable(badgesMap),
      );
    } on FormatException {
      return const EasterEggState();
    }
  }
}

String deriveEasterEggCallsign(int unlockedAtMs) {
  var hash = 0x811c9dc5;
  for (final unit in unlockedAtMs.toRadixString(16).codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  final folded = ((hash >> 16) ^ (hash & 0xffff)) & 0xffff;
  final nonZero = folded == 0 ? 0x042a : folded;
  return nonZero.toRadixString(16).toUpperCase().padLeft(4, '0');
}

bool isEasterEggNightWatch(DateTime localTime) => localTime.hour >= 0 && localTime.hour < 5;

final easterEggClockProvider = Provider<DateTime Function()>((_) => DateTime.now);

final easterEggProvider = NotifierProvider<EasterEggController, EasterEggState>(EasterEggController.new);

class EasterEggController extends Notifier<EasterEggState> {
  Future<void>? _loading;

  @override
  EasterEggState build() {
    _loading = _load();
    return const EasterEggState();
  }

  Future<void> get ready => _loading ?? Future.value();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final disk = EasterEggState.fromJsonString(prefs.getString(easterEggStorageKey));
      final hasRemoteHost = _ambientFromPrefs(prefs);
      if (!ref.mounted) return;
      state = _merge(disk, state);
      if (state.isUnlocked) {
        syncAmbientBadges(
          now: ref.read(easterEggClockProvider)(),
          hasRemoteHost: hasRemoteHost,
        );
      }
    } on Object catch (_) {}
  }

  static bool _ambientFromPrefs(SharedPreferences prefs) {
    var hasRemoteHost = false;
    final rawHosts = prefs.getString('remote_ssh_hosts');
    if (rawHosts != null && rawHosts.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawHosts);
        hasRemoteHost = decoded is List && decoded.isNotEmpty;
      } on FormatException {
        hasRemoteHost = false;
      }
    }
    return hasRemoteHost;
  }

  Future<bool> readAmbientSignals() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final hasRemoteHost = _ambientFromPrefs(prefs);
      return hasRemoteHost;
    } on Object {
      return false;
    }
  }

  static EasterEggState _merge(EasterEggState disk, EasterEggState memory) {
    final diskHasAny =
        disk.isUnlocked ||
        disk.visitedHorizon ||
        disk.badges.isNotEmpty;
    final memoryHasAny =
        memory.isUnlocked ||
        memory.visitedHorizon ||
        memory.badges.isNotEmpty;
    if (!diskHasAny && !memoryHasAny) {
      return const EasterEggState();
    }
    final mergedBadges = <EasterEggBadgeId, int>{...disk.badges};
    for (final entry in memory.badges.entries) {
      final existing = mergedBadges[entry.key];
      if (existing == null || entry.value < existing) {
        mergedBadges[entry.key] = entry.value;
      }
    }
    final unlockedAt = switch ((disk.unlockedAtMs, memory.unlockedAtMs)) {
      (final int a, final int b) => a <= b ? a : b,
      (final int a, null) => a,
      (null, final int b) => b,
      (null, null) => null,
    };
    return EasterEggState(
      unlockedAtMs: unlockedAt,
      callsign: disk.callsign ?? memory.callsign ?? (unlockedAt == null ? null : deriveEasterEggCallsign(unlockedAt)),
      visitedHorizon: disk.visitedHorizon || memory.visitedHorizon,
      badges: Map.unmodifiable(mergedBadges),
    );
  }

  Future<void> _persist(EasterEggState snapshot) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(easterEggStorageKey, jsonEncode(snapshot.toJson()));
    } on Object catch (_) {}
  }

  ({bool newlyUnlocked, List<EasterEggBadgeId> newBadges}) unlockFromKnocks({
    DateTime? now,
    bool hasRemoteHost = false,
  }) {
    final clock = (now ?? ref.read(easterEggClockProvider)()).toLocal();
    final ts = clock.toUtc().millisecondsSinceEpoch;
    final wasUnlocked = state.isUnlocked;
    final nextBadges = <EasterEggBadgeId, int>{...state.badges};
    final added = <EasterEggBadgeId>[];

    void grant(EasterEggBadgeId id) {
      if (!nextBadges.containsKey(id)) {
        nextBadges[id] = ts;
        added.add(id);
      }
    }

    grant(EasterEggBadgeId.chimneyKnocker);
    if (isEasterEggNightWatch(clock)) grant(EasterEggBadgeId.nightWatch);
    if (hasRemoteHost || state.visitedHorizon) grant(EasterEggBadgeId.horizonVoyager);

    final unlockedAt = state.unlockedAtMs ?? ts;
    final next = state.copyWith(
      unlockedAtMs: unlockedAt,
      callsign: state.callsign ?? deriveEasterEggCallsign(unlockedAt),
      badges: nextBadges,
    );
    state = next;
    unawaited(_persist(next));
    return (newlyUnlocked: !wasUnlocked, newBadges: added);
  }

  List<EasterEggBadgeId> syncAmbientBadges({
    DateTime? now,
    bool hasRemoteHost = false,
  }) {
    if (!state.isUnlocked) return const [];
    final clock = (now ?? ref.read(easterEggClockProvider)()).toLocal();
    final ts = clock.toUtc().millisecondsSinceEpoch;
    final nextBadges = <EasterEggBadgeId, int>{...state.badges};
    final added = <EasterEggBadgeId>[];

    void grant(EasterEggBadgeId id) {
      if (!nextBadges.containsKey(id)) {
        nextBadges[id] = ts;
        added.add(id);
      }
    }

    if (isEasterEggNightWatch(clock)) grant(EasterEggBadgeId.nightWatch);
    if (hasRemoteHost || state.visitedHorizon) grant(EasterEggBadgeId.horizonVoyager);

    if (added.isEmpty) return const [];
    final next = state.copyWith(badges: nextBadges);
    state = next;
    unawaited(_persist(next));
    return added;
  }

  bool markHorizonVisited({DateTime? now}) {
    final ts = (now ?? ref.read(easterEggClockProvider)()).toUtc().millisecondsSinceEpoch;
    final nextBadges = <EasterEggBadgeId, int>{...state.badges};
    var granted = false;
    if (state.isUnlocked && !nextBadges.containsKey(EasterEggBadgeId.horizonVoyager)) {
      nextBadges[EasterEggBadgeId.horizonVoyager] = ts;
      granted = true;
    }
    if (state.visitedHorizon && !granted) return false;
    final next = state.copyWith(visitedHorizon: true, badges: nextBadges);
    state = next;
    unawaited(_persist(next));
    return granted;
  }

  void recordWorkshopCreator() {
    if (state.hasBadge(EasterEggBadgeId.workshopCreator)) return;
    final ts = ref.read(easterEggClockProvider)().toUtc().millisecondsSinceEpoch;
    final nextBadges = {...state.badges, EasterEggBadgeId.workshopCreator: ts};
    final next = state.copyWith(
      badges: nextBadges,
    );
    state = next;
    unawaited(_persist(next));
  }

}
