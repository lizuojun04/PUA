import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'connection_state.dart';
import 'plugins_state.dart';
import 'session_control_stream.dart';
import 'sessions_state.dart';

final hostSessionsProvider = Provider<Map<String, SessionSummary>>((ref) {
  if (ref.watch(activeConnectionProvider).value == null) return const {};
  ref.watch(sessionsProvider);
  final all = ref.read(sessionsProvider.notifier).allSessions;
  return {for (final s in all) s.sessionId: s};
});

enum AgentRunState {
  running,
  completed,
  failed,
  idle;

  String get label => switch (this) {
    running => appL10n.commonRunning,
    completed => appL10n.commonCompleted,
    failed => appL10n.stateAgentError,
    idle => appL10n.stateNotRunning,
  };
}

String subagentModeLabel(SubagentMode mode) => switch (mode) {
  SubagentMode.oneShot => appL10n.stateAgentOneShot,
  SubagentMode.continuable => appL10n.stateAgentContinuable,
  SubagentMode.external => appL10n.stateAgentExternal,
  SubagentMode.unknown => appL10n.stateSubagent,
};

class SubagentNode {
  const SubagentNode({
    required this.id,
    required this.parentId,
    required this.label,
    required this.mode,
    required this.state,
    this.title,
    this.timing,
    this.createdAt,
    this.children = const [],
  });

  final String id;
  final String parentId;

  final String label;
  final SubagentMode mode;
  final AgentRunState state;

  final String? title;
  final SubagentTiming? timing;
  final DateTime? createdAt;
  final List<SubagentNode> children;

  bool get openable => mode != SubagentMode.external;
  bool get running => state == AgentRunState.running;

  SubagentAddress get address => SubagentAddress(parentSessionId: parentId, childSessionId: id, mode: mode);

  Iterable<SubagentNode> get flattened sync* {
    yield this;
    for (final child in children) {
      yield* child.flattened;
    }
  }
}

AgentRunState _stateOf(SessionSummary? summary) {
  if (summary == null) return AgentRunState.idle;
  if (summary.running) return AgentRunState.running;
  return switch (summary.projections.subagentTiming?.lastTurnCompleted) {
    true => AgentRunState.completed,
    false => AgentRunState.failed,
    null => AgentRunState.idle,
  };
}

List<SubagentNode> buildLineage(
  String parentId,
  Map<String, SessionSummary> sessions, {
  int depth = 0,
  Set<String>? seen,
}) {
  if (depth > 8) return const [];
  final childrenByParent = <String, List<SessionSummary>>{};
  for (final session in sessions.values) {
    final parent = session.parentSessionId;
    if (session.isSubagent && parent != null) {
      (childrenByParent[parent] ??= []).add(session);
    }
  }
  return _buildLineage(parentId, sessions, childrenByParent, depth, seen ?? <String>{parentId});
}

List<SubagentNode> _buildLineage(
  String parentId,
  Map<String, SessionSummary> sessions,
  Map<String, List<SessionSummary>> childrenByParent,
  int depth,
  Set<String> visited,
) {
  if (depth > 8) return const [];
  final parent = sessions[parentId];
  final entries = <SubagentCatalogEntry>[...?parent?.projections.subagentCatalog];
  final named = {for (final e in entries) e.id};
  final extra = [
    for (final s in childrenByParent[parentId] ?? const <SessionSummary>[])
      if (!named.contains(s.sessionId)) s,
  ]..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
  for (final s in extra) {
    final identity = s.projections.subagentIdentity;
    entries.add(
      SubagentCatalogEntry(id: s.sessionId, mode: identity?.mode ?? SubagentMode.unknown, label: identity?.label),
    );
  }
  final nodes = <SubagentNode>[];
  for (final entry in entries) {
    if (!visited.add(entry.id)) continue;
    final summary = sessions[entry.id];
    final identity = summary?.projections.subagentIdentity;
    final title = summary?.title?.trim();
    final label = entry.label ?? identity?.label ?? title;
    final mode = entry.mode == SubagentMode.unknown && identity != null ? identity.mode : entry.mode;
    nodes.add(
      SubagentNode(
        id: entry.id,
        parentId: parentId,
        label: label == null || label.isEmpty ? appL10n.stateSubagent : label,
        mode: mode,
        state: mode == SubagentMode.external ? AgentRunState.idle : _stateOf(summary),
        title: title == null || title.isEmpty || title == label ? null : title,
        timing: summary?.projections.subagentTiming,
        createdAt: entry.createdAt,
        children: _buildLineage(entry.id, sessions, childrenByParent, depth + 1, visited),
      ),
    );
  }
  return nodes;
}

