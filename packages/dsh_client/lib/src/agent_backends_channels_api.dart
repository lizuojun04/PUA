part of 'agent_backends_api.dart';

extension AgentChannelModelChannelsApi on AgentChannel {
  Future<ModelChannels> modelChannels() async => ModelChannels.fromJson(await request('channels', {}));

  Future<ModelChannel> saveModelChannel({
    String? id,
    required String name,
    required Map<String, String> endpoints,
    List<String> models = const [],
    String? key,
    String? modelProvider,
    String? note,
    Map<String, String>? modelSlots,
    String? authHeader,
    Map<String, String>? headers,
    Map<String, String>? extraEnv,
    String? transport,
    Map<String, List<String>>? channelEfforts,
    List<String>? fallbackIds,
  }) async => ModelChannel.fromJson(
    asMapOrEmpty(
      await request('channel-save', {
        'channelId': ?id,
        'name': name,
        'endpoints': endpoints,
        'models': models,
        'key': ?key,
        'modelProvider': ?modelProvider,
        'note': ?note,
        'modelSlots': ?modelSlots,
        'authHeader': ?authHeader,
        'headers': ?headers,
        'extraEnv': ?extraEnv,
        'transport': ?transport,
        'channelEfforts': ?channelEfforts,
        'fallbackIds': ?fallbackIds,
      }, timeout: const Duration(minutes: 2)),
    )['channel'],
  );

  Future<ModelChannel> useModelChannel(String id, String backend, {required bool on}) async {
    final reply = asMapOrEmpty(
      await request('channel-use', {
        'channelId': id,
        'backend': backend,
        'on': on,
      }, timeout: const Duration(minutes: 2)),
    );
    if (asMap(reply['channel']) case final channel?) {
      return ModelChannel.fromJson(channel);
    }
    return ModelChannels.fromJson(reply).channels.where((each) => each.id == id).firstOrNull ??
        ModelChannel.fromJson(reply['channel']);
  }

  Future<ModelChannelUseResult> switchModelChannel({
    String? channelId,
    required String backend,
    bool restartLive = false,
  }) async => ModelChannelUseResult.fromJson(
    await request('channel-use', {
      'channelId': channelId,
      'backend': backend,
      'on': channelId != null,
      'restartLive': restartLive,
    }, timeout: const Duration(minutes: 2)),
  );

  Future<void> removeModelChannel(String id) =>
      request('channel-remove', {'channelId': id}, timeout: const Duration(minutes: 2));

  Future<List<String>> listChannelModels(
    Map<String, String> endpoints, {
    String? key,
    String? channelId,
    String? authHeader,
    Map<String, String>? headers,
  }) async {
    final resolvedId = channelId;
    final omitEndpoints = resolvedId != null && resolvedId.isNotEmpty && endpoints.isEmpty;
    return [
      ...?asList(
        asMapOrEmpty(
          await request('channel-models', {
            'channelId': ?resolvedId,
            if (!omitEndpoints) 'endpoints': endpoints,
            'key': ?key,
            'authHeader': ?authHeader,
            'headers': ?headers,
          }, timeout: const Duration(seconds: 40)),
        )['models'],
      )?.whereType<String>(),
    ];
  }

  Future<ModelChannel> noteModelChannelRoute(String id, String? route) async =>
      ModelChannel.fromJson(asMapOrEmpty(await request('channel-route', {'channelId': id, 'route': route}))['channel']);

  Future<ModelChannelTestResult> testModelChannel({
    String? channelId,
    String? protocol,
    String? baseUrl,
    String? key,
    String? model,
    String? authHeader,
    Map<String, String>? headers,
    String probe = 'auto',
  }) async => ModelChannelTestResult.fromJson(
    await request('channel-test', {
      'channelId': ?channelId,
      'protocol': ?protocol,
      'baseUrl': ?baseUrl,
      'key': ?key,
      'model': ?model,
      'authHeader': ?authHeader,
      'headers': ?headers,
      'probe': probe,
    }, timeout: const Duration(seconds: 40)),
  );

  Future<AgentGatewayStatus> gatewayStatus() async => AgentGatewayStatus.fromJson(await request('gateway-status', {}));
}
