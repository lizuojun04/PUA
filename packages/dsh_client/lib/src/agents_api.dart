library;

import 'errors.dart';
import 'json.dart';
import 'models.dart';
import 'session_api.dart';


enum SubagentMode {
  oneShot('one-shot'),

  continuable('continuable'),

  external('external'),

  unknown('unknown');

  const SubagentMode(this.wire);
  final String wire;

  static SubagentMode parse(Object? value) =>
      values.firstWhere((m) => m.wire == value, orElse: () => SubagentMode.unknown);
}

class SubagentCatalogEntry {
  const SubagentCatalogEntry({required this.id, required this.mode, this.label, this.name, this.createdAt});

  static SubagentCatalogEntry? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    final label = asString(map['label'])?.trim();
    final name = asString(map['name'])?.trim();
    return SubagentCatalogEntry(
      id: id,
      mode: SubagentMode.parse(map['mode']),
      label: label == null || label.isEmpty ? null : label,
      name: name == null || name.isEmpty ? null : name,
      createdAt: asEpochMs(map['createdAt']),
    );
  }

  static List<SubagentCatalogEntry> listFrom(Object? json) => [
    for (final row in asListOrEmpty(json)) ?SubagentCatalogEntry.fromJson(row),
  ];

  final String id;
  final SubagentMode mode;

  final String? label;

  final String? name;
  final DateTime? createdAt;
}

class SubagentTiming {
  const SubagentTiming({this.settled = Duration.zero, this.activeSince, this.activeThrough, this.lastTurnCompleted});

  static SubagentTiming? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    final active = asMap(map['active']);
    return SubagentTiming(
      settled: Duration(milliseconds: asInt(map['settledMs']) ?? 0),
      activeSince: asEpochMs(active?['since']),
      activeThrough: asEpochMs(active?['through']),
      lastTurnCompleted: asBool(map['lastTurnCompleted']),
    );
  }

  final Duration settled;

  final DateTime? activeSince;

  final DateTime? activeThrough;

  final bool? lastTurnCompleted;

  Duration get total {
    final since = activeSince;
    final through = activeThrough;
    if (since == null || through == null || through.isBefore(since)) return settled;
    return settled + through.difference(since);
  }
}

class SubagentIdentity {
  const SubagentIdentity(this.mode, this.label);

  static SubagentIdentity? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    final label = asString(map['label'])?.trim();
    return SubagentIdentity(SubagentMode.parse(map['mode']), label == null || label.isEmpty ? null : label);
  }

  final SubagentMode mode;
  final String? label;
}

class SubagentAddress {
  const SubagentAddress({
    required this.parentSessionId,
    required this.childSessionId,
    this.mode = SubagentMode.unknown,
  });

  final String parentSessionId;
  final String childSessionId;
  final SubagentMode mode;

  SubagentAddress withMode(SubagentMode mode) =>
      SubagentAddress(parentSessionId: parentSessionId, childSessionId: childSessionId, mode: mode);

  Map<String, Object?> toJson() => {
    'kind': 'subagent',
    'parentSessionId': parentSessionId,
    'childSessionId': childSessionId,
    'mode': switch (mode) {
      SubagentMode.oneShot || SubagentMode.continuable => mode.wire,
      _ => SubagentMode.unknown.wire,
    },
  };

  @override
  bool operator ==(Object other) =>
      other is SubagentAddress &&
      other.parentSessionId == parentSessionId &&
      other.childSessionId == childSessionId &&
      other.mode == mode;

  @override
  int get hashCode => Object.hash(parentSessionId, childSessionId, mode);
}

final class SubagentReadOnlyException implements Exception {
  const SubagentReadOnlyException(this.message);

  final String message;

  @override
  String toString() => message;
}

extension AgentProjections on SessionProjections {
  List<SubagentCatalogEntry>? get subagentCatalog =>
      has('subagentCatalog') ? SubagentCatalogEntry.listFrom(values['subagentCatalog']) : null;

