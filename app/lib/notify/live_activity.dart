import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../l10n/l10n.dart';
import '../pets/pet_mood.dart';
import '../pets/pet_state.dart';
import 'chat_alerts.dart' show alertTitle;

enum LiveKind { running, waiting, done, failed }

@immutable
class LiveActivity {
  const LiveActivity({
    required this.kind,
    required this.title,
    required this.text,
    required this.chip,
    required this.publicText,
    required this.mood,
    this.since,
    this.target,
    this.eventId,
    this.focusChip,
    this.requestId,
    this.approveLabel,
    this.declineLabel,
    this.hasActiveRuns,
    this.badgeCount,
  });

  final LiveKind kind;

  final String title;
  final String text;

  final String chip;

  final String? focusChip;

  final String publicText;

  final PetStateName mood;

  final DateTime? since;

  final PetTarget? target;

  final String? eventId;

  final String? requestId;
  final String? approveLabel;
  final String? declineLabel;

  final bool? hasActiveRuns;

  final int? badgeCount;

  Map<String, Object?> toMap() => {
    'kind': kind.name,
    'title': title,
    'text': text,
    'chip': chip,
    'publicText': publicText,
    'mood': mood.name,
    'sinceMs': ?since?.millisecondsSinceEpoch,
    if (target case final target?) ...target.toMap(),
    'eventId': ?eventId,
    'focusChip': ?focusChip,
    'requestId': ?requestId,
    'approveLabel': ?approveLabel,
    'declineLabel': ?declineLabel,
    'hasActiveRuns': ?hasActiveRuns,
    'badgeCount': ?badgeCount,
  };

  @override
  bool operator ==(Object other) =>
      other is LiveActivity &&
      other.kind == kind &&
      other.title == title &&
      other.text == text &&
      other.chip == chip &&
      other.focusChip == focusChip &&
      other.publicText == publicText &&
      other.mood == mood &&
      other.since == since &&
      other.target == target &&
      other.eventId == eventId &&
      other.requestId == requestId &&
      other.approveLabel == approveLabel &&
      other.declineLabel == declineLabel &&
      other.hasActiveRuns == hasActiveRuns &&
      other.badgeCount == badgeCount;

  @override
  int get hashCode => Object.hash(
    kind,
    title,
    text,
    chip,
    focusChip,
    publicText,
    mood,
    since,
    target,
    eventId,
    requestId,
    approveLabel,
    declineLabel,
    hasActiveRuns,
    badgeCount,
  );

  @override
  String toString() => 'LiveActivity(${kind.name} "$title" · $text)';
}

