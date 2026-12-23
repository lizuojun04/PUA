import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart' show activeConnectionProvider;

final sessionAutoResumeProvider = StreamProvider.autoDispose<SessionAutoResumeView?>((ref) async* {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (client == null) {
    yield null;
    return;
  }
  if (client.mux.state != DshConnectionState.connected) {
    await client.mux.states.firstWhere((state) => state == DshConnectionState.connected);
  }
  yield* client.watchSessionAutoResume();
});

bool autoResumeWorthShowing(SessionAutoResumeView? view) =>
    view != null && (view.items.isNotEmpty || view.earlierRuns.any((run) => run.items.isNotEmpty));

const autoResumeAwaiting = 'awaiting-decision';
