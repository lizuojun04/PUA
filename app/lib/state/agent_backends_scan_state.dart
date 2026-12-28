import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';

import 'agent_backend_state.dart';
import 'agent_known_state.dart';
import 'connection_state.dart';
import 'host_projection.dart';
import 'hosts_state.dart';

String get _scanLang => appL10n.localeName.startsWith('zh') ? 'zh' : 'en';

final agentScanClockProvider = Provider<DateTime Function()>(
  (_) =>
      () => clock.now(),
);

final _agentBackendsMemoryCacheProvider = Provider<Map<String, AgentBackendsSnapshot>>((_) => {});

@immutable
class AgentBackendsScanState {
  const AgentBackendsScanState({
    this.snapshot,
    this.supported = true,
    this.loading = false,
    this.rescanning = false,
    this.probingIds = const <String>{},
    this.error,
    this.stackTrace,
    this.fromCache = false,
    this.lastCompletedAt,
  });

  final AgentBackendsSnapshot? snapshot;

  final bool supported;

  final bool loading;

  final bool rescanning;

  final Set<String> probingIds;

  final Object? error;
  final StackTrace? stackTrace;

  final bool fromCache;

  final DateTime? lastCompletedAt;

  bool get isRescanning => rescanning || probingIds.isNotEmpty;

  AgentBackendsScanState copyWith({
    AgentBackendsSnapshot? snapshot,
    bool clearSnapshot = false,
    bool? supported,
    bool? loading,
    bool? rescanning,
    Set<String>? probingIds,
    Object? error,
    StackTrace? stackTrace,
    bool clearError = false,
    bool? fromCache,
    DateTime? lastCompletedAt,
    bool clearLastCompletedAt = false,
  }) => AgentBackendsScanState(
    snapshot: clearSnapshot ? null : (snapshot ?? this.snapshot),
    supported: supported ?? this.supported,
    loading: loading ?? this.loading,
    rescanning: rescanning ?? this.rescanning,
    probingIds: probingIds ?? this.probingIds,
    error: clearError ? null : (error ?? this.error),
    stackTrace: clearError ? null : (stackTrace ?? this.stackTrace),
    fromCache: fromCache ?? this.fromCache,
    lastCompletedAt: clearLastCompletedAt ? null : (lastCompletedAt ?? this.lastCompletedAt),
  );
}

class AgentBackendsScanController extends Notifier<AgentBackendsScanState> {
  static const defaultCooldown = Duration(seconds: 30);
  static const _maxProbeConcurrency = 4;

  static String swrPrefsKey(HostRef host) => 'agent_backends_swr.${host.kind.name}.${host.id}';
  static String _memoryKey(HostRef host) => '${host.kind.name}.${host.id}';

  HostConnection? _connection;
  late HostRef _host;
  var _generation = 0;
  var _activated = false;
  var _inFlight = false;
  var _inFlightForced = false;
  DateTime? _lastAttemptAt;
  Future<void>? _activeRun;
  final _retries = <String, Timer>{};

  void _cancelRetries() {
    for (final timer in _retries.values) {
      timer.cancel();
    }
    _retries.clear();
  }

  bool get isActivated => _activated;

  @override
  AgentBackendsScanState build() {
    ref.onDispose(_cancelRetries);
    _connection = ref.watch(chatConnectionProvider);
    _host = ref.watch(activeHostProvider);
    _generation++;
    _activated = false;
    _inFlight = false;
    _inFlightForced = false;
    _lastAttemptAt = null;
    _activeRun = null;

    ref.listen(hostConfigProvider, (before, next) {
      if (!_activated || before?.$2 == null || next.$2 == null || before == next) return;
      final generation = _generation;
      unawaited(() async {
        await _activeRun;
        if (ref.mounted && generation == _generation) await rescan(force: false);
      }());
    });
    ref.listen(agentBackendsRefreshProvider, (previous, next) {
      if (previous != null && next != previous && _activated) {
        unawaited(rescan(force: true));
      }
    });

    final connection = _connection;
    if (connection == null || !connection.client.canReachAgentBackends) {
      return const AgentBackendsScanState(supported: false);
    }
    return const AgentBackendsScanState();
  }

