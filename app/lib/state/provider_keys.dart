import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../secrets/secure_storage.dart';
import 'provider_backend.dart';

abstract class ProviderKeyVault {
  static const prefix = 'provider_key_';

  Future<Map<String, String>> readAll();

  Future<void> write(String id, String key);

  Future<void> delete(String id);
}

class SecureProviderKeyVault implements ProviderKeyVault {
  const SecureProviderKeyVault([this._injected]);

  final FlutterSecureStorage? _injected;
  AppSecureStorage get _storage => AppSecureStorage(_injected);

  bool get sharesAppSecureStorage => _injected == null;

  static Map<String, String> extractProviderKeys(Map<String, String> all) => {
    for (final entry in all.entries)
      if (entry.key.startsWith(ProviderKeyVault.prefix) && entry.value.isNotEmpty)
        entry.key.substring(ProviderKeyVault.prefix.length): entry.value,
  };

  @override
  Future<Map<String, String>> readAll() async => extractProviderKeys(await _storage.readAll());

  @override
  Future<void> write(String id, String key) => _storage.write(key: '${ProviderKeyVault.prefix}$id', value: key);

  @override
  Future<void> delete(String id) => _storage.delete(key: '${ProviderKeyVault.prefix}$id');
}

final providerKeyVaultProvider = Provider<ProviderKeyVault>((ref) => const SecureProviderKeyVault());

Future<List<String>> healProviderKeys(ProviderBackend backend, ProviderKeyVault vault) async {
  final keys = await vault.readAll();
  if (keys.isEmpty) return const [];
  final settings = await backend.read();
  if (settings == null) return const [];
  final wanted = <String, String>{};
  for (final MapEntry(key: id, value: key) in keys.entries) {
    final ref = settings.byRoute(id)?.apiKeyEnv;
    if (ref != null && ref.isNotEmpty) wanted[ref] = key;
  }
  if (wanted.isEmpty) return const [];
  final status = await backend.credentials(wanted.keys.toList());
  final written = <String>[];
  for (final MapEntry(key: ref, value: key) in wanted.entries) {
    final s = status[ref];
    if (s != null && (s.configured || !s.writable)) continue;
    await backend.storeKey(ref, key);
    written.add(ref);
  }
  return written;
}
