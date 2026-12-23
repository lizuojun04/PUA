import 'dart:async';
import 'dart:math';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../phone/operator/phone_operator_credentials.dart';
import 'read_list_cache.dart';
import 'read_list_identity.dart';
import 'read_list_epoch.dart';
import 'engine_error_text.dart';
import 'models_state.dart';
import 'provider_backend.dart';
import 'settings_state.dart';

export 'package:dsh_client/dsh_client.dart'
    show
        CredentialStatus,
        DiscoveredModel,
        ProviderApi,
        ProviderModelSpec,
        ProviderProfile,
        deriveProviderKeyRef,
        piAiDefaultContextWindow,
        piAiDefaultMaxTokens,
        piAiThinkingLevels;

export 'format_units.dart' show formatTokens;
export 'provider_backend.dart';


bool isSubscriptionRoute(ProviderProfile profile) =>
    Subscription.fromWire(profile.route) != null && (profile.apiKeyEnv == null || profile.apiKeyEnv!.isEmpty);

String protocolLabel(ProviderApi api) => switch (api) {
  ProviderApi.openaiCompletions => appL10n.stateProviderOpenAi,
  ProviderApi.anthropicMessages => appL10n.stateProviderAnthropic,
  ProviderApi.openaiResponses => 'Responses',
};

class CustomProvider {
  const CustomProvider({
    required this.id,
    required this.displayName,
    this.api,
    this.baseUrl = '',
    this.models = const [],
    this.headers = const {},
    this.apiKeyEnv,
    this.editable = true,
    this.removable = true,
    this.defaults = const ModelDefaults(),
  });

  factory CustomProvider.fromProfile(ProviderProfile profile, {bool removable = true}) => CustomProvider(
    id: profile.route,
    displayName: profile.label,
    api: profile.protocol,
    baseUrl: profile.baseUrl ?? '',
    models: profile.models,
    headers: profile.headers,
    apiKeyEnv: profile.apiKeyEnv,
    editable: profile.handDeclared,
    removable: removable,
    defaults: ModelDefaults.of(profile),
  );

  final String id;
  final String displayName;
  final ProviderApi? api;
  final String baseUrl;
  final List<ProviderModelSpec> models;

  final Map<String, String> headers;

  final String? apiKeyEnv;

  final bool editable;

  final bool removable;

  final ModelDefaults defaults;

  String get keyRef => apiKeyEnv ?? deriveProviderKeyRef(id);

  String get host => Uri.tryParse(baseUrl)?.host ?? baseUrl;
}

class ModelDefaults {
  const ModelDefaults({
    this.contextWindow = piAiDefaultContextWindow,
    this.maxTokens = piAiDefaultMaxTokens,
    this.input = const ['text'],
  });

  factory ModelDefaults.of(ProviderProfile profile) => ModelDefaults(
    contextWindow: profile.defaultContextWindow ?? piAiDefaultContextWindow,
    maxTokens: profile.defaultMaxTokens ?? piAiDefaultMaxTokens,
    input: (profile.defaultInput?.isNotEmpty ?? false) ? profile.defaultInput! : const ['text'],
  );

  final int contextWindow;
  final int maxTokens;
  final List<String> input;
}

enum ProviderHealth {
  ready,

  missingKey,

  misconfigured,

  inactive,
}

class ProvidersSnapshot {
  const ProvidersSnapshot({
    required this.supported,
    this.writable = true,
    this.revision = 0,
    this.providers = const [],
    this.credentials = const {},
    this.registered,
    this.diagnostics = const {},
    this.local = true,
    this._hostLabel,
  });

  final bool supported;

  final bool writable;

  final int revision;
  final List<CustomProvider> providers;

  final Map<String, CredentialStatus> credentials;

  final Set<String>? registered;

  final Map<String, String> diagnostics;
  final bool local;
  final String? _hostLabel;
  String get hostLabel => _hostLabel ?? appL10n.commonThisPhone;

  CustomProvider? byId(String id) {
    for (final p in providers) {
      if (p.id == id) return p;
    }
    return null;
  }

  Set<String> get takenIds => {for (final p in providers) p.id};

  ProviderHealth healthOf(CustomProvider p) {
    if (diagnostics[p.id] != null) return ProviderHealth.misconfigured;
    final ref = p.apiKeyEnv;
    if (ref != null && credentials[ref]?.configured != true) return ProviderHealth.missingKey;
    final registered = this.registered;
    if (registered != null && !registered.contains(p.id)) return ProviderHealth.inactive;
    return ProviderHealth.ready;
  }

