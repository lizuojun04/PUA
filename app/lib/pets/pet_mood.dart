import 'package:flutter/foundation.dart';

import '../state/hosts_state.dart';
import 'pet_pack.dart';
import 'pet_state.dart';

enum PetScope {
  global,

  focus,
}

enum PetActivity {
  none,

  thinking,

  working,

  waiting,

  stopping,
}

@immutable
class PetRun {
  const PetRun(this.host, this.sessionId, {this.subagent = false, String? root, this.since, this.title})
    : root = root ?? sessionId;

  final HostRef host;
  final String sessionId;
  final bool subagent;

  final String root;

  final DateTime? since;

  final String? title;

  @override
  bool operator ==(Object other) =>
      other is PetRun &&
      other.host == host &&
      other.sessionId == sessionId &&
      other.subagent == subagent &&
      other.root == root &&
      other.since == since &&
      other.title == title;

  @override
  int get hashCode => Object.hash(host, sessionId, subagent, root, since, title);
}

@immutable
class PetPending {
  const PetPending({
    required this.host,
    required this.sessionId,
    required this.key,
    this.question = false,
    this.approvable = true,
    this.syntheticKey = false,
    this.detail,
  });

  final HostRef host;

  final String sessionId;

  final String key;
  final bool question;

  final bool approvable;

  final bool syntheticKey;

  final String? detail;

  String? get realEventId => syntheticKey || key.isEmpty ? null : key;

  String get id => '${host.kind.name}:${host.id}|$sessionId|$key';

  PetTarget get target => PetTarget(host, sessionId);

  @override
  bool operator ==(Object other) =>
      other is PetPending &&
      other.host == host &&
      other.sessionId == sessionId &&
      other.key == key &&
      other.question == question &&
      other.approvable == approvable &&
      other.syntheticKey == syntheticKey &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(host, sessionId, key, question, approvable, syntheticKey, detail);
}

@immutable
class PetFocus {
  const PetFocus({
    required this.host,
    required this.sessionId,
    this.title,
    this.activity = PetActivity.none,
    this.compacting = false,
    this.waitingKey,
    this.waitingQuestion = false,
    this.waitingApprovable = true,
  });

  final HostRef host;
  final String sessionId;

  final String? title;
  final PetActivity activity;
  final bool compacting;

  final String? waitingKey;
  final bool waitingQuestion;
  final bool waitingApprovable;

  bool get running => activity != PetActivity.none;

  PetTarget get target => PetTarget(host, sessionId);

  bool isOf(HostRef h, String id) => h == host && id == sessionId;

  @override
  bool operator ==(Object other) =>
      other is PetFocus &&
      other.host == host &&
      other.sessionId == sessionId &&
      other.title == title &&
      other.activity == activity &&
      other.compacting == compacting &&
      other.waitingKey == waitingKey &&
      other.waitingQuestion == waitingQuestion &&
      other.waitingApprovable == waitingApprovable;

  @override
  int get hashCode =>
      Object.hash(host, sessionId, title, activity, compacting, waitingKey, waitingQuestion, waitingApprovable);
}

@immutable
class PetSignals {
  const PetSignals({
    this.focus,
    this.viewed = false,
    this.runs = const [],
    this.pending = const [],
    required this.lastInteraction,
    this.carrying = false,
    this.quiet = false,
  });

  final PetFocus? focus;

  final bool viewed;

  final List<PetRun> runs;

  final List<PetPending> pending;

  final DateTime lastInteraction;

  final bool carrying;

  final bool quiet;

  int get subRuns => runs.where((r) => r.subagent).length;

  int get topRuns {
    final focus = this.focus;
    final listed = runs.where((r) => !r.subagent).length;
    if (focus == null || !focus.running) return listed;
    final has = runs.any((r) => !r.subagent && focus.isOf(r.host, r.sessionId));
    return has ? listed : listed + 1;
  }

  bool runsNow(HostRef host, String sessionId) =>
      (focus?.isOf(host, sessionId) ?? false) && focus!.running ||
      runs.any((r) => !r.subagent && r.host == host && r.sessionId == sessionId);
}

enum PetEventKind { done, failed, stopped, approval, question }

