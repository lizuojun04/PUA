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

extension AgentSessionCatalog on DshClient {
  Stream<AgentCatalogPush> watchAgentSessions(String backend, {String? cwd}) {
    final output = StreamController<AgentCatalogPush>();
    output.onListen = () {
      if (carrier is! DshHttpCarrier) {
        final remote = mux.open(agentBackendsWatchEndpoint, {
          'request': {'catalog': backend, 'cwd': ?cwd},
        });
        final sub = remote.items.listen(
          (data) => output.add(AgentCatalogPush.fromJson(asMapOrEmpty(data))),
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
        if (event is AgentCatalogPush) output.add(event);
        if (event is AgentChannelDown) unawaited(output.close());
      });
      output.onCancel = () async {
        await sub.cancel();
        await channel.dispose();
      };
      unawaited(
        channel
            .request('catalog-watch', {'backend': backend, 'cwd': ?cwd})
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