  bool keyStored(CustomProvider p) => p.apiKeyEnv != null && credentials[p.apiKeyEnv]?.configured == true;
}

class ProviderDraft {
  const ProviderDraft({
    required this.name,
    required this.api,
    required this.baseUrl,
    this.apiKey = '',
    this.models = const [],
    this.headers,
  });

  final String name;
  final ProviderApi api;

  final String baseUrl;

  final String apiKey;
  final List<ProviderModelSpec> models;

  final Map<String, String>? headers;

  String get effectiveName {
    final trimmed = name.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return Uri.tryParse(baseUrl)?.host ?? baseUrl;
  }
}


bool isReservedProviderHeader(String name) => name.toLowerCase() == 'user-agent';

String? providerHeadersError(Iterable<MapEntry<String, String>> rows) {
  final names = <String>{};
  for (final row in rows) {
    final name = row.key.trim();
    if (name.isEmpty && row.value.isEmpty) continue;
    if (!RegExp(r"^[!#$%&'*+.^_`|~0-9A-Za-z-]+$").hasMatch(name)) {
      return appL10n.engineProviderHeaderInvalidName;
    }
    if (isReservedProviderHeader(name)) return appL10n.engineProviderHeaderReserved;
    if (!names.add(name.toLowerCase())) return appL10n.engineProviderHeaderDuplicate;
    if (row.value.codeUnits.any((unit) => unit != 9 && (unit < 32 || unit == 127 || unit > 255))) {
      return appL10n.engineProviderHeaderInvalidValue;
    }
  }
  return null;
}

String normalizeBaseUrl(String raw, ProviderApi api) {
  final url = raw.trim().replaceFirst(RegExp(r'/+$'), '');
  final uri = Uri.parse(url);
  final pattern = switch (api) {
    ProviderApi.openaiCompletions => r'/chat/completions$',
    ProviderApi.openaiResponses => r'/responses$',
    ProviderApi.anthropicMessages => r'/(?:v1/)?messages$',
  };
  final endpoint = RegExp(pattern, caseSensitive: false).firstMatch(uri.path)?.group(0);
  if (endpoint != null && url.toLowerCase().endsWith(endpoint.toLowerCase())) {
    return url.substring(0, url.length - endpoint.length);
  }
  if (api == ProviderApi.anthropicMessages && uri.path.endsWith('/v1') && url.endsWith('/v1')) {
    return url.substring(0, url.length - 3);
  }
  return url;
}

String? baseUrlError(String raw) {
  final url = raw.trim();
  if (url.isEmpty) return appL10n.stateProviderUrlRequired;
  final uri = Uri.tryParse(url);
  if (uri == null ||
      url.contains(RegExp(r'\s')) ||
      !(uri.isScheme('http') || uri.isScheme('https')) ||
      uri.host.isEmpty) {
    return appL10n.stateProviderUrlInvalid;
  }
  if (uri.hasQuery || uri.hasFragment) return appL10n.stateProviderUrlSuffix;
  return null;
}

String normalizeProviderKey(String raw) => raw.replaceAll(RegExp(r'\s'), '');

String? providerKeyError(String key, {required bool required}) {
  if (key.isEmpty) return required ? appL10n.stateProviderKeyRequired : null;
  if (RegExp(r'^[A-Z][A-Z0-9_]*=[^=]').hasMatch(key)) return appL10n.stateProviderKeyOnly;
  final first = key[0];
  if ((first == '"' || first == "'" || first == '`') && key.length > 1 && key.endsWith(first)) {
    return appL10n.stateProviderKeyQuotes;
  }
  if (!RegExp(r'^[\x21-\x7E]+$').hasMatch(key)) return appL10n.stateProviderKeyInvalid;
  return null;
}

String? modelIdError(String raw, Iterable<String> taken) {
  final id = raw.trim();
  if (id.isEmpty) return appL10n.stateProviderModelRequired;
  if (id.contains(RegExp(r'\s'))) return appL10n.stateProviderModelSpaces;
  if (taken.contains(id)) return appL10n.stateProviderAlreadyAdded;
  return null;
}

String providerSlug(String text, {int max = 24}) {
  final words = RegExp(r'[a-z0-9]+').allMatches(text.toLowerCase()).map((m) => m.group(0)!);
  var slug = words.join('-');
  if (slug.length > max) slug = slug.substring(0, max).replaceFirst(RegExp(r'-+$'), '');
  return slug;
}

