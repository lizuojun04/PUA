import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart' show activeConnectionProvider;

final execHostStateProvider = FutureProvider.autoDispose.family<ExecHostState?, String>((ref, sessionId) async {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (client == null) return null;
  return client.execHostState(sessionId);
});

enum ExecHostProblem {
  noFolder,
  unknownHost,
  refused,
  hostKey,
  auth,
  noHost,
  connectionRefused,
  network,
  prepare,
  unavailable,
  other,
}

final _prepareWords = RegExp(r'\b(curl|tar|sha256sum|shasum|download\w*|bootstrap\w*)\b', caseSensitive: false);

ExecHostProblem execHostProblem(Object error) {
  if (error is! DshRemoteException) return ExecHostProblem.other;
  switch (error.code) {
    case 'execHostOption/not-a-directory':
      return ExecHostProblem.noFolder;
    case 'execHostOption/unknown-host':
      return ExecHostProblem.unknownHost;
    case 'execHostOption/refused':
      return ExecHostProblem.refused;
    case 'execHostOption/unavailable':
      break;
    default:
      return ExecHostProblem.other;
  }
  final message = error.message.toLowerCase();
  bool has(String words) => message.contains(words);
  if (has('host key') || has('identification has changed')) return ExecHostProblem.hostKey;
  if (has('permission denied') || has('authentication failed') || has('too many authentication')) {
    return ExecHostProblem.auth;
  }
  if (has('could not resolve hostname') || has('nodename nor servname')) {
    return ExecHostProblem.noHost;
  }
  if (has('connection refused')) return ExecHostProblem.connectionRefused;
  if (has('timed out') || has('no route to host') || has('network is unreachable')) return ExecHostProblem.network;
  if (_prepareWords.hasMatch(message)) return ExecHostProblem.prepare;
  return ExecHostProblem.unavailable;
}