LiveActivity? liveActivityOf({
  required PetState pet,
  required List<PetRun> runs,
  required List<PetPending> pending,
  PetFocus? focus,
  Map<PetTarget, String> titles = const {},
  bool showDone = true,
  bool showFailed = true,
}) {
  final l10n = appL10n;
  final roots = {for (final r in runs) PetTarget(r.host, r.root)};
  final running = roots.isNotEmpty;
  final fallbackTarget = pet.target ?? (running ? roots.first : null);
  if (fallbackTarget == null) return null;

  DateTime? started(PetTarget t) {
    DateTime? first;
    for (final r in runs) {
      final since = r.since;
      if (r.host != t.host || r.root != t.sessionId || since == null) continue;
      if (first == null || since.isBefore(first)) first = since;
    }
    return first;
  }

  String titleFor(PetTarget t) {
    var title = titles[t];
    for (final r in runs) {
      final candidate = r.title;
      if (r.host == t.host && r.root == t.sessionId && candidate != null && candidate.trim().isNotEmpty) {
        title = candidate;
        break;
      }
    }
    final focusedTitle = focus?.title;
    if (focus?.target == t && focusedTitle != null && focusedTitle.trim().isNotEmpty) {
      title = focusedTitle;
    }
    return alertTitle(title);
  }

  PetTarget? runningTarget() {
    if (!running) return null;
    if (pet.target != null && roots.contains(pet.target)) return pet.target;
    PetRun? recent;
    for (final r in runs) {
      if (r.subagent) continue;
      if (recent == null || (r.since != null && (recent.since == null || r.since!.isAfter(recent.since!)))) {
        recent = r;
      }
    }
    return recent != null ? PetTarget(recent.host, recent.root) : roots.first;
  }

  int badgeCountFor(LiveKind kind) => switch (kind) {
    LiveKind.done || LiveKind.failed => roots.length.clamp(0, 99),
    LiveKind.waiting => math
        .max(pending.length - 1, {...roots, for (final p in pending) p.target}.length - 1)
        .clamp(0, 99),
    LiveKind.running => (roots.length - 1).clamp(0, 99),
  };

  String counted(String line) => roots.length > 1 ? '$line · ${l10n.liveRunsCount(roots.length)}' : line;

  LiveActivity make(
    LiveKind kind,
    PetTarget target,
    String text,
    String chip,
    String focusChip,
    String publicText, {
    String? eventId,
    String? requestId,
  }) => LiveActivity(
    kind: kind,
    title: titleFor(target),
    text: text,
    chip: chip,
    focusChip: focusChip,
    publicText: publicText,
    mood: pet.state,
    since: kind == LiveKind.running || kind == LiveKind.waiting ? started(target) : null,
    target: target,
    eventId: eventId,
    requestId: requestId,
    approveLabel: requestId != null ? l10n.liveApprove : null,
    declineLabel: requestId != null ? l10n.liveDecline : null,
    hasActiveRuns: running,
    badgeCount: badgeCountFor(kind),
  );

  LiveActivity? runningAs(PetStateName state) {
    final target = runningTarget();
    if (target == null) return null;
    final (text, chip, focusChip) = switch (state) {
      PetStateName.working => (l10n.liveWorking, l10n.liveChipWorking, l10n.liveFocusChipWorking),
      PetStateName.juggling => (l10n.liveJuggling, l10n.liveChipJuggling, l10n.liveFocusChipJuggling),
      PetStateName.sweeping => (l10n.liveSweeping, l10n.liveChipSweeping, l10n.liveFocusChipSweeping),
      _ => (l10n.liveThinking, l10n.liveChipThinking, l10n.liveFocusChipThinking),
    };
    return make(LiveKind.running, target, counted(text), chip, focusChip, l10n.livePublicRunning);
  }

  switch (pet.state) {
    case PetStateName.notification:
      final request = pending.where((p) => p.target == fallbackTarget).firstOrNull ?? pending.firstOrNull;
      final target = request?.target ?? fallbackTarget;
      final question = request?.question ?? false;
      final realEventId = request?.realEventId;
      final requestId = !question && (request?.approvable ?? false) ? realEventId : null;
      final detail = request?.detail;
      final line = detail != null && detail.isNotEmpty
          ? detail
          : (question ? l10n.commonWaitingAnswer : l10n.commonWaitingApproval);
      return make(
        LiveKind.waiting,
        target,
        counted(line),
        question ? l10n.liveChipQuestion : l10n.liveChipApproval,
        question ? l10n.liveFocusChipQuestion : l10n.liveFocusChipApproval,
        l10n.livePublicWaiting,
        eventId: realEventId,
        requestId: requestId,
      );
    case PetStateName.attention when !pet.foreground && showDone:
      return make(
        LiveKind.done,
        fallbackTarget,
        l10n.statePetDone,
        l10n.liveChipDone,
        l10n.liveFocusChipDone,
        l10n.livePublicDone,
      );
    case PetStateName.error when !pet.foreground && showFailed:
      return make(
        LiveKind.failed,
        fallbackTarget,
        l10n.statePetFailed,
        l10n.liveChipFailed,
        l10n.liveFocusChipFailed,
        l10n.livePublicFailed,
      );
    case PetStateName.thinking || PetStateName.working || PetStateName.juggling || PetStateName.sweeping:
      return runningAs(pet.state);
    default:
      return runningAs(PetStateName.thinking);
  }
}

void learnLiveTitles(Map<PetTarget, String> titles, List<PetRun> runs, {PetFocus? focus, int max = 32}) {
  for (final r in runs) {
    final title = r.title;
    if (title == null || title.trim().isEmpty) continue;
    final key = PetTarget(r.host, r.root);
    titles.remove(key);
    titles[key] = title;
  }
  final focusedTitle = focus?.title;
  if (focus != null && focusedTitle != null && focusedTitle.trim().isNotEmpty) {
    titles.remove(focus.target);
    titles[focus.target] = focusedTitle;
  }
  while (titles.length > max) {
    titles.remove(titles.keys.first);
  }
}
