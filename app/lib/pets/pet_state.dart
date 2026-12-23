import 'package:flutter/foundation.dart';

import '../l10n/l10n.dart';
import '../state/hosts_state.dart';

enum PetStateName {
  idle,
  thinking,
  working,
  juggling,
  sweeping,
  notification,
  attention,
  error,
  carrying,
  sleeping,
  waking;

  static PetStateName fromName(String? name) => values.asNameMap()[name] ?? idle;
}

enum PetSize {
  small,
  medium,
  large,
  custom;

  static const presets = [small, medium, large];

  static const customMin = 15.0, customMax = 90.0;

  String get label => switch (this) {
    small => appL10n.stateSizeSmall,
    medium => appL10n.stateSizeStandard,
    large => appL10n.stateSizeLarge,
    custom => appL10n.stateSizeCustom,
  };

  double get bodyHeight => switch (this) {
    small => 22,
    medium || custom => 30,
    large => 40,
  };

  static PetSize fromName(String? name) => values.asNameMap()[name] ?? medium;
}

enum PetBubbleKind {
  done,
  failed,
  approval,
  question;

  String get verb => switch (this) {
    done => appL10n.statePetDone,
    failed => appL10n.statePetFailed,
    approval => appL10n.commonWaitingApproval,
    question => appL10n.commonWaitingAnswer,
  };

  bool get waits => this == approval || this == question;

  Duration get shownFor => switch (this) {
    done => const Duration(seconds: 4),
    failed => const Duration(seconds: 6),
    approval || question => const Duration(seconds: 8),
  };

  int get rank => switch (this) {
    done => 0,
    failed => 1,
    approval || question => 2,
  };
}

@immutable
class PetTarget {
  const PetTarget(this.host, this.sessionId);

  final HostRef host;
  final String sessionId;

  Map<String, Object?> toMap() => {'host': host.encode(), 'sessionId': sessionId};

  @override
  bool operator ==(Object other) => other is PetTarget && other.host == host && other.sessionId == sessionId;

  @override
  int get hashCode => Object.hash(host, sessionId);

  @override
  String toString() => 'PetTarget(${host.kind.name}:${host.id}/$sessionId)';
}

const petTitleMax = 12;

@immutable
class PetAsk {
  const PetAsk({
    required this.eventId,
    required this.text,
    this.token,
    this.approvable = false,
    this.choices = const [],
  });

  final String eventId;
  final int? token;

  final String text;

  final bool approvable;

  final List<String> choices;

  Map<String, Object?> toMap(PetBubbleKind kind) => {
    'eventId': eventId,
    'token': token,
    'kind': kind.name,
    'text': text,
    'approvable': approvable,
    'choices': choices,
  };

  @override
  bool operator ==(Object other) =>
      other is PetAsk &&
      other.eventId == eventId &&
      other.token == token &&
      other.text == text &&
      other.approvable == approvable &&
      listEquals(other.choices, choices);

  @override
  int get hashCode => Object.hash(eventId, token, text, approvable, Object.hashAll(choices));
}

@immutable
class PetBubble {
  const PetBubble({
    required this.id,
    required this.kind,
    required this.target,
    required this.until,
    this.title,
    this.count = 1,
    this.ask,
    this.preview,
  });

  final String id;
  final PetBubbleKind kind;

  final String? title;

  final PetTarget target;

  final int count;

  final DateTime until;

  final PetAsk? ask;

  final String? preview;

  String? get shortTitle {
    final t = title?.trim();
    if (count > 1 || t == null || t.isEmpty) return null;
    final chars = t.runes.toList();
    return chars.length <= petTitleMax ? t : '${String.fromCharCodes(chars.take(petTitleMax))}…';
  }

  String get verb => count > 1
      ? switch (kind) {
          PetBubbleKind.done => appL10n.statePetChatsDone(count),
          PetBubbleKind.failed => appL10n.statePetChatsFailed(count),
          PetBubbleKind.approval => appL10n.statePetChatsApproval(count),
          PetBubbleKind.question => appL10n.statePetChatsQuestion(count),
        }
      : kind.verb;

  String get text => switch (shortTitle) {
    final t? => '$t · $verb',
    null => verb,
  };

