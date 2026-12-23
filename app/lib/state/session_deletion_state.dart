import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'artifact_files.dart' show imageSnapshotHost;
import 'chat_state.dart' show chatProvider;
import 'composer_quote.dart';
import 'connection_state.dart';
import 'draft_store.dart';
import 'drawer_view_state.dart';
import 'hosts_state.dart';
import 'image_snapshots.dart';
import 'read_list_cache.dart';
import 'read_list_identity.dart';
import 'sessions_state.dart';

abstract interface class SessionDeletionBackend {
  Future<bool> supported(DshClient client);
  Future<void> delete(DshClient client, String sessionId);
}

class _HostSessionDeletion implements SessionDeletionBackend {
  const _HostSessionDeletion();
  @override
  Future<bool> supported(DshClient client) => client.supportsSessionDeletion();
  @override
  Future<void> delete(DshClient client, String sessionId) => client.deleteSessionPermanently(sessionId);
}

final sessionDeletionBackendProvider = Provider<SessionDeletionBackend>((ref) => const _HostSessionDeletion());

enum SessionDeletionSupport { unknown, supported, unsupported }

final sessionDeletionAvailableProvider = FutureProvider.autoDispose<SessionDeletionSupport>((ref) async {
  final connection = ref.watch(readListLiveConnectionProvider);
  if (connection == null) return SessionDeletionSupport.unknown;
  final ready = connection.client.mux.generations.listen((_) => ref.invalidateSelf());
  ref.onDispose(() => unawaited(ready.cancel()));
  if (connection.client.mux.generation == null) return SessionDeletionSupport.unknown;
  final backend = ref.watch(sessionDeletionBackendProvider);
  final supported = await backend.supported(connection.client);
  return supported ? SessionDeletionSupport.supported : SessionDeletionSupport.unsupported;
});

class SessionDeletionOwner {
  SessionDeletionOwner._(this.container, this.connection, this.host);

  static SessionDeletionOwner? capture(ProviderContainer container) {
    final connection = container.read(readListLiveConnectionProvider);
    if (connection == null) return null;
    final owner = SessionDeletionOwner._(container, connection, container.read(activeHostProvider));
    final host = container.listen(activeHostProvider, (_, next) {
      if (next != owner.host) owner._retired = true;
    });
    final active = container.listen(activeConnectionProvider, (_, next) {
      if (next.isLoading || next.hasError || !identical(next.value, connection)) owner._retired = true;
    });
    owner._close = () {
      host.close();
      active.close();
    };
    return owner;
  }

  final ProviderContainer container;
  final HostConnection connection;
  final HostRef host;
  bool _retired = false;
  bool _closed = false;
  late final void Function() _close;

  bool get current {
    if (_retired || _closed) return false;
    try {
      final active = container.read(activeConnectionProvider);
      return !active.isLoading &&
          !active.hasError &&
          identical(active.value, connection) &&
          container.read(activeHostProvider) == host;
    } on StateError {
      return false;
    }
  }

  bool isCurrent(WidgetRef ref) =>
      current && identical(ProviderScope.containerOf(ref.context, listen: false), container);

  void close() {
    if (_closed) return;
    _closed = true;
    _close();
  }
}

SessionDeletionOwner? captureSessionDeletionOwner(WidgetRef ref) =>
    SessionDeletionOwner.capture(ProviderScope.containerOf(ref.context, listen: false));

class SessionDeletionResult {
  const SessionDeletionResult({this.deleted = const [], this.failures = const {}, this.retired = false});
  final List<String> deleted;

  final Map<String, String> failures;
  final bool retired;
}

class SessionDeletionController extends Notifier<bool> {
  @override
  bool build() => false;

  Future<SessionDeletionResult> delete(List<String> sessionIds, {required SessionDeletionOwner owner}) async {
    final ids = sessionIds.toSet().toList();
    bool owned() => ref.mounted && identical(ref.container, owner.container) && owner.current;
    if (!owned()) return const SessionDeletionResult(retired: true);
    if (state) return SessionDeletionResult(failures: {for (final id in ids) id: 'busy'});
    if (ids.isEmpty) return const SessionDeletionResult();
    final deleted = <String>[];
    final failures = <String, String>{};
    final backend = ref.read(sessionDeletionBackendProvider);
    final client = owner.connection.client;
    final identity = ref.read(readListIdentityProvider);
    final snapshots = ref.read(imageSnapshotsProvider);
    final snapshotHost = imageSnapshotHost(owner.connection);
    state = true;
    try {
      if (!owned()) return const SessionDeletionResult(retired: true);
      for (final id in ids) {
        if (!owned()) break;
        final sessions = ref.read(sessionsProvider.notifier);
        final rejection = sessions.beginDeletion(id);
        if (rejection != null) {
          failures[id] = rejection;
          continue;
        }
        try {
          if (!owned()) break;
          await backend.delete(client, id);
          unawaited(
            snapshots.removeSession(snapshotHost, id).catchError((Object error) {
              debugPrint('Image snapshot cleanup failed: ${error.runtimeType}');
            }),
          );
          if (!owned()) break;
          deleted.add(id);
          ref.read(readListCacheProvider).invalidateKind(ReadListKind.sessions, identity);
          ref.read(draftStoreProvider.notifier).forget(id);
          if (!owned()) break;
          ref.read(composerQuoteProvider.notifier).clear(id);
          if (!owned()) break;
          sessions.confirmDeleted(id);
          if (ref.exists(chatProvider(id))) ref.read(chatProvider(id).notifier).setAutoApprove(false);
          if (!owned()) break;
          if (ref.read(currentSessionProvider) == id) ref.read(currentSessionProvider.notifier).select(null);
          if (!owned()) break;
          await ref.read(drawerViewProvider.notifier).forgetSessions({id}, isCurrent: owned);
        } catch (error) {
          if (!owned()) break;
          if (!deleted.contains(id)) {
            final code = _failureCode(error);
            failures[id] = code;
            if (code == 'connection-lost' || code == 'protocol-error') {
              for (final remaining in ids.skip(ids.indexOf(id) + 1)) {
                failures[remaining] = 'not-attempted';
              }
              break;
            }
          }
        } finally {
          if (owned()) sessions.endDeletion(id);
        }
      }
      return SessionDeletionResult(
        deleted: List.unmodifiable(deleted),
        failures: Map.unmodifiable(failures),
        retired: !owned(),
      );
    } finally {
      if (ref.mounted) state = false;
    }
  }
}

String _failureCode(Object error) => switch (error) {
  DshRemoteException(:final code) =>
    const {'session-active', 'session-related', 'writer-held', 'not-found', 'unavailable', 'busy'}.contains(code)
        ? code
        : 'failed',
  DshProtocolException() => 'protocol-error',
  DshHttpException() ||
  DshTransportException() ||
  DshCarrierLostException() ||
  DshClosedException() => 'connection-lost',
  _ => 'failed',
};

final sessionDeletionProvider = NotifierProvider<SessionDeletionController, bool>(SessionDeletionController.new);
final sessionDeletionBusyProvider = Provider<bool>((ref) => ref.watch(sessionDeletionProvider));
