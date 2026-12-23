library;

import 'endpoint_compat.dart';
import 'errors.dart';
import 'json.dart';
import 'models.dart';
import 'session_api.dart';

enum GoalPhase {
  active,
  paused,
  blocked,
  complete;

  static GoalPhase? fromWire(Object? wire) {
    for (final p in values) {
      if (p.name == wire) return p;
    }
    return null;
  }
}

enum GoalActivation {
  armed,
  disarmed;

  static GoalActivation? fromWire(Object? wire) {
    for (final a in values) {
      if (a.name == wire) return a;
    }
    return null;
  }
}

class GoalRef {
  const GoalRef(this.id, this.revision);

  static GoalRef? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    final revision = asInt(map?['revision']);
    if (id == null || id.isEmpty || revision == null) return null;
    return GoalRef(id, revision);
  }

  final String id;

  final int revision;

  Map<String, Object?> toJson() => {'id': id, 'revision': revision};

  @override
  bool operator ==(Object other) => other is GoalRef && other.id == id && other.revision == revision;

  @override
  int get hashCode => Object.hash(id, revision);

  @override
  String toString() => 'GoalRef($id@$revision)';
}

class GoalBlockReason {
  const GoalBlockReason(this.code, this.message);

  static GoalBlockReason? fromJson(Object? json) {
    final map = asMap(json);
    final message = asString(map?['message']);
    if (map == null || message == null || message.trim().isEmpty) return null;
    return GoalBlockReason(asString(map['code']) ?? '', message);
  }

  final String code;

  final String message;

  @override
  bool operator ==(Object other) => other is GoalBlockReason && other.code == code && other.message == message;

  @override
  int get hashCode => Object.hash(code, message);
}

class GoalSnapshot {
  const GoalSnapshot({
    required this.id,
    required this.revision,
    required this.objective,
    required this.phase,
    required this.maxGoalRounds,
    this.blockedReason,
  });

  static GoalSnapshot? fromJson(Object? json) {
    final map = asMap(json);
    final ref = GoalRef.fromJson(map);
    final objective = asString(map?['objective']);
    final phase = GoalPhase.fromWire(map?['phase']);
    if (map == null || ref == null || objective == null || phase == null) return null;
    return GoalSnapshot(
      id: ref.id,
      revision: ref.revision,
      objective: objective,
      phase: phase,
      maxGoalRounds: asInt(map['maxGoalRounds']) ?? 0,
      blockedReason: phase == GoalPhase.blocked ? GoalBlockReason.fromJson(map['blockedReason']) : null,
    );
  }

  final String id;
  final int revision;

  final String objective;
  final GoalPhase phase;
  final GoalBlockReason? blockedReason;

  final int maxGoalRounds;

  GoalRef get ref => GoalRef(id, revision);

  @override
  bool operator ==(Object other) =>
      other is GoalSnapshot &&
      other.id == id &&
      other.revision == revision &&
      other.objective == objective &&
      other.phase == phase &&
      other.blockedReason == blockedReason &&
      other.maxGoalRounds == maxGoalRounds;

  @override
  int get hashCode => Object.hash(id, revision, objective, phase, blockedReason, maxGoalRounds);
}

class GoalProjection {
  const GoalProjection({required this.goal, this.roundsStarted = 0, this.createdAt, this.updatedAt});

  static GoalProjection? fromJson(Object? json) {
    final map = asMap(json);
    final goal = GoalSnapshot.fromJson(map?['goal']);
    if (map == null || goal == null) return null;
    return GoalProjection(
      goal: goal,
      roundsStarted: asInt(map['roundsStarted']) ?? 0,
      createdAt: asEpochMs(map['createdAt']),
      updatedAt: asEpochMs(map['updatedAt']),
    );
  }

  final GoalSnapshot goal;

  final int roundsStarted;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  GoalProjection copyWith({int? roundsStarted}) => GoalProjection(
    goal: goal,
    roundsStarted: roundsStarted ?? this.roundsStarted,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  @override
  bool operator ==(Object other) =>
      other is GoalProjection &&
      other.goal == goal &&
      other.roundsStarted == roundsStarted &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(goal, roundsStarted, createdAt, updatedAt);
}

class GoalView {
  const GoalView({required this.projection, required this.activation});

  static GoalView? fromJson(Object? json) {
    final map = asMap(json);
    final goal = GoalSnapshot.fromJson(map);
    if (map == null || goal == null) return null;
    return GoalView(
      projection: GoalProjection(
        goal: goal,
        roundsStarted: asInt(map['roundsStarted']) ?? 0,
        createdAt: asEpochMs(map['createdAt']),
        updatedAt: asEpochMs(map['updatedAt']),
      ),
      activation: GoalActivation.fromWire(map['activation']),
    );
  }

  final GoalProjection projection;

  final GoalActivation? activation;