  PetBubble copyWith({int? count, DateTime? until}) {
    final merged = (count ?? this.count) > 1;
    return PetBubble(
      id: id,
      kind: kind,
      title: title,
      target: target,
      count: count ?? this.count,
      until: until ?? this.until,
      ask: merged ? null : ask,
      preview: merged ? null : preview,
    );
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'kind': kind.name,
    'text': text,
    'title': ?title,
    'count': count,
    'host': target.host.encode(),
    'sessionId': target.sessionId,
    'untilMs': until.millisecondsSinceEpoch,
    if (count == 1 && preview != null) 'detail': preview,
    if (count == 1 && ask != null) 'ask': ask!.toMap(kind),
  };

  @override
  bool operator ==(Object other) =>
      other is PetBubble &&
      other.id == id &&
      other.kind == kind &&
      other.title == title &&
      other.target == target &&
      other.count == count &&
      other.until == until &&
      other.ask == ask &&
      other.preview == preview;

  @override
  int get hashCode => Object.hash(id, kind, title, target, count, until, ask, preview);

  @override
  String toString() => 'PetBubble(${kind.name} "$text" → $target)';
}

@immutable
class PetHostChoice {
  const PetHostChoice(this.host, this.label, {this.current = false});

  final HostRef host;
  final String label;
  final bool current;

  Map<String, Object?> toMap() => {'ref': host.encode(), 'label': label, 'current': current};

  @override
  bool operator ==(Object other) =>
      other is PetHostChoice && other.host == host && other.label == label && other.current == current;

  @override
  int get hashCode => Object.hash(host, label, current);
}

const noPetId = 'none';

@immutable
class PetState {
  const PetState({
    this.state = PetStateName.idle,
    this.tier = 0,
    this.bubble,
    this.target,
    this.active = false,
    this.foreground = true,
    this.packId = noPetId,
    this.size = PetSize.medium,
    this.bodyHeight = 30,
    this.quiet = false,
    this.reduceMotion = false,
    this.canStop = false,
    this.hosts = const [],
    this.fade = true,
    this.alertSound = true,
    this.alertHaptics = true,
  });

  final PetStateName state;

  final int tier;

  final PetBubble? bubble;

  final PetTarget? target;

  final bool active;

  final bool foreground;

  final String packId;
  final PetSize size;

  final double bodyHeight;

  final bool quiet;
  final bool reduceMotion;

  final bool canStop;

  final List<PetHostChoice> hosts;

  final bool fade;

  final bool alertSound;
  final bool alertHaptics;

  Map<String, Object?> toMap() => {
    'state': state.name,
    'tier': tier,
    if (bubble case final bubble?) 'bubble': bubble.toMap(),
    if (target case final target?) 'target': target.toMap(),
    'active': active,
    'foreground': foreground,
    'packId': packId,
    'size': size.name,
    if (size == PetSize.custom) 'bodyHeight': bodyHeight,
    'quiet': quiet,
    'reduceMotion': reduceMotion,
    'canStop': canStop,
    'hosts': [for (final h in hosts) h.toMap()],
    'fade': fade,
    'alertSound': alertSound,
    'alertHaptics': alertHaptics,
  };

  @override
  bool operator ==(Object other) =>
      other is PetState &&
      other.state == state &&
      other.tier == tier &&
      other.bubble == bubble &&
      other.target == target &&
      other.active == active &&
      other.foreground == foreground &&
      other.packId == packId &&
      other.size == size &&
      other.bodyHeight == bodyHeight &&
      other.quiet == quiet &&
      other.reduceMotion == reduceMotion &&
      other.canStop == canStop &&
      listEquals(other.hosts, hosts) &&
      other.fade == fade &&
      other.alertSound == alertSound &&
      other.alertHaptics == alertHaptics;

  @override
  int get hashCode => Object.hash(
    state,
    tier,
    bubble,
    target,
    active,
    foreground,
    packId,
    size,
    bodyHeight,
    quiet,
    reduceMotion,
    canStop,
    Object.hashAll(hosts),
    fade,
    alertSound,
    alertHaptics,
  );

  @override
  String toString() => 'PetState(${state.name}${tier > 0 ? '/$tier' : ''}${bubble == null ? '' : ' $bubble'})';
}
