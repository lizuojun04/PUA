import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/android_features.dart';
import '../state/chat_state.dart';
import '../state/hosts_state.dart';
import '../state/read_list_cache.dart';
import '../state/read_list_identity.dart';
import '../state/sessions_state.dart';
import 'runtime_state.dart';

final localTurnRunningProvider = Provider<bool>((ref) {
  if (!ref.watch(activeHostProvider).isLocal) return false;
  final sessions = ref.watch(sessionsProvider.select((state) => state.value));
  final connection = ref.watch(readListLiveConnectionProvider);
  final identity = ref.watch(readListIdentityProvider);
  final cache = ref.watch(readListCacheProvider);
  final listed =
      sessions != null &&
      connection != null &&
      connection.isLocal &&
      cache.current(sessions, identity, connection.client) &&
      sessions.any((session) => session.running);
  if (listed) return true;
  final open = ref.watch(currentSessionProvider);
  return open != null && ref.watch(chatProvider(open).select((chat) => chat.running));
});

final continuedRunProvider = Provider<void>((ref) {
  if (ref.watch(operatingSystemProvider) != 'ios') return;
  ref.listen(localTurnRunningProvider, (was, now) {
    if (was == now) return;
    unawaited(_tell(ref, now));
  }, fireImmediately: true);
});

Future<void> _tell(Ref ref, bool running) async {
  try {
    await ref.read(runtimeBridgeProvider).setTurnRunning(running);
  } on MissingPluginException catch (_) {} on PlatformException catch (_) {}
}