String newProviderId({required String name, required String baseUrl, required Set<String> taken, Random? random}) {
  var slug = providerSlug(name);
  if (slug.isEmpty) {
    final host = Uri.tryParse(baseUrl)?.host ?? '';
    final labels = host.split('.').where((l) => l.isNotEmpty).toList();
    if (labels.length > 1 && !RegExp(r'^\d+$').hasMatch(labels.last)) labels.removeLast();
    if (labels.length > 1 && (labels.first == 'api' || labels.first == 'www')) labels.removeAt(0);
    slug = providerSlug(labels.join('-'));
  }
  if (slug.isEmpty) {
    final rng = random ?? Random.secure();
    const letters = 'abcdefghijkmnpqrstuvwxyz23456789';
    slug = List.generate(4, (_) => letters[rng.nextInt(letters.length)]).join();
  }
  final base = 'custom-$slug';
  var id = base;
  for (var n = 2; taken.contains(id); n++) {
    id = '$base-$n';
  }
  return id;
}

int? parseTokenCount(String raw) {
  final text = raw.replaceAll(RegExp(r'[\s,_]'), '');
  final match = RegExp(r'^(\d+(?:\.\d+)?)([kKmM])?$').firstMatch(text);
  if (match == null) return null;
  final scale = switch (match.group(2)?.toLowerCase()) {
    'k' => 1000,
    'm' => 1000000,
    _ => 1,
  };
  final scaled = double.parse(match.group(1)!) * scale;
  final rounded = scaled.round();
  if ((scaled - rounded).abs() > 1e-6 || rounded <= 0) return null;
  return rounded;
}

String? tokenCountError(String raw) {
  if (raw.trim().isEmpty) return null;
  return parseTokenCount(raw) == null ? appL10n.stateProviderTokenCountInvalid : null;
}


class ProviderFailure implements Exception {
  const ProviderFailure(this.message, {this.savedId});

  final String message;

  final String? savedId;

  @override
  String toString() => message;
}

String describeProviderError(Object error) {
  if (error is ProviderFailure) return error.message;
  if (error is DshRemoteException) {
    final message = error.message;
    final code = error.code;
    if (code == 'settings/conflict') return appL10n.stateProviderConflict;
    if (code == 'credential/rejected') return appL10n.stateCredentialFromEnvironment;
    if (code == 'gateway/method-not-found' || code == 'gateway/not-found') {
      return appL10n.stateProviderUnsupported;
    }
    if (error.isGatewayError) {
      final reason = engineErrorReason(error);
      if (reason != null) return reason;
    }
    final status = RegExp(r'answered (\d{3})').firstMatch(message)?.group(1);
    if (status != null) {
      return switch (int.parse(status)) {
        401 || 403 => appL10n.stateProviderKeyRejected,
        404 => appL10n.stateProviderModelsMissing,
        429 => appL10n.stateProviderRateLimited,
        >= 500 => appL10n.stateProviderServiceUnavailable(int.parse(status)),
        _ => appL10n.stateProviderServiceStatus(int.parse(status)),
      };
    }
    if (message.contains('answered with more than')) return appL10n.stateProviderResponseTooLarge;
    if (message.contains('could not reach')) return appL10n.stateProviderUnreachable;
    if (message.contains('did not answer with JSON') || message.contains('neither a "data" array')) {
      return appL10n.stateProviderModelsUnreadable;
    }
    if (message.contains('has no model listing')) return appL10n.stateProviderManualModels;
    if (message.contains('API key is blank') || message.contains('no HTTP header can carry')) {
      return appL10n.stateProviderKeyInvalid;
    }
    if (message.contains('aborted')) return appL10n.commonCancelled;
    if (message.contains('llm-pi-ai:')) return appL10n.stateProviderConfigRejected;
    return appL10n.commonFailedTryAgain;
  }
  if (engineUnreachable(error)) return appL10n.commonEngineUnreachable;
  if (error is DshHttpException) return appL10n.stateEngineHttpRejected(error.statusCode);
  return appL10n.commonFailedTryAgain;
}


final providerBackendProvider = Provider<ProviderBackend?>((ref) {
  final conn = ref.watch(readListLiveConnectionProvider);
  if (conn == null) return null;
  return ClientProviderBackend(conn.client, isLocal: conn.isLocal, hostLabel: conn.label);
});

