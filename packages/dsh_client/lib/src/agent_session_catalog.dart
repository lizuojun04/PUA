part of 'agent_backends_api.dart';

final class AgentCatalogPush extends AgentChannelPush {
  const AgentCatalogPush(this.sessions, {this.failed = false});

  final List<AgentSessionSummary>? sessions;
  final bool failed;

  factory AgentCatalogPush.fromJson(JsonMap data) => AgentCatalogPush(
    data['sessions'] is List
        ? asListOrEmpty(data['sessions']).map(AgentSessionSummary.fromJson).toList(growable: false)
        : null,
    failed: data['error'] != null,
  );
}

final class AgentHostUpdate extends AgentChannelPush {
  const AgentHostUpdate(this.data);
  final JsonMap data;
  List<HiveHostView> get devices =>
      asListOrEmpty(data['devices']).map((row) => HiveWatch._viewOf(asMapOrEmpty(row))).toList();
  int get config => asInt(data['config']) ?? 0;
  JsonMap get preferences => asMapOrEmpty(data['preferences']);
  List<AgentLiveSession> get live => asListOrEmpty(data['live']).map(AgentLiveSession.fromJson).toList();
}

extension AgentSessionCatalog on DshClient {
  Stream<AgentCatalogPush> watchAgentSessions(String backend, {String? cwd}) => _watchState(
    'catalog-watch',
    {'backend': backend, 'cwd': ?cwd},
    {'catalog': backend, 'cwd': ?cwd},
    AgentCatalogPush.fromJson,
  );

  Stream<AgentHostUpdate> watchHostState() => _watchState('host-watch', {}, {'hostState': true}, AgentHostUpdate.new);

  Stream<T> _watchState<T extends AgentChannelPush>(
    String op,
    JsonMap args,
    JsonMap remoteArgs,
    T Function(JsonMap) decode,
  ) {
    final output = StreamController<T>();
    output.onListen = () {
      if (carrier is! DshHttpCarrier) {
        final MuxStream remote;
        try {
          remote = mux.open(agentBackendsWatchEndpoint, {'request': remoteArgs});
        } on DshClosedException catch (error) {
          output.addError(error);
          unawaited(output.close());
          return;
        }
        final sub = remote.items.listen(
          (data) => output.add(decode(asMapOrEmpty(data))),
          onError: output.addError,
          onDone: output.close,
        );
        output.onCancel = () async {
          await sub.cancel();
          await remote.cancel();
        };
        return;
      }
      final channel = openAgentChannel();
      final sub = channel.pushes.listen((event) {
        if (event is T) output.add(event);
        if (event is AgentChannelDown) unawaited(output.close());
      });
      output.onCancel = () async {
        await sub.cancel();
        await channel.dispose();
      };
      unawaited(
        channel
            .request(op, args)
            .then<void>(
              (_) {},
              onError: (Object error) {
                if (output.isClosed || !output.hasListener) return;
                output.addError(error);
                unawaited(output.close());
              },
            ),
      );
    };
    return output.stream;
  }
}