final subagentLineageProvider = Provider.autoDispose.family<List<SubagentNode>, String>((ref, parentId) {
  final sessions = ref.watch(hostSessionsProvider);
  return buildLineage(parentId, sessions);
});

class SubagentParent {
  const SubagentParent({required this.address, required this.label, required this.parentTitle});

  final SubagentAddress address;

  final String label;
  final String parentTitle;
}

final subagentParentProvider = Provider.autoDispose.family<SubagentParent?, String>((ref, sessionId) {
  final sessions = ref.watch(hostSessionsProvider);
  final self = sessions[sessionId];
  final parentId = self?.parentSessionId;
  if (self == null || !self.isSubagent || parentId == null) return null;
  final parent = sessions[parentId];
  SubagentCatalogEntry? entry;
  for (final e in parent?.projections.subagentCatalog ?? const []) {
    if (e.id == sessionId) entry = e;
  }
  final identity = self.projections.subagentIdentity;
  final label = entry?.label ?? identity?.label ?? self.title?.trim();
  final parentTitle = parent?.title?.trim();
  return SubagentParent(
    address: SubagentAddress(
      parentSessionId: parentId,
      childSessionId: sessionId,
      mode: entry?.mode ?? identity?.mode ?? SubagentMode.unknown,
    ),
    label: label == null || label.isEmpty ? appL10n.stateSubagent : label,
    parentTitle: parentTitle == null || parentTitle.isEmpty ? appL10n.stateParentChat : parentTitle,
  );
});

class HeaderAgents {
  const HeaderAgents({this.parent, this.children = 0, this.running = 0, this.team, this.leadId});

  final SubagentParent? parent;

  final int children;
  final int running;

  final TeamSnapshot? team;
  final String? leadId;

  bool get isChild => parent != null;
  bool get hasTeam => team != null && leadId != null;
  bool get isEmpty => !isChild && children == 0 && !hasTeam;

  @override
  bool operator ==(Object other) =>
      other is HeaderAgents &&
      other.parent?.address == parent?.address &&
      other.parent?.label == parent?.label &&
      other.parent?.parentTitle == parent?.parentTitle &&
      other.children == children &&
      other.running == running &&
      other.leadId == leadId &&
      (other.team == null) == (team == null);

  @override
  int get hashCode =>
      Object.hash(parent?.address, parent?.label, parent?.parentTitle, children, running, leadId, team == null);
}

final headerAgentsProvider = Provider.autoDispose.family<HeaderAgents, String>((ref, sessionId) {
  final sessions = ref.watch(hostSessionsProvider);
  if (sessions.isEmpty) return const HeaderAgents();
  final parent = ref.watch(subagentParentProvider(sessionId));
  final leadId = parent?.address.parentSessionId ?? sessionId;
  final hint = sessions[leadId]?.projections.agentTeam;
  if (hint != null && hint.enabled != false) {
    final team = _withRoster(ref, leadId, hint);
    final mates = team.teammates;
    return HeaderAgents(
      parent: parent,
      children: mates.length,
      running: mates.where((m) => sessions[m.id]?.running == true).length,
      team: team,
      leadId: leadId,
    );
  }
  final children = ref.watch(subagentLineageProvider(sessionId));
  return HeaderAgents(parent: parent, children: children.length, running: children.where((c) => c.running).length);
});


Future<bool> setTeamMode(DshClient client, String leadId, {required bool enabled}) async {
  final result = await client.setAgentTeamEnabled(leadId, enabled);
  if (result case RpcError(:final error)) throw error;
  return result != null;
}

const agentTeamBundle = '@deepseek-ai/dsh-experimental-agent-team-profile';

final agentTeamBundleProvider = Provider<AsyncValue<PluginBundle?>>((ref) {
  return ref
      .watch(installedPluginsProvider)
      .whenData((bundles) => bundles?.where((b) => b.name == agentTeamBundle).firstOrNull);
});

class TeamController extends Notifier<AsyncValue<TeamSnapshot?>> {
  TeamController(this.leadId);

  final String leadId;