@immutable
class PetEvent {
  const PetEvent({
    required this.kind,
    required this.host,
    required this.sessionId,
    required this.key,
    required this.at,
    this.title,
    this.bubble = false,
    this.ask,
    this.preview,
  });

  final PetEventKind kind;
  final HostRef host;

  final String sessionId;

  final String key;
  final String? title;
  final DateTime at;

  final bool bubble;

  final PetAsk? ask;

  final String? preview;

  PetTarget get target => PetTarget(host, sessionId);

  PetBubbleKind? get bubbleKind => switch (kind) {
    PetEventKind.done => PetBubbleKind.done,
    PetEventKind.failed => PetBubbleKind.failed,
    PetEventKind.approval => PetBubbleKind.approval,
    PetEventKind.question => PetBubbleKind.question,
    PetEventKind.stopped => null,
  };
}

@immutable
class PetTimings {
  const PetTimings({
    this.minDisplay = defaultMinDisplay,
    this.autoReturn = defaultAutoReturn,
    this.sleepAfter = const Duration(seconds: 60),
    this.wake = const Duration(milliseconds: 1500),
  });

  factory PetTimings.of(PetPack? pack) {
    if (pack == null) return const PetTimings();
    return PetTimings(
      minDisplay: {...defaultMinDisplay, ...pack.minDisplay},
      autoReturn: {...defaultAutoReturn, ...pack.autoReturn}..remove('notification'),
      sleepAfter: pack.sleepAfter,
      wake: Duration(milliseconds: pack.wakeDuration),
    );
  }

  static const defaultMinDisplay = {
    'attention': 5200,
    'error': 4800,
    'sweeping': 5600,
    'notification': 3200,
    'carrying': 3200,
    'working': 1000,
    'thinking': 1000,
  };
  static const defaultAutoReturn = {'attention': 5200, 'error': 4800, 'sweeping': 300000, 'carrying': 3200};

  static const doneHold = Duration(milliseconds: 1500);

  static const tierHold = Duration(seconds: 5);

  static const mergeWindow = Duration(seconds: 2);

  static const queueFor = Duration(seconds: 10);

  static const readFor = Duration(seconds: 30);

  final Map<String, int> minDisplay;
  final Map<String, int> autoReturn;
  final Duration sleepAfter;
  final Duration wake;

  static const awaySleepAfter = Duration(minutes: 5);

  PetTimings away() => sleepAfter >= awaySleepAfter
      ? this
      : PetTimings(minDisplay: minDisplay, autoReturn: autoReturn, sleepAfter: awaySleepAfter, wake: wake);

  Duration minDisplayOf(PetStateName s) => Duration(milliseconds: minDisplay[s.name] ?? 0);
  Duration? autoReturnOf(PetStateName s) =>
      autoReturn[s.name] == null ? null : Duration(milliseconds: autoReturn[s.name]!);

  @override
  bool operator ==(Object other) =>
      other is PetTimings &&
      mapEquals(other.minDisplay, minDisplay) &&
      mapEquals(other.autoReturn, autoReturn) &&
      other.sleepAfter == sleepAfter &&
      other.wake == wake;

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(minDisplay.entries.map((e) => '${e.key}=${e.value}')),
    Object.hashAllUnordered(autoReturn.entries.map((e) => '${e.key}=${e.value}')),
    sleepAfter,
    wake,
  );
}

int petPriority(PetStateName s) => switch (s) {
  PetStateName.error => 8,
  PetStateName.notification => 7,
  PetStateName.sweeping => 6,
  PetStateName.attention => 5,
  PetStateName.carrying || PetStateName.juggling => 4,
  PetStateName.working => 3,
  PetStateName.thinking => 2,
  PetStateName.idle || PetStateName.waking => 1,
  PetStateName.sleeping => 0,
};

bool _busy(PetStateName s) => s == PetStateName.thinking || s == PetStateName.working || s == PetStateName.juggling;

@immutable
class PetFlash {
  const PetFlash(this.state, this.until, this.target);

  final PetStateName state;
  final DateTime until;
  final PetTarget target;
}

@immutable
class PetUnseen {
  const PetUnseen(this.kind, this.at);

  final PetBubbleKind kind;
  final DateTime at;
}