final customProvidersProvider = FutureProvider.autoDispose<ProvidersSnapshot?>((ref) async {
  final backend = ref.watch(providerBackendProvider);
  if (backend == null) return null;
  final identity = ref.watch(readListIdentityProvider);
  final cache = ref.read(readListCacheProvider);
  ProvidersSnapshot finish(ProvidersSnapshot value) {
    if (ref.mounted) {
      cache.stamp(value, identity, backend is ClientProviderBackend ? backend.client : backend);
      cache.put(readListKey(identity, ReadListKind.providers), value, () => CachedProviders(value));
    }
    return value;
  }

  final sub = backend.changes.listen((_) => ref.invalidateSelf());
  ref.onDispose(() => unawaited(sub.cancel()));

  final settings = await backend.read();
  if (settings == null) {
    return finish(ProvidersSnapshot(supported: false, local: backend.isLocal, hostLabel: backend.hostLabel));
  }
  final refs = {
    for (final p in settings.profiles)
      if (p.apiKeyEnv case final ref? when ref.isNotEmpty) ref,
  }.toList();
  final (credentials, registered, diagnostics) = await (
    refs.isEmpty
        ? Future.value(const <String, CredentialStatus>{})
        : backend.credentials(refs).catchError((Object _) => const <String, CredentialStatus>{}),
    backend.registeredRoutes().then<Set<String>?>((r) => r).catchError((Object _) => null),
    backend.diagnostics().catchError((Object _) => const <String, String>{}),
  ).wait;
  return finish(
    ProvidersSnapshot(
      supported: true,
      writable: settings.writable,
      revision: settings.revision,
      providers: [
        for (final p in settings.profiles)
          if (!isSubscriptionRoute(p)) CustomProvider.fromProfile(p, removable: settings.removable(p.route)),
      ],
      credentials: credentials,
      registered: registered,
      diagnostics: diagnostics,
      local: backend.isLocal,
      hostLabel: backend.hostLabel,
    ),
  );
});

final providerListViewProvider = Provider.autoDispose<ReadListView<CachedProviders>>((ref) {
  final source = ref.watch(customProvidersProvider);
  final identity = ref.watch(readListIdentityProvider);
  final backend = ref.watch(providerBackendProvider);
  final connection = ref.watch(readListLiveConnectionProvider);
  final client = backend is ClientProviderBackend ? connection?.client : backend;
  final cache = ref.watch(readListCacheProvider);
  ref.watch(readListCacheChangesProvider);
  final raw = source.value;
  final current = raw != null && cache.current(raw, identity, client);
  final ready = current && !source.isLoading && !source.hasError;
  final status = source.hasError
      ? ReadListStatus.failed
      : client == null
      ? ReadListStatus.offline
      : ReadListStatus.updating;
  if (current) {
    return ReadListView(authoritative: true, readOnly: !ready, status: ready ? ReadListStatus.current : status);
  }
  return ReadListView(
    value: cache.get<CachedProviders>(readListKey(identity, ReadListKind.providers)),
    readOnly: true,
    status: status,
  );
});

class ProviderActions {
  ProviderActions(this._ref, {this._bindingStore = const PhoneOperatorCredentialStore()});

  final PhoneOperatorCredentialStore _bindingStore;

  final Ref _ref;

  ProviderBackend get _backend =>
      _ref.read(providerBackendProvider) ?? (throw ProviderFailure(appL10n.stateProviderOffline));

  ProvidersSnapshot? get _snapshot => _ref.read(customProvidersProvider).value;

  Future<({List<DiscoveredModel> models, String baseUrl})> discover({
    required ProviderApi api,
    required String baseUrl,
    String apiKey = '',
    String? existingId,
    Map<String, String>? headers,
  }) async {
    final backend = _backend;
    Future<List<DiscoveredModel>> ask(String url) => backend.discover(
      provider: existingId,
      baseUrl: url,
      api: api,
      apiKey: apiKey.isEmpty ? null : apiKey,
      headers: headers,
    );
    try {
      return (models: await ask(baseUrl), baseUrl: baseUrl);
    } on DshRemoteException catch (error) {
      final uri = Uri.tryParse(baseUrl);
      final bare = uri != null && (uri.path.isEmpty || uri.path == '/');
      final notFound = RegExp(r'answered 404').hasMatch(error.message);
      if (api == ProviderApi.anthropicMessages || !bare || !notFound) rethrow;
      final withV1 = '$baseUrl/v1';
      try {
        return (models: await ask(withV1), baseUrl: withV1);
      } catch (_) {
        throw error;
      }
    }
  }

