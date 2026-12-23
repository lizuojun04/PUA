import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart';
import 'hosts_state.dart';

const _receiptTimeout = Duration(seconds: 10);
const forkSeedBoundary = 'session/end-seed';

bool isOwnPrompt(UserMessageEvent event) =>
    event.seq >= 0 &&
    event.message.role == MessageRole.user &&
    event.isHumanPrompt &&
    !event.message.source.raw.containsKey('principal');

int? firstOwnForkPrompt(Iterable<SessionLogEvent> events) => _forkPromptTail(events).first?.seq;

({bool sawBoundary, int? throughSeq, UserMessageEvent? first}) _forkPromptTail(Iterable<SessionLogEvent> events) {
  var sawBoundary = false;
  var continuous = false;
  var ordered = true;
  int? previous;
  UserMessageEvent? first;
  for (final event in events) {
    if (previous != null && event.seq <= previous) ordered = false;
    if (event.type == forkSeedBoundary) {
      sawBoundary = true;
      continuous = event.seq >= 0;
      first = null;
    } else if (continuous) {
      continuous = event.seq == previous! + 1;
      if (first == null && event is UserMessageEvent && isOwnPrompt(event)) first = event;
    }
    previous = event.seq;
  }
  final covered = continuous && ordered;
  return (sawBoundary: sawBoundary, throughSeq: covered ? previous : null, first: covered ? first : null);
}

Future<int?> waitForForkPrompt(
  ProviderContainer container, {
  required String sessionId,
  required String requestId,
  required DshClient client,
}) async {
  final receipt = Completer<int?>();
  var retired = false;
  void finish(int? seq) {
    if (!receipt.isCompleted) receipt.complete(seq);
  }

  void retire() {
    retired = true;
    finish(null);
  }

  bool owns(AsyncValue<HostConnection?> connection) =>
      !connection.isLoading && !connection.hasError && identical(connection.value?.client, client);

  ProviderSubscription<HostRef>? hostChanges;
  ProviderSubscription<AsyncValue<HostConnection?>>? clientChanges;
  try {
    final host = container.read(activeHostProvider);
    final hosts = hostChanges = container.listen(activeHostProvider, (_, next) {
      if (next != host) retire();
    });
    final connections = clientChanges = container.listen(activeConnectionProvider, (_, next) {
      if (!owns(next)) retire();
    }, fireImmediately: true);
    if (retired) return null;

    var ready = false;
    var sawBoundary = false;
    SessionFollowEpoch? epoch;
    bool currentEpoch() {
      final active = epoch;
      return active == null || (active.isCurrent && identical(active.generation, client.mux.generation));
    }

    void observePrompt(UserMessageEvent prompt) {
      if (prompt.requestId == requestId) {
        finish(prompt.seq);
      } else if (sawBoundary) {
        finish(null);
      }
    }

    final follow = client
        .watch(
          sessionId,
          options: const WatchOptions(
            assistantStream: false,
            includeHostEvents: false,
            includeSyncEvents: true,
            turnWindow: TurnWindow(1, 3),
          ),
        )
        .listen(
          (event) {
            if (receipt.isCompleted) return;
            switch (event) {
              case SessionSyncEvent():
                ready = false;
              case SessionSnapshotEvent(sessionId: final id, :final cursor, :final events, :final followEpoch)
                  when id == sessionId:
                epoch = followEpoch;
                ready = currentEpoch();
                if (!ready) break;
                final tail = _forkPromptTail(events);
                if (tail.sawBoundary || sawBoundary) {
                  sawBoundary = true;
                  if (tail.throughSeq != cursor) {
                    finish(null);
                  } else if (tail.first case final first?) {
                    observePrompt(first);
                  }
                } else {
                  for (final prompt in events.whereType<UserMessageEvent>()) {
                    if (isOwnPrompt(prompt) && prompt.requestId == requestId) {
                      finish(prompt.seq);
                      break;
                    }
                  }
                }
              case final UserMessageEvent prompt when ready && currentEpoch() && isOwnPrompt(prompt):
                observePrompt(prompt);
              case ConnectionStateEvent(:final state)
                  when state == DshConnectionState.idle ||
                      state == DshConnectionState.reconnecting ||
                      state == DshConnectionState.unauthorized ||
                      state == DshConnectionState.closed:
                finish(null);
              default:
                break;
            }
          },
          onError: (Object _, StackTrace _) => finish(null),
          onDone: () => finish(null),
        );
    final deadline = Timer(_receiptTimeout, () => finish(null));
    final seq = await receipt.future.whenComplete(() {
      deadline.cancel();
      return follow.cancel();
    });
    if (seq == null || hosts.closed || connections.closed) return null;
    final stillOwns = container.read(activeHostProvider) == host && owns(container.read(activeConnectionProvider));
    return stillOwns && !retired ? seq : null;
  } on StateError {
    return null;
  } on DshException {
    return null;
  } finally {
    clientChanges?.close();
    hostChanges?.close();
  }
}