  void ensureActivated() {
    if (_activated) return;
    final connection = _connection;
    if (connection == null || !connection.client.canReachAgentBackends) return;
    _activated = true;
    final gen = _generation;
    unawaited(
      Future.microtask(() async {
        if (!ref.mounted || gen != _generation) return;
        await _runScan(force: false, allowSwr: true);
      }),
    );
  }

  Future<void> maybeRefresh({Duration cooldown = defaultCooldown}) async {
    if (!_activated || _inFlight || !state.supported) return;
    final connection = _connection;
    if (connection == null || !connection.client.canReachAgentBackends) return;
    final now = ref.read(agentScanClockProvider)();
    final last = state.lastCompletedAt ?? _lastAttemptAt;
    if (last != null && now.difference(last) < cooldown) return;
    await _runScan(force: true, allowSwr: false);
  }

  Future<void> rescan({bool force = true}) async {
    if (!_activated) {
      ref.invalidate(agentBackendsProvider);
      return;
    }
    if (_inFlight && (_inFlightForced || !force)) {
      await _activeRun;
      return;
    }
    await _runScan(force: force, allowSwr: false);
  }

  void applyBackendUpdate(AgentBackendInfo item) {
    _retries.remove(item.id)?.cancel();
    final current = state.snapshot;
    if (current == null) return;
    final updated = _replaceBackend(current, item);
    state = state.copyWith(
      snapshot: updated,
      probingIds: state.probingIds.where((id) => id != item.id).toSet(),
      fromCache: false,
      clearError: true,
    );
    _rememberSnapshot(updated, persist: !state.isRescanning);
  }

  Future<String?> setBackendPath(String backendId, String? path) async {
    final connection = _connection;
    if (connection == null || !connection.client.canReachAgentBackends) return '';
    final trimmed = path?.trim();
    final normalized = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    try {
      final result = await connection.client.setAgentBackendPath(backendId, normalized);
      if (!ref.mounted) return null;
      if (result.item case final item?) {
        applyBackendUpdate(item);
      } else {
        unawaited(rescan(force: true));
      }
      return null;
    } on DshException catch (error) {
      return error.message;
    }
  }

  Future<void> _runScan({required bool force, required bool allowSwr}) {
    final run = _executeScan(force: force, allowSwr: allowSwr);
    _activeRun = run;
    return run;
  }

