import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart';
import 'hosts_state.dart';
import 'read_list_cache.dart';
import 'read_list_identity.dart';
import 'settings_state.dart';

bool officialCatalogUnavailable(ModelCatalog catalog) => catalog.failures.any(
  (f) => f.provider == Subscription.chatgptOfficial.wire && f.message == 'OpenAI model catalog temporarily unavailable.',
);

final _officialSnapshotKeyProvider = Provider<ReadListKey?>((ref) {
  if (ref.watch(readListLiveConnectionProvider)?.isLocal != true) return null;
  final cache = ref.watch(readListCacheProvider);
  final key = readListKey(ref.watch(readListIdentityProvider), ReadListKind.models, 'openai-siwc');
  ref.onDispose(() => cache.invalidate(key));
  return key;
});

final previousOfficialModelsProvider = Provider.autoDispose<List<ModelInfo>>((ref) {
  final key = ref.watch(_officialSnapshotKeyProvider);
  ref.watch(readListCacheChangesProvider);
  final snapshot = ref.watch(readListCacheProvider).get<CachedModels>(key);
  return snapshot?.value.models.toList() ?? const [];
});

final modelCatalogProvider = FutureProvider<ModelCatalog?>((ref) async {
  final conn = ref.watch(readListLiveConnectionProvider);
  if (conn == null) return null;
  final identity = ref.watch(readListIdentityProvider);
  final cache = ref.read(readListCacheProvider);
  final officialKey = ref.watch(_officialSnapshotKeyProvider);
  ref.watch(settingsProvider.select((s) => s.apiKey));
  final sub = conn.client.hostEvents.listen((event) {
    if (event is HostReadyEvent || event is UnknownHostEvent && event.event == 'llm/adapters-updated') {
      cache.invalidate(officialKey);
    }
    final refresh = switch (event) {
      CredentialUpdatedEvent() || HostReadyEvent() => true,
      SettingsUpdatedEvent(:final namespace) => namespace == piAiSettingsNs || namespace == defaultModelSettingsNs,
      UnknownHostEvent(:final event) => event == 'llm/adapters-updated',
      _ => false,
    };
    if (refresh && ref.mounted) ref.invalidateSelf();
  });
  ref.onDispose(() => unawaited(sub.cancel()));
  final catalog = await conn.client.listModels();
  if (ref.mounted) {
    cache.stamp(catalog, identity, conn.client);
    cache.put(readListKey(identity, ReadListKind.models), catalog, () => CachedModels(catalog));
    if (conn.isLocal && officialCatalogUnavailable(catalog)) {
      final listener = AppLifecycleListener(onResume: ref.invalidateSelf);
      ref.onDispose(listener.dispose);
    } else if (officialKey != null) {
      final wire = Subscription.chatgptOfficial.wire;
      final groups = catalog.groups.where((g) => g.id == wire && g.models.isNotEmpty).toList();
      if (groups.isEmpty || catalog.failures.any((f) => f.provider == wire)) {
        cache.invalidate(officialKey);
      } else {
        cache.put(
          officialKey,
          catalog,
          () => CachedModels(
            ModelCatalog(defaultSelection: null, routableProviders: const [], groups: groups, failures: const []),
          ),
        );
      }
    }
  }
  return catalog;
});

final modelListViewProvider = Provider.autoDispose<ReadListView<ModelCatalog>>((ref) {
  final source = ref.watch(modelCatalogProvider);
  final identity = ref.watch(readListIdentityProvider);
  final connection = ref.watch(readListLiveConnectionProvider);
  final cache = ref.watch(readListCacheProvider);
  ref.watch(readListCacheChangesProvider);
  final raw = source.value;
  final status = source.hasError
      ? ReadListStatus.failed
      : connection == null
      ? ReadListStatus.offline
      : ReadListStatus.updating;
  if (raw != null && cache.current(raw, identity, connection?.client)) {
    final ready = !source.isLoading && !source.hasError;
    return ReadListView(value: raw, readOnly: !ready, status: ready ? ReadListStatus.current : status);
  }
  return ReadListView(
    value: cache.get<CachedModels>(readListKey(identity, ReadListKind.models))?.value,
    readOnly: true,
    status: status,
  );
});

const defaultModelSettingsNs = 'agent-default-model';

final modelSelectionScopeProvider = Provider<Object>((ref) {
  ref.watch(activeHostProvider);
  ref.watch(activeConnectionProvider);
  final connection = ref.watch(readListLiveConnectionProvider);
  if (connection != null) {
    final client = connection.client;
    final generation = client.mux.generation;
    final sub = client.mux.states.listen((state) {
      if (ref.mounted &&
          (!identical(generation, client.mux.generation) ||
              state == DshConnectionState.reconnecting ||
              state == DshConnectionState.unauthorized ||
              state == DshConnectionState.closed)) {
        ref.invalidateSelf();
      }
    });
    ref.onDispose(() => unawaited(sub.cancel()));
  }
  return Object();
});

final currentModelCatalogProvider = Provider<ModelCatalog?>((ref) {
  final view = ref.watch(modelListViewProvider);
  return view.readOnly ? null : view.value;
});

class PendingModelController extends Notifier<ModelSelection?> {
  @override
  ModelSelection? build() {
    ref.watch(modelSelectionScopeProvider);
    return null;
  }

  void select(ModelSelection? selection) => state = selection;
}

final pendingModelProvider = NotifierProvider<PendingModelController, ModelSelection?>(PendingModelController.new);

ModelInfo? findModel(ModelCatalog? catalog, ModelSelection? selection) {
  if (catalog == null || selection == null) return null;
  for (final model in catalog.models) {
    if (model.provider == selection.provider && model.id == selection.model) {
      return model;
    }
  }
  return null;
}

bool isValidModelSelection(ModelCatalog? catalog, ModelSelection? selection) {
  final model = findModel(catalog, selection);
  if (model == null) return false;
  final effort = selection?.reasoningEffort;
  return effort == null || model.efforts.any((entry) => entry.id == effort);
}

String? startingEffort(ModelInfo model) {
  final ids = [for (final e in model.efforts) e.id];
  if (ids.isEmpty) return null;
  if (model.defaultEffort case final effort? when ids.contains(effort)) return effort;
  if (ids.contains('medium')) return 'medium';
  for (final id in ids) {
    if (id != 'off' && id != 'none') return id;
  }
  return ids.first;
}
