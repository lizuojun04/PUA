import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_backend_state.dart';

final hostProjectionProvider = Provider<AsyncValue<AgentHostUpdate>>((ref) {
  final client = ref.watch(chatConnectionProvider)?.client;
  if (client == null || !client.canReachAgentBackends) return const AsyncLoading();
  return ref.watch(clientProjectionProvider(client));
});

final clientProjectionProvider = StreamProvider.autoDispose.family<AgentHostUpdate, DshClient>((ref, client) {
  final output = StreamController<AgentHostUpdate>();
  StreamSubscription<AgentHostUpdate>? sub;
  Timer? retry;
  void listen() {
    void reconnect() {
      if (!ref.mounted) return;
      retry = Timer(const Duration(seconds: 2), listen);
    }

    sub = client.watchHostState().listen(
      output.add,
      onError: (Object e) {
        if (e is DshClosedException) return;
        reconnect();
      },
      cancelOnError: true,
      onDone: reconnect,
    );
  }

  ref.onDispose(() {
    retry?.cancel();
    unawaited(sub?.cancel());
    unawaited(output.close());
  });
  listen();
  return output.stream;
});

final hostConfigProvider = Provider(
  (ref) => ref.watch(hostProjectionProvider.select((v) => (v.value?.data['boot'], v.value?.config))),
);

final hostPreferencesProvider = Provider<Map<String, dynamic>?>((ref) {
  final text = ref.watch(
    hostProjectionProvider.select((v) => v.value == null ? null : jsonEncode(v.value!.preferences)),
  );
  return text == null ? null : jsonDecode(text) as Map<String, dynamic>;
});

Future<Map<String, dynamic>> changeHostPreferences(Ref ref, Map<String, Object?> changes) =>
    ref.read(hostPreferencesWriterProvider)(changes);

final hostPreferencesWriterProvider = Provider(
  (ref) => (Map<String, Object?> changes) async {
    final client = ref.read(chatConnectionProvider)?.client;
    if (client == null) throw const DshTransportException('Host offline');
    final channel = client.openAgentChannel();
    try {
      return (await channel.request('preferences', {'changes': changes}) as Map).cast<String, dynamic>();
    } finally {
      await channel.dispose();
    }
  },
);
