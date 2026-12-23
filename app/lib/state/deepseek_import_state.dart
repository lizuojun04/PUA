import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'read_list_identity.dart';

final deepSeekImportLimitsProvider = FutureProvider.autoDispose<DeepSeekImportLimits?>((ref) async {
  final client = ref.watch(readListLiveConnectionProvider)?.client;
  if (client == null) return null;
  try {
    return await client.deepSeekImportLimits();
  } catch (_) {
    return null;
  }
});