  int _seq = -1;

  int _seedTicket = 0;
  bool _hasControlCut = false;
  bool? _lastBundleEnabled;

  @override
  AsyncValue<TeamSnapshot?> build() {
    _seq = -1;
    _hasControlCut = false;
    final conn = ref.watch(activeConnectionProvider).value;
    final bundleEnabled = ref.watch(agentTeamBundleProvider.select((b) => b.value?.enabled ?? false));
    final bundleChanged = _lastBundleEnabled != null && _lastBundleEnabled != bundleEnabled;
    _lastBundleEnabled = bundleEnabled;
    if (conn == null) return const AsyncData(null);
    final hint = ref.read(hostSessionsProvider)[leadId]?.projections.agentTeam;
    final hub = ref.watch(sessionControlHubProvider(conn.client));
    final cancel = hub.subscribe(leadId, (update) => _onControl(update, hub));
    ref.onDispose(cancel);
    if (bundleChanged || !hub.hasResidentProjection(leadId, 'agentTeam')) {
      unawaited(_seed(hub, retainOnError: hint != null, fresh: bundleChanged));
    }
    return hint == null ? const AsyncLoading() : AsyncData(hint);
  }

  Future<void> _seed(SessionControlHub hub, {required bool retainOnError, bool fresh = false}) async {
    final r = ref;
    final client = hub.client;
    final ticket = ++_seedTicket;
    final readyGeneration = client.mux.lastReadyGenerationNumber;
    try {
      final projections = await hub.projections(leadId, fresh: fresh);
      if (!r.mounted || ticket != _seedTicket || client.mux.lastReadyGenerationNumber != readyGeneration) {
        return;
      }
      if (_seq >= 0 && (projections == null || projections.asOfSeq <= _seq)) return;
      if (projections != null) _seq = projections.asOfSeq;
      state = AsyncData(projections?.agentTeam);
    } catch (error, stack) {
      if (!r.mounted || ticket != _seedTicket || client.mux.lastReadyGenerationNumber != readyGeneration) {
        return;
      }
      if (!retainOnError && _seq < 0) state = AsyncError(error, stack);
    }
  }

  void _onControl(SessionControlUpdate update, SessionControlHub hub) {
    if (!ref.mounted) return;
    switch (update) {
      case SessionControlBaseline(:final projections):
        if (_hasControlCut) ++_seedTicket;
        _hasControlCut = true;
        final mine = projections[leadId];
        if (mine != null && mine.has('agentTeam')) {
          _seq = mine.asOfSeq;
          state = AsyncData(mine.agentTeam);
        } else if (mine == null) {
          _seq = -1;
          if (!hub.hasResidentProjection(leadId, 'agentTeam')) {
            unawaited(_seed(hub, retainOnError: state.hasValue));
          }
        }
      case SessionControlProjection(:final sessionId, :final key, :final value, :final seq)
          when sessionId == leadId && key == 'agentTeam':
        if (seq <= _seq) return;
        _seq = seq;
        state = AsyncData(TeamSnapshot.fromJson(value));
      default:
        break;
    }
  }

  Future<void> refresh() async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client != null) {
      await _seed(ref.read(sessionControlHubProvider(client)), retainOnError: state.hasValue, fresh: true);
    }
  }
}

final teamProvider = NotifierProvider.autoDispose.family<TeamController, AsyncValue<TeamSnapshot?>, String>(
  TeamController.new,
);

TeamSnapshot _withRoster(Ref ref, String leadId, TeamSnapshot board) {
  if (board.enabled != true || board.members.isNotEmpty) return board;
  final members = ref.watch(_catalogMembersProvider(leadId));
  return TeamSnapshot(enabled: board.enabled, members: members, tasks: board.tasks, failure: board.failure);
}

final _catalogMembersProvider = Provider.autoDispose.family<List<TeamMember>, String>((ref, leadId) {
  final lead = ref.watch(hostSessionsProvider.select((sessions) => sessions[leadId]?.projections));
  final seen = {leadId};
  return [
    TeamMember(id: leadId, name: 'lead', lead: true, phase: 'active'),
    for (final entry in lead?.subagentCatalog ?? const <SubagentCatalogEntry>[])
      if (entry.mode == SubagentMode.continuable && seen.add(entry.id))
        TeamMember(id: entry.id, name: entry.name ?? entry.label ?? entry.id, lead: false, phase: 'active'),
  ];
});