  Future<String> save(ProviderDraft draft, {CustomProvider? existing}) async {
    final backend = _backend;
    final before = _snapshot;
    _ref.read(readListCredentialEpochProvider.notifier).advance();
    final name = draft.effectiveName;
    final String id;
    final String keyRef;
    if (existing == null) {
      final current = await backend.read();
      id = newProviderId(
        name: draft.name,
        baseUrl: draft.baseUrl,
        taken: {...?current?.profiles.map((p) => p.route), ...?before?.takenIds},
      );
      keyRef = deriveProviderKeyRef(id);
      await backend.create(
        ProviderProfile(
          route: id,
          displayName: name,
          api: draft.api.wire,
          baseUrl: draft.baseUrl,
          apiKeyEnv: draft.apiKey.isEmpty ? null : keyRef,
          models: draft.models,
          headers: draft.headers ?? const {},
        ),
      );
    } else {
      id = existing.id;
      keyRef = existing.keyRef;
      await backend.update(
        id,
        displayName: name,
        api: draft.api,
        baseUrl: draft.baseUrl,
        apiKeyEnv: existing.apiKeyEnv == null && draft.apiKey.isNotEmpty ? keyRef : null,
        models: draft.models,
        headers: draft.headers,
        expectedRevision: before?.revision,
      );
    }
    try {
      if (draft.apiKey.isNotEmpty) {
        try {
          await backend.storeKey(keyRef, draft.apiKey);
        } catch (error) {
          throw ProviderFailure(appL10n.stateProviderKeySaveFailed(describeProviderError(error)), savedId: id);
        }
        if (backend.isLocal) {
          final bindsOperator = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
          try {
            await _ref.read(settingsProvider.notifier).saveProviderKey(id, draft.apiKey);
            if (bindsOperator) {
              await _bindingStore.save(
                id,
                api: draft.api,
                baseUrl: draft.baseUrl,
                keyRef: keyRef,
                key: draft.apiKey,
                headers: draft.headers ?? before?.byId(id)?.headers ?? existing?.headers ?? const {},
              );
            }
          } catch (_) {
            if (bindsOperator) {
              throw ProviderFailure('${appL10n.commonThisPhone} · ${appL10n.shellSaveTryAgain}', savedId: id);
            }
          }
        }
      }
    } finally {
      _ref
        ..invalidate(customProvidersProvider)
        ..invalidate(modelCatalogProvider);
    }
    return id;
  }

  Future<void> saveModel(CustomProvider provider, ProviderModelSpec model) async {
    final backend = _backend;
    final current = _snapshot?.byId(provider.id) ?? provider;
    final revision = _snapshot?.revision;
    _ref.read(readListCredentialEpochProvider.notifier).advance();
    await backend.update(
      provider.id,
      models: [for (final m in current.models) m.id == model.id ? model : m],
      expectedRevision: revision,
    );
    _ref
      ..invalidate(customProvidersProvider)
      ..invalidate(modelCatalogProvider);
  }

  Future<void> delete(CustomProvider provider) async {
    final backend = _backend;
    final snapshot = _snapshot;
    _ref.read(readListCredentialEpochProvider.notifier).advance();
    await backend.remove(provider.id, expectedRevision: snapshot?.revision);
    final ref = provider.apiKeyEnv;
    final shared = snapshot?.providers.any((p) => p.id != provider.id && p.apiKeyEnv == ref) ?? false;
    if (ref != null && !shared && snapshot?.credentials[ref]?.writable != false) {
      try {
        await backend.clearKey(ref);
      } catch (_) {
      }
    }
    if (backend.isLocal) {
      try {
        await _ref.read(settingsProvider.notifier).removeProviderKey(provider.id);
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          await _bindingStore.delete(provider.id);
        }
      } catch (_) {}
    }
    _ref
      ..invalidate(customProvidersProvider)
      ..invalidate(modelCatalogProvider);
  }

  Future<int> test(CustomProvider provider) async {
    final models = await _backend.discover(provider: provider.id, baseUrl: provider.baseUrl, api: provider.api);
    return models.length;
  }
}

final providerActionsProvider = Provider<ProviderActions>(ProviderActions.new);