  SubagentTiming? get subagentTiming => SubagentTiming.fromJson(values['subagentTiming']);

  SubagentIdentity? get subagentIdentity => SubagentIdentity.fromJson(values['subagent']);

  TeamSnapshot? get agentTeam => TeamSnapshot.fromJson(values['agentTeam']);
}


final Expando<Map<String, SubagentAddress>> _routes = Expando('subagentRoutes');

extension SubagentsApi on DshClient {
  Map<String, SubagentAddress> get _table => _routes[this] ??= <String, SubagentAddress>{};

  void routeSubagent(SubagentAddress address) {
    final known = _table[address.childSessionId];
    if (known != null &&
        known.parentSessionId == address.parentSessionId &&
        address.mode == SubagentMode.unknown &&
        known.mode != SubagentMode.unknown) {
      return;
    }
    _table[address.childSessionId] = address;
  }

  SubagentAddress? subagentRoute(String sessionId) => _table[sessionId];

  Map<String, Object?> sessionAddressOf(String sessionId) =>
      _table[sessionId]?.toJson() ?? {'kind': 'session', 'sessionId': sessionId};

  Future<bool> adoptSubagentRoute(String sessionId, Object error) async {
    if (error is! DshRemoteException || error.code != 'session/agent-busy') return false;
    if (_table.containsKey(sessionId)) return false;
    try {
      final sessions = await listSessions();
      for (final s in sessions) {
        if (s.sessionId != sessionId) continue;
        final parent = s.parentSessionId;
        if (!s.isSubagent || parent == null || parent.isEmpty) return false;
        routeSubagent(
          SubagentAddress(
            parentSessionId: parent,
            childSessionId: sessionId,
            mode: s.projections.subagentIdentity?.mode ?? SubagentMode.unknown,
          ),
        );
        return true;
      }
    } on Object {
      return false;
    }
    return false;
  }

  Future<SubagentAddress> resolveSubagentMode(SubagentAddress route) async {
    if (route.mode != SubagentMode.unknown) return route;
    final identity = (await projections(route.childSessionId))?.subagentIdentity;
    if (identity == null || identity.mode == SubagentMode.unknown) return route;
    final resolved = route.withMode(identity.mode);
    routeSubagent(resolved);
    return resolved;
  }

  Future<String> promptSubagent(
    SubagentAddress route,
    String text, {
    List<PromptImage> images = const [],
    String? requestId,
    PromptMode mode = PromptMode.queue,
    String? timeZone,
  }) async {
    final resolved = await resolveSubagentMode(route);
    if (resolved.mode == SubagentMode.oneShot) {
      throw const SubagentReadOnlyException('一次性子代理只能查看记录');
    }
    final id = requestId ?? uuidV4();
    try {
      await rpc.call('subagents/prompt', {
        'request': {
          'requestId': id,
          'parentSessionId': resolved.parentSessionId,
          'childSessionId': resolved.childSessionId,
          'mode': SubagentMode.continuable.wire,
          'delivery': mode.wire,
          'content': [
            if (text.isNotEmpty) {'type': 'text', 'text': text},
            for (final image in images) image.toJson(),
          ],
          'clientTimeZone': ?timeZone,
        },
      });
    } on DshRemoteException catch (e) {
      throw switch (e.code) {
        'subagent/parent-unavailable' => const SubagentReadOnlyException('上级对话不在运行，回到上级对话后再继续'),
        'subagent/not-resumable' => const SubagentReadOnlyException('这个子代理不能继续对话'),
        _ => e,
      };
    }
    return id;
  }

  Future<void> interruptSubagent(SubagentAddress route) async {
    final resolved = await resolveSubagentMode(route);
    if (resolved.mode == SubagentMode.oneShot) return;
    const current = 'subagents/interruptByUser';
    await rpc.call(current, {'childSessionId': resolved.childSessionId});
  }
}


