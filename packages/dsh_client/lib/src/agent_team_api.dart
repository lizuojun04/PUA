library;

import 'agents_api.dart';
import 'endpoint_compat.dart';
import 'errors.dart';
import 'rpc.dart';
import 'session_api.dart';

final class AgentTeamBoard {
  const AgentTeamBoard({
    required this.rootSessionId,
    required this.asOfSeq,
    required this.team,
    this.isBaseline = false,
  });

  final String rootSessionId;
  final int asOfSeq;

  final TeamSnapshot? team;

  final bool isBaseline;

  static AgentTeamBoard? fromControl(String rootSessionId, SessionControlUpdate update) => switch (update) {
    SessionControlBaseline(:final projections) => AgentTeamBoard(
      rootSessionId: rootSessionId,
      asOfSeq: projections[rootSessionId]?.asOfSeq ?? -1,
      team: projections[rootSessionId]?.agentTeam,
      isBaseline: true,
    ),
    SessionControlProjection(:final sessionId, key: 'agentTeam', :final value, :final seq)
        when sessionId == rootSessionId =>
      AgentTeamBoard(rootSessionId: rootSessionId, asOfSeq: seq, team: TeamSnapshot.fromJson(value)),
    _ => null,
  };
}

extension AgentTeamApi on DshClient {
  Future<RpcResult?> setAgentTeamEnabled(String rootSessionId, bool enabled) async {
    const endpoint = 'agentTeams/setEnabled';
    try {
      final result = await rpc.callResult(endpoint, {'agentId': rootSessionId, 'enabled': enabled});
      if (result is RpcError &&
          (isRemoteEndpointAbsent(result.error, endpoint) ||
              (carrier.kind == 'remote-relay' && result.error.code == 'METHOD_NOT_ALLOWED'))) {
        return null;
      }
      return result;
    } on DshHttpException catch (error) {
      if (isRemoteEndpointAbsent(error, endpoint)) return null;
      rethrow;
    }
  }

  Future<AgentTeamBoard?> readAgentTeam(String rootSessionId) async {
    if (!supportsEndpoint('session/projections')) return null;
    final value = await projections(rootSessionId);
    final team = value?.agentTeam;
    if (value == null || team == null) return null;
    return AgentTeamBoard(rootSessionId: rootSessionId, asOfSeq: value.asOfSeq, team: team, isBaseline: true);
  }

  Stream<AgentTeamBoard> watchAgentTeam(String rootSessionId) {
    if (!supportsEndpoint('session/control')) {
      return Stream.value(AgentTeamBoard(rootSessionId: rootSessionId, asOfSeq: -1, team: null, isBaseline: true));
    }
    return watchSessionControl().expand((update) {
      final board = AgentTeamBoard.fromControl(rootSessionId, update);
      return board == null ? const <AgentTeamBoard>[] : [board];
    });
  }
}