  Future<void> _executeScan({required bool force, required bool allowSwr}) async {
    final connection = _connection;
    if (connection == null || !connection.client.canReachAgentBackends) return;
    final host = _host;
    final gen = ++_generation;
    _cancelRetries();
    _inFlight = true;
    _inFlightForced = force;
    _lastAttemptAt = ref.read(agentScanClockProvider)();

    try {
      if (allowSwr && state.snapshot == null) {
        await _hydrateSwr(host, gen);
        if (!ref.mounted || gen != _generation) return;
      }

      state = state.copyWith(loading: state.snapshot == null, rescanning: true, clearError: state.snapshot == null);

      final phase1 = await _fetchPhase1(connection, force: force);
      if (!ref.mounted || gen != _generation) return;
      if (phase1 == null) {
        state = const AgentBackendsScanState(supported: false);
        return;
      }

      final toProbe = [
        for (final backend in phase1.backends)
          if (backend.isChecking || (backend.isNeedsComponent && (backend.version == null || force))) backend.id,
      ];
      final hasPhase2 = toProbe.isNotEmpty;

      final now = ref.read(agentScanClockProvider)();
      state = state.copyWith(
        snapshot: phase1,
        supported: true,
        loading: false,
        rescanning: hasPhase2,
        probingIds: toProbe.toSet(),
        clearError: true,
        fromCache: false,
        lastCompletedAt: hasPhase2 ? state.lastCompletedAt : now,
      );
      _rememberSnapshot(phase1, persist: !hasPhase2);

      if (!hasPhase2) return;

      var cursor = 0;
      Future<void> worker() async {
        while (true) {
          if (!ref.mounted || gen != _generation) return;
          if (cursor >= toProbe.length) return;
          final id = toProbe[cursor++];
          await _probeOne(connection, id: id, force: force, generation: gen);
        }
      }

      final workerCount = math.min(_maxProbeConcurrency, toProbe.length);
      await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);

      if (!ref.mounted || gen != _generation) return;
      final completedAt = ref.read(agentScanClockProvider)();
      state = state.copyWith(
        loading: false,
        rescanning: false,
        probingIds: const <String>{},
        lastCompletedAt: completedAt,
      );
      if (state.snapshot case final finalSnap?) {
        _rememberSnapshot(finalSnap, persist: true);
      }
    } catch (error, stackTrace) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(
        loading: false,
        rescanning: false,
        probingIds: const <String>{},
        error: state.snapshot == null ? error : null,
        stackTrace: state.snapshot == null ? stackTrace : null,
      );
    } finally {
      if (gen == _generation) {
        _inFlight = false;
        _inFlightForced = false;
        _activeRun = null;
      }
    }
  }

  Future<void> _hydrateSwr(HostRef host, int generation) async {
    final mem = ref.read(_agentBackendsMemoryCacheProvider);
    final memKey = _memoryKey(host);
    AgentBackendsSnapshot? cached = mem[memKey];
    if (cached == null) {
      try {
        final raw = (await SharedPreferences.getInstance()).getString(swrPrefsKey(host));
        if (raw != null && raw.isNotEmpty) {
          final parsed = AgentBackendsSnapshot.fromJson(jsonDecode(raw));
          if (parsed.backends.isNotEmpty) {
            cached = _stripCheckingFromCache(parsed);
            mem[memKey] = cached;
          }
        }
      } catch (_) {}
    }
    if (!ref.mounted || generation != _generation || cached == null || state.snapshot != null) return;
    state = state.copyWith(
      snapshot: cached,
      supported: true,
      loading: false,
      rescanning: true,
      fromCache: true,
      clearError: true,
    );
    ref.read(knownAgentsProvider.notifier).keep(cached.backends);
  }

  Future<AgentBackendsSnapshot?> _fetchPhase1(HostConnection connection, {required bool force}) async {
    try {
      return await connection.client.agentBackends(lang: _scanLang, refresh: force, mode: 'fast');
    } on DshRemoteException catch (error) {
      if (error.code == 'agent-backends/unsupported') return null;
      rethrow;
    }
  }

  Future<void> _probeOne(
    HostConnection connection, {
    required String id,
    required bool force,
    required int generation,
  }) async {
    try {
      final response = await connection.client.agentBackends(lang: _scanLang, refresh: force, only: [id]);
      if (!ref.mounted || generation != _generation) return;
      final current = state.snapshot;
      if (current == null) return;
      final item = response.backends.where((b) => b.id == id).firstOrNull;
      var updated = item != null ? _replaceBackend(current, item) : _markProbeFailed(current, id, null);
      if (response.live.isNotEmpty) {
        updated = updated.copyWith(live: response.live);
      }
      final nextProbing = {...state.probingIds}..remove(id);
      state = state.copyWith(snapshot: updated, probingIds: nextProbing, fromCache: false, clearError: true);
      _rememberSnapshot(updated, persist: !state.isRescanning);
    } catch (error) {
      if (!ref.mounted || generation != _generation) return;
      final current = state.snapshot;
      if (current == null) return;
      final detail = error is DshException ? error.message : '$error';
      // A timeout on the client connection can hide a successful Host probe.
      // Read just that result again. The Host owns retries for CLI failures.
      final retry =
          error is TimeoutException ||
          error is DshTransportException ||
          (error is DshRemoteException && (error.code.endsWith('/timeout') || error.code == 'RPC_TIMEOUT'));
      final updated = _markProbeFailed(current, id, detail, retry: retry);
      final nextProbing = {...state.probingIds}..remove(id);
      state = state.copyWith(snapshot: updated, probingIds: nextProbing, fromCache: false);
      if (retry) {
        _retries[id] = Timer(const Duration(seconds: 5), () {
          _retries.remove(id);
          if (!ref.mounted || generation != _generation) return;
          unawaited(_probeOne(connection, id: id, generation: generation, force: false));
        });
      }
    }
  }

  void _rememberSnapshot(AgentBackendsSnapshot snapshot, {required bool persist}) {
    if (!ref.mounted) return;
    ref.read(knownAgentsProvider.notifier).keep(snapshot.backends);
    if (!persist) return;
    final clean = _stripCheckingFromCache(snapshot);
    ref.read(_agentBackendsMemoryCacheProvider)[_memoryKey(_host)] = clean;
    final key = swrPrefsKey(_host);
    unawaited(_persistSwr(key, clean));
  }

  Future<void> _persistSwr(String key, AgentBackendsSnapshot snapshot) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(snapshot.toSummaryJson()));
    } catch (_) {}
  }

  static AgentBackendsSnapshot _replaceBackend(AgentBackendsSnapshot snapshot, AgentBackendInfo item) {
    final next = <AgentBackendInfo>[];
    var replaced = false;
    for (final existing in snapshot.backends) {
      if (existing.id == item.id) {
        next.add(item);
        replaced = true;
      } else {
        next.add(existing);
      }
    }
    if (!replaced) next.add(item);
    return snapshot.copyWith(backends: next);
  }

  static AgentBackendsSnapshot _markProbeFailed(
    AgentBackendsSnapshot snapshot,
    String id,
    String? detail, {
    bool retry = false,
  }) {
    final existing = snapshot.backends.where((b) => b.id == id).firstOrNull;
    if (existing == null || !(existing.isChecking || existing.isDegraded)) return snapshot;
    final degraded = retry && existing.cliFound;
    final broken = AgentBackendInfo(
      features: existing.features,
      id: existing.id,
      label: existing.label,
      settingsPage: existing.settingsPage,
      acp: existing.acp,
      installed: existing.installed || degraded,
      auth: existing.auth,
      version: existing.version,
      hint: existing.hint,
      stale: existing.stale,
      loginInSession: existing.loginInSession,
      installVersion: existing.installVersion,
      uninstallTarget: existing.uninstallTarget,
      externalEnabled: existing.externalEnabled,
      resumable: existing.resumable,
      apiKey: existing.apiKey,
      activeChannel: existing.activeChannel,
      oauth: existing.oauth,
      status: degraded ? 'degraded' : 'broken',
      executablePath: existing.executablePath,
      source: existing.source,
      offPath: existing.offPath,
      diagnostic: (detail != null && detail.isNotEmpty) ? detail : existing.diagnostic,
      overridePath: existing.overridePath,
      cliFound: existing.cliFound,
    );
    return _replaceBackend(snapshot, broken);
  }

  static AgentBackendsSnapshot _stripCheckingFromCache(AgentBackendsSnapshot snapshot) {
    if (!snapshot.backends.any((b) => b.isChecking)) return snapshot;
    return snapshot.copyWith(
      backends: [
        for (final b in snapshot.backends)
          if (!b.isChecking)
            b
          else
            AgentBackendInfo(
              features: b.features,
              id: b.id,
              label: b.label,
              settingsPage: b.settingsPage,
              acp: b.acp,
              installed: b.installed,
              auth: b.auth,
              version: b.version,
              hint: b.hint,
              stale: b.stale,
              loginInSession: b.loginInSession,
              installVersion: b.installVersion,
              uninstallTarget: b.uninstallTarget,
              externalEnabled: b.externalEnabled,
              resumable: b.resumable,
              apiKey: b.apiKey,
              activeChannel: b.activeChannel,
              oauth: b.oauth,
              status: b.installed ? 'ready' : (b.cliFound ? 'needs-component' : 'not-installed'),
              executablePath: b.executablePath,
              source: b.source,
              offPath: b.offPath,
              diagnostic: b.diagnostic,
              overridePath: b.overridePath,
              cliFound: b.cliFound,
            ),
      ],
    );
  }
}

final agentBackendsScanProvider = NotifierProvider<AgentBackendsScanController, AgentBackendsScanState>(
  AgentBackendsScanController.new,
);
