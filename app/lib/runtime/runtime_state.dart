import 'dart:async';
import 'dart:collection';

import 'package:flutter/services.dart' show MissingPluginException, PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../state/settings_state.dart';
import '../state/read_list_epoch.dart';
import 'background_protection.dart';
import 'runtime_bridge.dart';

final runtimeBridgeProvider = Provider<RuntimeBridge>((ref) => RuntimeBridge());

final batteryExemptProvider = FutureProvider<bool?>((ref) => ref.watch(runtimeBridgeProvider).batteryExempt());

final backgroundProtectionProvider = FutureProvider.autoDispose<BackgroundProtection?>((ref) {
  ref.watch(localRuntimeProvider.select((s) => s.status));
  return ref.watch(runtimeBridgeProvider).backgroundProtection();
}, retry: (_, _) => null);

class RuntimeNotice {
  const RuntimeNotice(this.seq, this.text);
  final int seq;
  final String text;
}

enum RelocationIssue {
  originUnavailable('[IOS_RELOCATION_ORIGIN_UNAVAILABLE]'),

  sessionIsolated('[IOS_RELOCATION_SESSION_ISOLATED]');

  const RelocationIssue(this.code);

  final String code;

  String get text => switch (this) {
    RelocationIssue.originUnavailable => appL10n.iosRelocationOriginUnavailable,
    RelocationIssue.sessionIsolated => appL10n.iosRelocationSessionIsolated,
  };
}

class LocalRuntimeState {
  const LocalRuntimeState({
    this.status = const RuntimeStatus.unknown(),
    this.progress,
    this.loaded = false,
    this.notice,
    this.available = true,
    this.relocation = const {},
  });

  final RuntimeStatus status;
  final RuntimeProgressEvent? progress;

  final bool loaded;

  final RuntimeNotice? notice;

  final bool available;

  final Set<RelocationIssue> relocation;

  LocalRuntimeState copyWith({
    RuntimeStatus? status,
    RuntimeProgressEvent? progress,
    bool clearProgress = false,
    bool? loaded,
    RuntimeNotice? notice,
    bool? available,
    Set<RelocationIssue>? relocation,
  }) => LocalRuntimeState(
    status: status ?? this.status,
    progress: clearProgress ? null : (progress ?? this.progress),
    loaded: loaded ?? this.loaded,
    notice: notice ?? this.notice,
    available: available ?? this.available,
    relocation: relocation ?? this.relocation,
  );
}

enum RuntimeResetOutcome { completed, pendingReopen }

enum RuntimeResetCommitState { notCommitted, unknown, committed }

class RuntimeResetFailure implements Exception {
  const RuntimeResetFailure(this.commitState, this.cause);
  final RuntimeResetCommitState commitState;
  final Object cause;
  bool get committed => commitState == RuntimeResetCommitState.committed;
  @override
  String toString() => 'RuntimeResetFailure: ${commitState.name}';
}

class RuntimeResetPending extends RuntimeResetFailure {
  const RuntimeResetPending(Object cause, {RuntimeResetCommitState commitState = RuntimeResetCommitState.committed})
    : super(commitState, cause);
  Object? get reopenError => committed ? cause : null;
}

class LocalRuntimeController extends Notifier<LocalRuntimeState> {
  StreamSubscription<RuntimeEvent>? _sub;
  var _statusRevision = 0;

  final _relocationSaid = <RelocationIssue>{};

  RuntimeBridge get _bridge => ref.read(runtimeBridgeProvider);

  @override
  LocalRuntimeState build() {
    ref.read(localRuntimeLogsProvider);
    _sub = _bridge.events.listen(_onEvent, onError: (_) {});
    ref.onDispose(() => _sub?.cancel());
    unawaited(_refresh());
    return const LocalRuntimeState();
  }

  Future<void> _refresh() async {
    final r = ref;
    final revision = ++_statusRevision;
    try {
      final status = await _bridge.status();
      if (!r.mounted || revision != _statusRevision) return;
      state = state.copyWith(status: status, loaded: true, clearProgress: status.phase != RuntimePhase.installing);
    } on MissingPluginException {
      if (r.mounted) state = state.copyWith(loaded: true, available: false);
    } catch (_) {
      if (r.mounted && revision == _statusRevision) state = state.copyWith(loaded: true);
    }
  }

  void _onEvent(RuntimeEvent event) {
    switch (event) {
      case RuntimeStatusEvent(:final status):
        if (status.phase == RuntimePhase.starting && state.relocation.isNotEmpty) {
          state = state.copyWith(relocation: const {});
        }
        _statusRevision++;
        state = state.copyWith(status: status, loaded: true, clearProgress: status.phase != RuntimePhase.installing);
      case RuntimeProgressEvent():
        state = state.copyWith(progress: event);
      case RuntimeLogsEvent(:final entries):
        for (final entry in entries) {
          for (final issue in RelocationIssue.values) {
            if (!entry.line.contains(issue.code) || state.relocation.contains(issue)) continue;
            state = state.copyWith(
              relocation: {...state.relocation, issue},
              notice: _relocationSaid.add(issue) ? RuntimeNotice((state.notice?.seq ?? 0) + 1, issue.text) : null,
            );
          }
        }
      case RuntimeNoticeEvent(:final text):
        state = state.copyWith(notice: RuntimeNotice((state.notice?.seq ?? 0) + 1, text));
    }
  }

