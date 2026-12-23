import 'package:dsh_client/dsh_client.dart';

Future<bool> answerNativeRequest({
  required DshClient client,
  required MuxGeneration generation,
  required String eventId,
  required Map<String, Object?> outcome,
  required bool Function() current,
}) async {
  if (!identical(client.mux.generation, generation) || !current()) return false;
  await client.rpc.call(r'$events/result', {'clientId': generation.clientId, 'eventId': eventId, 'outcome': outcome});
  if (identical(client.mux.generation, generation) && current()) {
    client.mux.resolvePendingRequest(eventId);
  }
  return true;
}
