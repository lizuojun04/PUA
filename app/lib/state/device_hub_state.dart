import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'read_list_identity.dart';

final deviceHubProvider = FutureProvider.autoDispose<DeviceHubList?>((ref) async {
  final client = ref.watch(readListLiveConnectionProvider)?.client;
  if (client == null) return null;
  return client.listDevices();
});