@immutable
class PetMood {
  const PetMood({
    required this.shown,
    required this.since,
    this.tier = 0,
    this.lowerTier,
    this.lowerSince,
    this.flash,
    this.held = const [],
    this.bubble,
    this.bubbleAt,
    this.merged = const {},
    this.queued,
    this.queuedAt,
    this.unseen = const {},
    this.pendingSince = const {},
    this.compactSince,
    this.lastBusy,
    this.wakingUntil,
    this.next,
  });

  factory PetMood.initial(DateTime now) => PetMood(shown: PetStateName.idle, since: now, lastBusy: now);

  final PetStateName shown;
  final DateTime since;
  final int tier;

  final int? lowerTier;
  final DateTime? lowerSince;
  final PetFlash? flash;

  final List<PetEvent> held;
  final PetBubble? bubble;

  final DateTime? bubbleAt;
  final Set<PetTarget> merged;

  final PetBubble? queued;
  final DateTime? queuedAt;
  final Map<PetTarget, PetUnseen> unseen;

  final Map<String, DateTime> pendingSince;

  final DateTime? compactSince;

  final DateTime? lastBusy;
  final DateTime? wakingUntil;

  final DateTime? next;

  PetMood copyWith({PetBubble? bubble, bool clearBubble = false}) => PetMood(
    shown: shown,
    since: since,
    tier: tier,
    lowerTier: lowerTier,
    lowerSince: lowerSince,
    flash: flash,
    held: held,
    bubble: clearBubble ? null : (bubble ?? this.bubble),
    bubbleAt: clearBubble ? null : bubbleAt,
    merged: clearBubble ? const {} : merged,
    queued: queued,
    queuedAt: queuedAt,
    unseen: unseen,
    pendingSince: pendingSince,
    compactSince: compactSince,
    lastBusy: lastBusy,
    wakingUntil: wakingUntil,
    next: next,
  );
}

