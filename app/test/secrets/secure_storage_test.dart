import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dsh_app/forum/forum_auth.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/share_hosted/hosted_links_state.dart';
import 'package:dsh_app/state/provider_keys.dart';
import 'package:dsh_app/state/settings_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('default storage and explicit Flutter injection share the same Android keys', () async {
    final android = SecureSecretStore();
    final injected = SecureSecretStore(const FlutterSecureStorage());
    await android.write('original', 'keystore value');
    expect(await injected.read('original'), 'keystore value');
    await injected.delete('original');
    expect(await android.read('original'), isNull);
  });

  test('the five existing defaults retain Android keys, namespaces and const construction', () async {
    final remote = SecureSecretStore();
    final forum = SecureForumStore();
    const provider = SecureProviderKeyVault();
    const hosted = SecureHostedLinkStore();
    await remote.write('password', 'ssh');
    await forum.write('keypair', '{"private":"rsa"}');
    await provider.write('custom', 'provider');
    await hosted.save([]);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ready = Completer<void>();
    container.listen(settingsProvider, (_, next) {
      if (next.loaded && !ready.isCompleted) ready.complete();
    }, fireImmediately: true);
    await ready.future;
    await container.read(settingsProvider.notifier).setApiKey('  deepseek  ');
    expect(await const FlutterSecureStorage().readAll(), {
      'remote.password': 'ssh', 'forum.keypair': '{"private":"rsa"}',
      'provider_key_custom': 'provider', 'hosted_links': '[]', 'deepseek_api_key': 'deepseek',
    });
    expect(await provider.readAll(), {'custom': 'provider'});
  });
}
