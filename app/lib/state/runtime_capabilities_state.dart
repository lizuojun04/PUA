import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart';

final runtimeCapabilitiesProvider = FutureProvider.autoDispose<RuntimeCapabilities?>((ref) async {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (client == null || !client.canReadRuntimeCapabilities) return null;
  try {
    return await client.readRuntimeCapabilities();
  } on Object {
    return null;
  }
});

final marketInstallRefusedProvider = Provider.autoDispose<bool>(
  (ref) => ref.watch(runtimeCapabilitiesProvider).value?.plugins.marketInstall == RuntimeSupport.unsupported,
);