PetMood reducePetMood(
  PetMood prev,
  PetSignals signals,
  DateTime now, {
  List<PetEvent> events = const [],
  PetTimings timings = const PetTimings(),
  PetScope scope = PetScope.global,
}) {
  final wake = <DateTime>[];
  void at(DateTime? t) {
    if (t != null && t.isAfter(now)) wake.add(t);
  }

  final focus = signals.focus;
  final global = scope == PetScope.global;
  bool inScope(HostRef host, String sessionId) => global || (focus?.isOf(host, sessionId) ?? false);
  bool viewing(HostRef host, String sessionId) => signals.viewed && (focus?.isOf(host, sessionId) ?? false);

  var flash = prev.flash != null && prev.flash!.until.isAfter(now) ? prev.flash : null;
  var bubble = prev.bubble;
  var bubbleAt = prev.bubbleAt;
  var merged = prev.merged;
  var queued = prev.queued;
  var queuedAt = prev.queuedAt;
  final unseen = {...prev.unseen};
  final held = [...prev.held];

  void flashOf(PetStateName state, PetTarget target) {
    if (!inScope(target.host, target.sessionId)) return;
    if (flash != null && petPriority(flash!.state) > petPriority(state)) return;
    final hold = timings.autoReturnOf(state) ?? timings.minDisplayOf(state);
    flash = PetFlash(state, now.add(hold), target);
  }

  void offer(PetEvent e) {
    final kind = e.bubbleKind;
    if (!global || !e.bubble || kind == null) return;
    PetBubble make() => PetBubble(
      id: '${e.host.kind.name}:${e.host.id}|${e.sessionId}|${e.key}|${e.at.microsecondsSinceEpoch}',
      kind: kind,
      title: e.title,
      target: e.target,
      until: now.add(e.ask != null || e.preview != null ? PetTimings.readFor : kind.shownFor),
      ask: e.ask,
      preview: e.preview,
    );
    final current = bubble != null && bubble!.until.isAfter(now) ? bubble : null;
    if (current == null) {
      bubble = make();
      bubbleAt = now;
      merged = {e.target};
    } else if (current.kind == kind && now.difference(bubbleAt ?? now) < PetTimings.mergeWindow) {
      if (!merged.contains(e.target)) {
        merged = {...merged, e.target};
        bubble = current.copyWith(count: merged.length, until: now.add(kind.shownFor));
      }
    } else if (kind.rank >= current.kind.rank) {
      if (kind.rank > current.kind.rank) {
        queued = current;
        queuedAt = now;
      }
      bubble = make();
      bubbleAt = now;
      merged = {e.target};
    } else {
      queued = make();
      queuedAt = now;
    }
  }

  for (final e in events) {
    switch (e.kind) {
      case PetEventKind.done:
        held.add(e);
      case PetEventKind.failed:
        flashOf(PetStateName.error, e.target);
        if (!viewing(e.host, e.sessionId)) unseen[e.target] = PetUnseen(PetBubbleKind.failed, now);
        offer(e);
      case PetEventKind.approval || PetEventKind.question:
        offer(e);
      case PetEventKind.stopped:
        held.removeWhere((h) => h.host == e.host && h.sessionId == e.sessionId);
    }
  }

  for (final h in [...held]) {
    if (signals.runsNow(h.host, h.sessionId)) {
      held.remove(h);
      continue;
    }
    final ripe = h.at.add(PetTimings.doneHold);
    if (ripe.isAfter(now)) {
      at(ripe);
      continue;
    }
    held.remove(h);
    flashOf(PetStateName.attention, h.target);
    if (!viewing(h.host, h.sessionId)) unseen[h.target] = PetUnseen(PetBubbleKind.done, now);
    offer(h);
  }

  final pendingIds = {for (final p in signals.pending) p.id};
  bool stale(PetBubble b) {
    if (!b.kind.waits) return false;
    final prefix = '${b.target.host.kind.name}:${b.target.host.id}|${b.target.sessionId}|';
    return prev.pendingSince.keys.any((id) => id.startsWith(prefix)) && !pendingIds.any((id) => id.startsWith(prefix));
  }

  if (bubble != null && (!bubble!.until.isAfter(now) || stale(bubble!))) {
    bubble = null;
    bubbleAt = null;
    merged = const {};
  }
  if (queued != null && (stale(queued!) || now.difference(queuedAt ?? now) > PetTimings.queueFor)) {
    queued = null;
    queuedAt = null;
  }
  if (bubble == null && queued != null) {
    final q = queued!;
    bubble = q.copyWith(until: now.add(q.ask != null || q.preview != null ? PetTimings.readFor : q.kind.shownFor));
    bubbleAt = now;
    merged = {queued!.target};
    queued = null;
    queuedAt = null;
  }
  if (signals.quiet) {
    bubble = null;
    bubbleAt = null;
    merged = const {};
    queued = null;
    queuedAt = null;
  }
  at(bubble?.until);
  at(queuedAt?.add(PetTimings.queueFor));
  at(flash?.until);

  if (signals.viewed && focus != null) unseen.remove(focus.target);

  final pendingSince = <String, DateTime>{for (final id in pendingIds) id: prev.pendingSince[id] ?? now};
  final compactSince = focus?.compacting ?? false ? (prev.compactSince ?? now) : null;

  final candidates = <(PetStateName, int)>[];
  if (flash?.state == PetStateName.error) candidates.add((PetStateName.error, 0));
  if (signals.pending.any((p) => inScope(p.host, p.sessionId))) candidates.add((PetStateName.notification, 0));
  if (compactSince != null) {
    final fold = timings.autoReturnOf(PetStateName.sweeping);
    final end = fold == null ? null : compactSince.add(fold);
    at(end);
    if (end == null || end.isAfter(now)) candidates.add((PetStateName.sweeping, 0));
  }
  if (flash?.state == PetStateName.attention) candidates.add((PetStateName.attention, 0));
  if (signals.carrying) candidates.add((PetStateName.carrying, 0));
  final subs = global
      ? signals.subRuns
      : signals.runs
            .where((r) => r.subagent && focus != null && r.host == focus.host && r.root == focus.sessionId)
            .length;
  if (subs > 0) candidates.add((PetStateName.juggling, signals.subRuns.clamp(1, 2)));
  final activity = focus?.activity ?? PetActivity.none;
  final others = global ? signals.topRuns - (focus != null && focus.running ? 1 : 0) : 0;
  final workingTier = signals.topRuns.clamp(1, 3);
  if (activity == PetActivity.working || others > 0) {
    candidates.add((PetStateName.working, workingTier));
  } else if (activity == PetActivity.thinking) {
    candidates.add((PetStateName.thinking, 0));
  } else if (activity == PetActivity.stopping) {
    candidates.add(_busy(prev.shown) ? (prev.shown, prev.tier) : (PetStateName.thinking, 0));
  }
  candidates.sort((a, b) => petPriority(b.$1).compareTo(petPriority(a.$1)));
  var (target, targetTier) = candidates.firstOrNull ?? (PetStateName.idle, 0);

  var lastBusy = prev.lastBusy ?? prev.since;
  if (target != PetStateName.idle) lastBusy = now;
  final touched = signals.lastInteraction.isAfter(lastBusy) ? signals.lastInteraction : lastBusy;
  if (target == PetStateName.idle) {
    final sleepAt = touched.add(timings.sleepAfter);
    if (!sleepAt.isAfter(now)) {
      target = PetStateName.sleeping;
    } else {
      at(sleepAt);
    }
  }
  var wakingUntil = prev.wakingUntil;
  if (prev.shown == PetStateName.sleeping && target != PetStateName.sleeping) wakingUntil = now.add(timings.wake);
  if (target == PetStateName.sleeping || (wakingUntil != null && !wakingUntil.isAfter(now))) wakingUntil = null;

  PetMood settle(PetStateName state, int tier, {int? lowerTier, DateTime? lowerSince, bool hold = false}) {
    final same = state == prev.shown;
    return PetMood(
      shown: state,
      since: same ? prev.since : now,
      tier: tier,
      lowerTier: lowerTier,
      lowerSince: lowerSince,
      flash: flash,
      held: held,
      bubble: bubble,
      bubbleAt: bubbleAt,
      merged: merged,
      queued: queued,
      queuedAt: queuedAt,
      unseen: unseen,
      pendingSince: pendingSince,
      compactSince: compactSince,
      lastBusy: lastBusy,
      wakingUntil: wakingUntil,
      next: wake.isEmpty ? null : wake.reduce((a, b) => a.isBefore(b) ? a : b),
    );
  }

  if (wakingUntil != null) {
    if (petPriority(target) < petPriority(PetStateName.notification)) {
      at(wakingUntil);
      return settle(PetStateName.waking, 0);
    }
    wakingUntil = null;
  }

  final shown = prev.shown == PetStateName.waking ? PetStateName.idle : prev.shown;
  if (target == shown) {
    if (targetTier >= prev.tier) return settle(target, targetTier);
    final since = prev.lowerTier == targetTier ? prev.lowerSince ?? now : now;
    final end = since.add(PetTimings.tierHold);
    if (end.isAfter(now)) {
      at(end);
      return settle(shown, prev.tier, lowerTier: targetTier, lowerSince: since);
    }
    return settle(target, targetTier);
  }
  if (petPriority(target) <= petPriority(shown) && prev.shown != PetStateName.waking) {
    final end = prev.since.add(timings.minDisplayOf(shown));
    if (end.isAfter(now)) {
      at(end);
      return settle(shown, prev.tier);
    }
  }
  return settle(target, targetTier);
}

