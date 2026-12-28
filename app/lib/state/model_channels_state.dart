import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_backend_state.dart';
import 'host_projection.dart';

export 'model_channel_presets.dart';

final modelChannelsProvider = FutureProvider.autoDispose<ModelChannels?>((ref) async {
  ref.watch(hostConfigProvider);
  final connection = ref.watch(chatConnectionProvider);
  if (connection == null || !connection.client.canReachAgentBackends) return null;
  final channel = connection.client.openAgentChannel();
  try {
    return await channel.modelChannels();
  } finally {
    unawaited(channel.dispose());
  }
}, retry: (_, _) => null);

class ModelChannelActions {
  ModelChannelActions(this._ref);

  final Ref _ref;

  Future<T> _ask<T>(Future<T> Function(AgentChannel channel) run, {bool changes = true}) async {
    final connection = _ref.read(chatConnectionProvider);
    if (connection == null) throw const DshTransportException('not connected');
    final channel = connection.client.openAgentChannel();
    try {
      return await run(channel);
    } finally {
      unawaited(channel.dispose());
      if (changes) _ref.invalidate(modelChannelsProvider);
    }
  }

  Future<ModelChannel> save({
    String? id,
    required String name,
    required Map<String, String> endpoints,
    required List<String> models,
    String? key,
    String? modelProvider,
    String note = '',
    Map<String, String> modelSlots = const {},
    String authHeader = 'auto',
    Map<String, String> headers = const {},
    Map<String, String> extraEnv = const {},
    String transport = 'gateway',
    Map<String, List<String>>? channelEfforts,
    List<String> fallbackIds = const [],
  }) => _ask(
    (channel) => channel.saveModelChannel(
      id: id,
      name: name,
      endpoints: endpoints,
      models: models,
      key: key,
      modelProvider: modelProvider,
      note: note,
      modelSlots: modelSlots,
      authHeader: authHeader,
      headers: headers,
      extraEnv: extraEnv,
      transport: transport,
      channelEfforts: channelEfforts,
      fallbackIds: fallbackIds,
    ),
  );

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

  Future<ModelChannel> use(String channelId, String backend, {required bool on}) =>
      _ask((channel) => channel.useModelChannel(channelId, backend, on: on));

  Future<ModelChannelUseResult> switchChannel({required String backend, String? channelId}) =>
      _ask((channel) => channel.switchModelChannel(channelId: channelId, backend: backend));

  Future<AgentGatewayStatus> gatewayStatus() => _ask((channel) => channel.gatewayStatus(), changes: false);

  Future<void> remove(ModelChannel channel) => _ask((host) => host.removeModelChannel(channel.id));
}

final modelChannelActionsProvider = Provider<ModelChannelActions>(ModelChannelActions.new);