final teamPanelProvider = Provider.autoDispose.family<AsyncValue<TeamSnapshot?>, String>((ref, leadId) {
  final board = ref.watch(teamProvider(leadId));
  return board.whenData((team) => team == null ? null : _withRoster(ref, leadId, team));
});

class TeamMemberView {
  const TeamMemberView({required this.member, required this.running, this.model, this.mode = SubagentMode.continuable});

  final TeamMember member;
  final bool running;

  final ModelSelection? model;
  final SubagentMode mode;

  AgentRunState get state => switch (member.phase) {
    'failed' => AgentRunState.failed,
    _ when running || member.phase == 'provisioning' => AgentRunState.running,
    _ => AgentRunState.idle,
  };

  String get stateLabel => switch (member.phase) {
    'provisioning' => appL10n.statePreparing,
    'failed' => appL10n.commonFailed,
    _ => running ? appL10n.commonRunning : appL10n.stateNotRunning,
  };
}

List<TeamMemberView> teamMembers(TeamSnapshot team, Map<String, SessionSummary> sessions) => [
  for (final m in team.members)
    TeamMemberView(
      member: m,
      running: sessions[m.id]?.running ?? false,
      model: sessions[m.id]?.projections.nextModel,
      mode: sessions[m.id]?.projections.subagentIdentity?.mode ?? SubagentMode.continuable,
    ),
];

Future<List<SessionLogEvent>> _recentEvents(DshClient client, String sessionId) async {
  final done = Completer<List<SessionLogEvent>>();
  final sub = client
      .watch(
        sessionId,
        options: const WatchOptions(
          assistantStream: false,
          turnWindow: null,
          maxMessages: 200,
          includeHostEvents: false,
          includeConnectionEvents: false,
        ),
      )
      .listen(
        (event) {
          if (event is SessionSnapshotEvent && !done.isCompleted) {
            done.complete(event.events);
          }
        },
        onError: (Object error) {
          if (!done.isCompleted) done.completeError(error);
        },
        onDone: () {
          if (!done.isCompleted) done.completeError(StateError('Team log closed before its snapshot'));
        },
      );
  try {
    return await done.future.timeout(const Duration(seconds: 20));
  } finally {
    unawaited(sub.cancel());
  }
}

class TeamMessagesSnapshot {
  const TeamMessagesSnapshot({this.messages = const [], this.unreadableMembers = const <String>{}});

  final List<TeamMessage> messages;
  final Set<String> unreadableMembers;
}

final teamMessagesProvider = FutureProvider.autoDispose.family<TeamMessagesSnapshot, String>((ref, leadId) async {
  final conn = ref.watch(activeConnectionProvider).value;
  final members = ref.watch(teamPanelProvider(leadId).select((panel) => panel.value?.members));
  if (conn == null || members == null) return const TeamMessagesSnapshot();
  ref.watch(
    hostSessionsProvider.select(
      (s) => [for (final m in members) '${m.id}:${s[m.id]?.running}:${s[m.id]?.updatedAt}'].join('|'),
    ),
  );
  final client = conn.client;
  final out = <TeamMessage>[];
  final unreadable = <String>{};
  await Future.wait([
    for (final m in members)
      () async {
        if (!m.lead) {
          client.routeSubagent(SubagentAddress(parentSessionId: leadId, childSessionId: m.id));
        }
        try {
          for (final e in await _recentEvents(client, m.id)) {
            final message = TeamMessage.fromEvent(m.id, e);
            if (message != null) out.add(message);
          }
        } catch (_) {
          unreadable.add(m.id);
        }
      }(),
  ]);
  out.sort((a, b) => b.time.compareTo(a.time));
  return TeamMessagesSnapshot(messages: List.unmodifiable(out), unreadableMembers: Set.unmodifiable(unreadable));
});


void selectSubagent(WidgetRef ref, SubagentAddress address) {
  ref.read(activeConnectionProvider).value?.client.routeSubagent(address);
  ref.read(currentSessionProvider.notifier).select(address.childSessionId);
}

void selectConversation(WidgetRef ref, String sessionId) {
  final parent = ref.read(subagentParentProvider(sessionId));
  if (parent != null) {
    selectSubagent(ref, parent.address);
  } else {
    ref.read(currentSessionProvider.notifier).select(sessionId);
  }
}
