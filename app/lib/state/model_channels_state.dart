// Model channels: an API key entered once on the Host and handed to whichever
// agents can use it. AgentHub owns assignments and credentials.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart';

export 'model_channel_presets.dart';

/// The active Host's channels, the agents they can go to and its gateway;
/// null without a connection that reaches agents, or from a Host that
/// predates channels.
final modelChannelsProvider = FutureProvider.autoDispose<ModelChannels?>((ref) async {
  final connection = ref.watch(activeConnectionProvider.select((connection) => connection.value));
  if (connection == null || !connection.client.canReachAgentBackends) return null;
  final channel = connection.client.openAgentChannel();
  try {
    return await channel.modelChannels();
  } on DshRemoteException catch (error) {
    if (error.code == 'agent-backends/unknown-op') return null;
    rethrow;
  } finally {
    unawaited(channel.dispose());
  }
}, retry: (_, _) => null);

/// What the App does to channels on the active Host. Each call opens its own
/// agent channel; the listing is read again after anything that changes it.
class ModelChannelActions {
  ModelChannelActions(this._ref);

  final Ref _ref;

  Future<T> _ask<T>(Future<T> Function(AgentChannel channel) run, {bool changes = true}) async {
    final connection = _ref.read(activeConnectionProvider).value;
    if (connection == null) throw const DshTransportException('not connected');
    final channel = connection.client.openAgentChannel();
    try {
      return await run(channel);
    } finally {
      unawaited(channel.dispose());
      if (changes) _ref.invalidate(modelChannelsProvider);
    }
  }

  /// Creates a channel (no [id]) or replaces one whole; a null [key] keeps the stored one.
  Future<ModelChannel> save({
    String? id,
    required String name,
    required Map<String, String> endpoints,
    required List<String> models,
    String? key,
    String? piProvider,
    String note = '',
    Map<String, String> modelSlots = const {},
    String authHeader = 'auto',
    Map<String, String> headers = const {},
    Map<String, String> extraEnv = const {},
    String transport = 'gateway',
    List<String> fallbackIds = const [],
  }) => _ask(
    (channel) => channel.saveModelChannel(
      id: id,
      name: name,
      endpoints: endpoints,
      models: models,
      key: key,
      piProvider: piProvider,
      note: note,
      modelSlots: modelSlots,
      authHeader: authHeader,
      headers: headers,
      extraEnv: extraEnv,
      transport: transport,
      fallbackIds: fallbackIds,
    ),
  );

  /// The models the service lists; the Host asks with [key], or with the saved [channelId]'s.
  Future<List<String>> models(
    Map<String, String> endpoints, {
    String? key,
    String? channelId,
    String? authHeader,
    Map<String, String>? headers,
  }) => _ask(
    (channel) =>
        channel.listChannelModels(endpoints, key: key, channelId: channelId, authHeader: authHeader, headers: headers),
    changes: false,
  );

  /// Asks the service whether it answers, and how fast: a saved [channelId],
  /// or the draft's address and key.
  Future<ModelChannelTestResult> test({
    String? channelId,
    String? protocol,
    String? baseUrl,
    String? key,
    String? model,
    String? authHeader,
    Map<String, String>? headers,
  }) => _ask(
    (channel) => channel.testModelChannel(
      channelId: channelId,
      protocol: protocol,
      baseUrl: baseUrl,
      key: key,
      model: model,
      probe: model == null ? 'models' : 'chat',
      authHeader: authHeader,
      headers: headers,
    ),
    changes: false,
  );

  /// Hands [channelId] to [backend] or takes it back; for an agent that holds
  /// several at once (pi).
  Future<ModelChannel> use(String channelId, String backend, {required bool on}) =>
      _ask((channel) => channel.useModelChannel(channelId, backend, on: on));

  /// Switches [backend] to [channelId], or back to its official sign-in when
  /// null. A Host from before the switch takes the current channel back instead.
  Future<ModelChannelUseResult> switchChannel({required String backend, String? channelId, String? current}) =>
      _ask((channel) async {
        try {
          return await channel.switchModelChannel(channelId: channelId, backend: backend);
        } on DshRemoteException catch (error) {
          if (channelId != null || current == null || error.code != 'agent-backends/bad-request') rethrow;
          await channel.useModelChannel(current, backend, on: false);
          return ModelChannelUseResult(state: await channel.modelChannels());
        }
      });

  Future<AgentGatewayStatus> gatewayStatus() => _ask((channel) => channel.gatewayStatus(), changes: false);

  Future<void> remove(ModelChannel channel) => _ask((host) => host.removeModelChannel(channel.id));
}

final modelChannelActionsProvider = Provider<ModelChannelActions>(ModelChannelActions.new);