PetTarget? petTarget(PetMood mood, PetSignals signals) {
  PetPending? longest;
  DateTime? first;
  for (final p in signals.pending) {
    final since = mood.pendingSince[p.id];
    if (longest == null || (since != null && (first == null || since.isBefore(first)))) {
      longest = p;
      first = since;
    }
  }
  if (longest != null) return longest.target;
  for (final kind in [PetBubbleKind.failed, PetBubbleKind.done]) {
    MapEntry<PetTarget, PetUnseen>? latest;
    for (final e in mood.unseen.entries) {
      if (e.value.kind == kind && (latest == null || e.value.at.isAfter(latest.value.at))) latest = e;
    }
    if (latest != null) return latest.key;
  }
  final focus = signals.focus;
  PetRun? recent;
  for (final r in signals.runs) {
    if (r.subagent) continue;
    if (recent == null || (r.since != null && (recent.since == null || r.since!.isAfter(recent.since!)))) recent = r;
  }
  if (recent != null) return PetTarget(recent.host, recent.sessionId);
  if (focus != null && focus.running) return focus.target;
  return focus?.target;
}

bool petActive(PetMood mood, PetSignals signals) =>
    signals.runs.isNotEmpty || (signals.focus?.running ?? false) || signals.pending.isNotEmpty || mood.bubble != null;
