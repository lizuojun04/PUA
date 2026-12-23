import 'dart:async';

import 'package:dsh_client/dsh_client.dart';

import '../engine_settings_state.dart' show FieldRef;
import 'plugin_config_api.dart';
import 'plugin_config_scope.dart';

class BridgePluginConfigApi implements PluginConfigApi {
  BridgePluginConfigApi(
    this.client,
    this.fallback, {
    required this.scope,
    this.readTimeout = const Duration(seconds: 10),
    this.writeTimeout = const Duration(seconds: 60),
  });

  final DshClient client;

  final PluginConfigScope Function() scope;

  final PluginConfigApi fallback;
  final Duration readTimeout;

  final Duration writeTimeout;

  bool? _supported;

  final Map<String, PluginConfigEntry> _listed = {};

  final Map<String, Set<String>> _credentialRefs = {};

  void _ensureInScope(String ns) {
    final current = scope();
    if (!current.admits(ns, _listed[ns])) throw current.refusal();
  }

  Set<String> _credentialsInScope(PluginConfigScope current) => {
    for (final MapEntry(:key, :value) in _credentialRefs.entries)
      if (current.admits(key, _listed[key])) ...value,
  };

  void _ensureCredentialInScope(String ref) {
    final current = scope();
    if (!_credentialsInScope(current).contains(ref)) throw current.refusal();
  }

  bool? get supported => _supported;

  void forget() => _supported = null;

  bool get _bridge => _supported == true;

  @override
  Stream<void> get changes => fallback.changes;

  @override
  Future<PluginConfigCatalog?> describe() async {
    if (_supported == false) return fallback.describe();
    final List<PluginConfigEntrySummary>? listed;
    try {
      listed = await client.listPluginConfig(timeout: readTimeout);
    } catch (error) {
      throw pluginConfigFailureOf(error);
    }
    if (listed == null) {
      _supported = false;
      return fallback.describe();
    }
    _supported = true;
    final entries = {for (final e in listed) e.entryId: PluginConfigEntry.listed(e)};
    _listed
      ..clear()
      ..addAll(entries);
    return PluginConfigCatalog(forms: const {}, lazy: true, complete: true, entries: entries);
  }

  @override
  Future<PluginConfigForm?> read(String ns) async {
    _ensureInScope(ns);
    if (!_bridge) return fallback.read(ns);
    try {
      return _form(await client.readPluginConfig(ns, timeout: readTimeout));
    } on DshRemoteException catch (error) {
      if (error.code == 'plugin-config/entry-unavailable') {
        _credentialRefs.remove(ns);
        return null;
      }
      throw pluginConfigFailureOf(error);
    } catch (error) {
      throw pluginConfigFailureOf(error);
    }
  }

  PluginConfigForm _form(PluginConfigEntryDetail detail) {
    final form = PluginConfigForm(
      detail.view,
      revision: detail.revision,
      secretBindings: {
        for (final secret in detail.secrets) FieldRef(detail.entryId, secret.path).key: secret.credentialRef,
      },
    );
    _credentialRefs[detail.entryId] = form.credentialRefs;
    return form;
  }

  @override
  Stream<PluginConfigEvent> apply(String ns, List<SettingsOp> ops, {Object? revision}) async* {
    _ensureInScope(ns);
    if (!_bridge) {
      yield* fallback.apply(ns, ops, revision: revision);
      return;
    }
    yield const PluginConfigProgress(PluginConfigStep.saving);
    _ensureInScope(ns);
    final PluginConfigEntryDetail detail;
    try {
      detail = await client.writePluginConfig(ns, revision: '$revision', ops: ops, timeout: writeTimeout);
    } catch (error) {
      throw pluginConfigFailureOf(error);
    }
    yield PluginConfigApplied(_form(detail), reloaded: true);
  }

  @override
  Future<Map<String, CredentialStatus>> describeCredentials(Set<String> refs) async {
    if (!_bridge) return fallback.describeCredentials(refs);
    final asked = refs.intersection(_credentialsInScope(scope()));
    if (asked.isEmpty) return const {};
    return client.describeCredentials(asked.toList());
  }

  @override
  Future<void> setCredential(String ref, String value) async {
    if (!_bridge) return fallback.setCredential(ref, value);
    _ensureCredentialInScope(ref);
    try {
      await client.setProviderKey(value, ref: ref);
    } catch (error) {
      throw pluginConfigFailureOf(error);
    }
  }

  @override
  Future<void> clearCredential(String ref) async {
    if (!_bridge) return fallback.clearCredential(ref);
    _ensureCredentialInScope(ref);
    try {
      await client.clearProviderKey(ref: ref);
    } catch (error) {
      throw pluginConfigFailureOf(error);
    }
  }
}