class TeamMember {
  const TeamMember({required this.id, required this.name, required this.lead, required this.phase, this.error});

  static TeamMember? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    return TeamMember(
      id: id,
      name: asString(map['name']) ?? id,
      lead: map['role'] == 'lead',
      phase: asString(map['phase']) ?? 'active',
      error: asString(map['error']),
    );
  }

  final String id;

  final String name;
  final bool lead;

  final String phase;
  final String? error;
}

class TeamTask {
  const TeamTask({
    required this.id,
    required this.subject,
    required this.status,
    this.revision = 0,
    this.description = '',
    this.ownerId,
    this.ownerName,
    this.ready = false,
    this.blockedBy = const [],
    this.writeScopes = const [],
    this.warnings = const [],
  });

  static TeamTask? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    final status = asString(map['status']) ?? 'pending';
    if (status == 'deleted') return null;
    return TeamTask(
      id: id,
      revision: asInt(map['revision']) ?? 0,
      subject: asString(map['subject']) ?? id,
      description: asString(map['description']) ?? '',
      status: status,
      ownerId: asString(map['ownerId']),
      ownerName: asString(map['ownerName']),
      ready: map['ready'] == true,
      blockedBy: asStringList(map['blockedBy']),
      writeScopes: asStringList(map['writeScopes']),
      warnings: asStringList(map['writeScopeWarnings']),
    );
  }

  final String id;
  final int revision;
  final String subject;
  final String description;

  final String status;

  final String? ownerId;
  final String? ownerName;

  final bool ready;
  final List<String> blockedBy;
  final List<String> writeScopes;

  final List<String> warnings;
}

class TeamSnapshot {
  const TeamSnapshot({this.enabled, this.members = const [], this.tasks = const [], this.failure});

  static TeamSnapshot? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    return TeamSnapshot(
      enabled: asBool(map['enabled']),
      members: [for (final m in asListOrEmpty(map['members'])) ?TeamMember.fromJson(m)],
      tasks: [for (final t in asListOrEmpty(map['tasks'])) ?TeamTask.fromJson(t)],
      failure: asString(map['failure']),
    );
  }

  static const empty = TeamSnapshot();

  final bool? enabled;

  final List<TeamMember> members;
  final List<TeamTask> tasks;

  final String? failure;

  List<TeamMember> get teammates => [
    for (final m in members)
      if (!m.lead) m,
  ];

  bool get isEmpty => teammates.isEmpty && tasks.isEmpty;
}

class TeamMessage {
  const TeamMessage({
    required this.recipientId,
    required this.text,
    required this.time,
    required this.seq,
    this.senderId,
    this.senderName,
  });

  final String recipientId;
  final String? senderId;
  final String? senderName;
  final String text;
  final DateTime time;

  final int seq;

  static final _prefix = RegExp(r'^Team message from (.+?):\s*$');

  static TeamMessage? fromEvent(String recipientId, SessionLogEvent event) {
    if (event is! UserMessageEvent) return null;
    final message = event.message;
    final source = message.source;
    if (source.kind != 'agent-message' && source.kind != 'team-message') return null;
    final texts = message.parts.whereType<TextPart>().map((p) => p.text).toList();
    String? name = asString(source.raw['senderName']);
    if (texts.isNotEmpty) {
      final match = _prefix.firstMatch(texts.first.trim());
      if (match != null) {
        name ??= match.group(1);
        texts.removeAt(0);
      } else if (source.kind == 'agent-message' && name == null) {
        return null;
      }
    }
    final body = texts.join('\n').trim();
    if (body.isEmpty) return null;
    return TeamMessage(
      recipientId: recipientId,
      senderId: asString(source.raw['senderSessionId']) ?? asString(source.raw['senderId']),
      senderName: name,
      text: body,
      time: event.time,
      seq: event.seq,
    );
  }
}
