import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../forum/forum_auth.dart';
import '../secrets/secure_storage.dart';
import '../share_hosted/hosted_links_state.dart';
import 'android_features.dart';
import 'hosts_state.dart';
import 'read_list_epoch.dart';
import 'settings_state.dart';

final credentialStorageProvider = Provider<AppSecureStorage>(
  (ref) => AppSecureStorage.forPlatform(ref.watch(operatingSystemProvider)),
);

final credentialsUnreadableProvider = FutureProvider.autoDispose<bool>((ref) async {
  if (ref.watch(operatingSystemProvider) != 'ohos') return false;
  try {
    await ref.watch(credentialStorageProvider).read(key: 'credential_recovery_probe');
    return false;
  } catch (e) {
    return credentialsUnreadable(e);
  }
});

final credentialRecoveryProvider = Provider<CredentialRecovery>(CredentialRecovery.new);

class CredentialRecovery {
  const CredentialRecovery(this._ref);

  final Ref _ref;

  Future<void> recover() async {
      _release();
    await _ref.read(credentialStorageProvider).recover(confirmed: true);
    _ref.invalidate(credentialsUnreadableProvider);
    await _ref.read(activeHostProvider.notifier).forget((host) => host.kind == HostKind.relay);
    await _ref.read(settingsProvider.notifier).reloadCredentials();
  }

  void _release() {
    _ref.read(readListCredentialEpochProvider.notifier).advance();
    _ref
      ..invalidate(hostedLinksProvider)
      ..invalidate(relayBackendProvider)
      ..invalidate(forumAuthProvider);
  }
}