  Future<void> install() {
    ref.read(readListCredentialEpochProvider.notifier).advance();
    return _bridge.install();
  }

  Future<void> installDroppingKept() {
    ref.read(readListCredentialEpochProvider.notifier).advance();
    return _bridge.install(dropKept: true);
  }

  Future<void> start() {
    final settings = ref.read(settingsProvider);
    return _startOrReopen(
      () => _bridge.start(phoneStorage: settings.phoneStorage, visualReplies: settings.visualReplies),
    );
  }

  Future<void> startIn(EngineMode mode) {
    final settings = ref.read(settingsProvider);
    return _startOrReopen(
      () => _bridge.start(phoneStorage: settings.phoneStorage, visualReplies: settings.visualReplies, mode: mode),
    );
  }

  Future<void> _startOrReopen(Future<void> Function() start) async {
    try {
      await start();
    } on PlatformException catch (e) {
      if (e.code != 'ohos_restart_required') rethrow;
      try {
        await _bridge.reopenApp();
      } on PlatformException {
        state = state.copyWith(notice: RuntimeNotice((state.notice?.seq ?? 0) + 1, appL10n.engineReopenFailed));
      }
    }
  }

  Future<void> stop() => _bridge.stop();

  Future<void> reset() => resetKeeping(const ResetKeep());

  Future<void> resetKeeping(ResetKeep keep) async {
    await _resetRuntime(keep, reinstall: false);
  }

  Future<RuntimeResetOutcome> resetAndReinstall(ResetKeep keep) => _resetRuntime(keep, reinstall: true);

  Future<RuntimeResetOutcome> _resetRuntime(ResetKeep keep, {required bool reinstall}) async {
    final r = ref;
    ref.read(readListCredentialEpochProvider.notifier).advance();
    try {
      if (reinstall) {
        await _bridge.resetAndReinstall(keep: keep);
      } else {
        await _bridge.reset(keep: keep);
      }
    } on PlatformException catch (error) {
      if (error.code == 'ohos_reset_commit_unknown') {
        throw RuntimeResetPending(error, commitState: RuntimeResetCommitState.unknown);
      }
      if (error.code != 'ohos_reset_committed') {
        if (error.code.startsWith('ohos_') || error.code == 'reset_busy') {
          throw RuntimeResetFailure(RuntimeResetCommitState.notCommitted, error);
        }
        rethrow;
      }
      try {
        await _bridge.reopenApp();
      } catch (reopenError) {
        throw RuntimeResetPending(reopenError);
      }
      return RuntimeResetOutcome.pendingReopen;
    }
    if (r.mounted) await _refresh();
    return RuntimeResetOutcome.completed;
  }
}

final localRuntimeProvider = NotifierProvider<LocalRuntimeController, LocalRuntimeState>(LocalRuntimeController.new);

class LocalRuntimeLogsController extends Notifier<List<String>> {
  static const _maxLogs = 1000;

  @override
  List<String> build() {
    final r = ref;
    final bridge = r.read(runtimeBridgeProvider);
    final lines = ListQueue<String>();
    final pending = ListQueue<RuntimeLogEntry>();
    var loading = true;
    var throughSeq = 0;

    bool append(Iterable<RuntimeLogEntry> entries) {
      var changed = false;
      for (final entry in entries) {
        if (entry.seq <= throughSeq) continue;
        lines.addLast(entry.line);
        if (lines.length > _maxLogs) lines.removeFirst();
        throughSeq = entry.seq;
        changed = true;
      }
      return changed;
    }

    final sub = bridge.events.listen((event) {
      if (event is! RuntimeLogsEvent) return;
      if (loading) {
        pending.addAll(event.entries);
        while (pending.length > _maxLogs) {
          pending.removeFirst();
        }
      } else if (append(event.entries)) {
        state = List.unmodifiable(lines);
      }
    }, onError: (_) {});
    r.onDispose(sub.cancel);

    Future<void> bootstrap() async {
      try {
        final snapshot = await bridge.logSnapshot();
        if (!r.mounted) return;
        append(snapshot.entries);
        throughSeq = snapshot.throughSeq;
      } catch (_) {
        if (!r.mounted) return;
      }
      append(pending);
      pending.clear();
      loading = false;
      state = List.unmodifiable(lines);
    }

    unawaited(bootstrap());
    return const [];
  }
}

final localRuntimeLogsProvider = NotifierProvider<LocalRuntimeLogsController, List<String>>(
  LocalRuntimeLogsController.new,
);