  GoalSnapshot get goal => projection.goal;
  GoalRef get ref => goal.ref;
}

class GoalActivationChange {
  const GoalActivationChange(this.sessionId, {this.ref, this.activation});

  static GoalActivationChange? fromHostEvent(HostEvent event) {
    if (event is! UnknownHostEvent || event.event != 'goal/activation-changed') return null;
    final args = asListOrEmpty(event.raw['args']);
    final payload = asMap(args.isEmpty ? null : args.first);
    final sessionId = asString(payload?['sessionId']);
    if (sessionId == null) return null;
    final goal = asMap(payload?['goal']);
    return GoalActivationChange(
      sessionId,
      ref: GoalRef.fromJson(goal),
      activation: GoalActivation.fromWire(goal?['activation']),
    );
  }

  final String sessionId;
  final GoalRef? ref;
  final GoalActivation? activation;
}

GoalProjection? foldGoalProjection(SessionProjections projections, Iterable<SessionLogEvent> events) {
  final seeded = projections.has('goal');
  var current = seeded ? GoalProjection.fromJson(projections.values['goal']) : null;
  final after = seeded ? projections.asOfSeq : -1;
  for (final event in events) {
    if (event.seq <= after) continue;
    switch (event.type) {
      case 'goal/change':
        final data = event.data;
        if (data['operation'] == 'clear') {
          current = null;
        } else if (GoalSnapshot.fromJson(data['goal']) case final goal?) {
          current = GoalProjection(
            goal: goal,
            roundsStarted: asInt(data['roundsStarted']) ?? 0,
            createdAt: asEpochMs(data['createdAt']),
            updatedAt: asEpochMs(data['updatedAt']),
          );
        }
      case 'user/message':
        final source = asMap(event.data['source']);
        final round = asInt(source?['round']);
        if (current != null &&
            source?['kind'] == 'goal' &&
            source?['goalId'] == current.goal.id &&
            round != null &&
            round > current.roundsStarted) {
          current = current.copyWith(roundsStarted: round);
        }
    }
  }
  return current;
}

extension GoalsApi on DshClient {
  bool get canReadGoal => supportsEndpoint('goals/get');

  bool get canChangeGoal => const ['goals/edit', 'goals/pause', 'goals/resume', 'goals/clear'].every(supportsEndpoint);

  Stream<GoalActivationChange> get goalActivationChanges =>
      hostEvents.map(GoalActivationChange.fromHostEvent).where((e) => e != null).cast<GoalActivationChange>();

  Future<GoalView?> goal(String sessionId) async {
    const endpoint = 'goals/get';
    if (!canReadGoal) return null;
    try {
      return GoalView.fromJson(await rpc.call(endpoint, {'agentId': sessionId}));
    } on Object catch (error) {
      if (isOptionalEndpointAbsent(error, endpoint)) return null;
      rethrow;
    }
  }

  Future<GoalRef> createGoal(String sessionId, String objective, {int? maxGoalRounds}) async {
    final value = asMap(
      await rpc.call('goals/create', {
        'agentId': sessionId,
        'request': {'objective': objective.trim(), 'maxGoalRounds': ?maxGoalRounds},
      }),
    );
    return _ref(GoalRef.fromJson(value?['ref']), 'goals/create');
  }

  Future<GoalView> editGoal(String sessionId, GoalRef ref, {String? objective, int? maxGoalRounds}) async {
    if (objective == null && maxGoalRounds == null) {
      throw ArgumentError('editGoal needs an objective or a round cap');
    }
    return _view(
      await rpc.call('goals/edit', {
        'agentId': sessionId,
        'ref': ref.toJson(),
        'request': {'objective': ?objective?.trim(), 'maxGoalRounds': ?maxGoalRounds},
      }),
      'goals/edit',
    );
  }

  Future<GoalView> pauseGoal(String sessionId, GoalRef ref) async =>
      _view(await rpc.call('goals/pause', {'agentId': sessionId, 'ref': ref.toJson()}), 'goals/pause');

  Future<GoalView> resumeGoal(String sessionId, GoalRef ref) async =>
      _view(await rpc.call('goals/resume', {'agentId': sessionId, 'ref': ref.toJson()}), 'goals/resume');

  Future<GoalView> completeGoal(String sessionId, GoalRef ref) async =>
      _view(await rpc.call('goals/complete', {'agentId': sessionId, 'ref': ref.toJson()}), 'goals/complete');

  Future<GoalRef> clearGoal(String sessionId, GoalRef ref) async =>
      _ref(GoalRef.fromJson(await rpc.call('goals/clear', {'agentId': sessionId, 'ref': ref.toJson()})), 'goals/clear');
}

GoalView _view(Object? value, String endpoint) =>
    GoalView.fromJson(value) ?? (throw DshProtocolException('$endpoint returned no goal'));

GoalRef _ref(GoalRef? ref, String endpoint) => ref ?? (throw DshProtocolException('$endpoint returned no goal ref'));
