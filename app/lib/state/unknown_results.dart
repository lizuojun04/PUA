import 'dart:io' show Platform;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart';

final durableCallsHostProvider = Provider<bool>((ref) => Platform.isIOS || Platform.operatingSystem == 'ohos');

class UnknownResults {
  const UnknownResults(this.client, this.snapshot);

  final DshClient client;
  final LifecycleSnapshot snapshot;

  bool get pending => snapshot.hasUnknownResult;

  bool get blocked => snapshot.blocked;

  List<String> get toolNames => [for (final call in snapshot.unresolvedCalls) call.identity.name];
}

final unknownResultsProvider = FutureProvider.autoDispose.family<UnknownResults?, String>((ref, sessionId) async {
  if (!ref.watch(durableCallsHostProvider)) return null;
  final connection = ref.watch(activeConnectionProvider).value;
  if (connection == null || !connection.isLocal) return null;
  try {
    return UnknownResults(connection.client, await connection.client.getLifecycleStatus(sessionId));
  } on DshException {
    return null;
  }
});

enum AbandonOutcome { done, changed }

Future<AbandonOutcome> abandonUnknownResults(UnknownResults seen, {required bool Function() isCurrent}) async {
  if (!isCurrent()) return AbandonOutcome.changed;
  final sessionId = seen.snapshot.sessionId;
  final now = await seen.client.getLifecycleStatus(sessionId);
  if (!isCurrent() || now.bootId != seen.snapshot.bootId || !_sameCalls(now, seen.snapshot)) {
    return AbandonOutcome.changed;
  }
  await seen.client.acknowledgeLifecycleUnknown(sessionId, userConfirmed: true);
  return AbandonOutcome.done;
}

bool _sameCalls(LifecycleSnapshot a, LifecycleSnapshot b) {
  final seen = {for (final call in b.unresolvedCalls) call.identity.callSeq};
  final now = {for (final call in a.unresolvedCalls) call.identity.callSeq};
  return seen.length == now.length && seen.containsAll(now);
}
