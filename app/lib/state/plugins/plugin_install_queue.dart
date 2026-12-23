part of '../plugins_state.dart';


class PluginInstallRequest {
  const PluginInstallRequest({
    required this.name,
    required this.spec,
    this.title,
    this.registry,
    this.localArchive = false,
    this.replaceInstalled = false,
    this.finishesUpdate = false,
    this.approvedBuilds = const [],
    this.published,
    this.integrity,
  });

  final String name;
  final String spec;
  final String? title;
  final String? registry;
  final bool localArchive;
  final bool replaceInstalled;

  final bool finishesUpdate;
  final List<String> approvedBuilds;
  final DateTime? published;

  final ({String version, String integrity})? integrity;

  bool needsRestartAfter(PluginOperationResult result) =>
      result.needsRestart || ((replaceInstalled || finishesUpdate) && result.application == PluginApplication.applied);

  PluginInstallRequest withApprovedBuilds(List<String> builds) => PluginInstallRequest(
    name: name,
    spec: spec,
    title: title,
    registry: registry,
    localArchive: localArchive,
    finishesUpdate: replaceInstalled || finishesUpdate,
    approvedBuilds: builds,
    published: published,
    integrity: integrity,
  );
}

enum PluginInstallPhase { queued, verifying, removing, installing, applying, cancelling, succeeded, failed, cancelled }

class PluginInstallJob {
  const PluginInstallJob({
    required this.request,
    required this.requestId,
    this.phase = PluginInstallPhase.queued,
    this.registry,
    this.attempt,
    this.attempts,
    this.log = '',
    this.result,
    this.failure,
  });

  final PluginInstallRequest request;
  final String requestId;
  final PluginInstallPhase phase;

  final String? registry;
  final int? attempt;
  final int? attempts;

  final String log;
  final PluginOperationResult? result;
  final PluginFailure? failure;

  bool get isActive => switch (phase) {
    PluginInstallPhase.queued ||
    PluginInstallPhase.verifying ||
    PluginInstallPhase.removing ||
    PluginInstallPhase.installing ||
    PluginInstallPhase.applying ||
    PluginInstallPhase.cancelling => true,
    _ => false,
  };

  bool get needsRestart {
    final result = this.result;
    return result != null && request.needsRestartAfter(result);
  }

  bool get cancellable =>
      phase == PluginInstallPhase.queued ||
      phase == PluginInstallPhase.verifying ||
      phase == PluginInstallPhase.installing ||
      phase == PluginInstallPhase.removing;

  String get phaseLabel => switch (phase) {
    PluginInstallPhase.queued => appL10n.statePluginQueued,
    PluginInstallPhase.verifying => appL10n.marketVerifying,
    PluginInstallPhase.removing => appL10n.statePluginRemoving,
    PluginInstallPhase.installing =>
      (attempt ?? 1) > 1
          ? (attempts == null
                ? appL10n.statePluginRegistryProgressUnknown(_registryName(registry), attempt!)
                : appL10n.statePluginRegistryProgress(_registryName(registry), attempt!, attempts!))
          : appL10n.statePluginInstalling,
    PluginInstallPhase.applying => appL10n.statePluginApplying,
    PluginInstallPhase.cancelling => appL10n.statePluginCancelling,
    PluginInstallPhase.succeeded => needsRestart ? appL10n.statePluginInstalledRestart : appL10n.commonInstalled,
    PluginInstallPhase.failed => failure?.title ?? appL10n.statePluginInstallFailed,
    PluginInstallPhase.cancelled => appL10n.commonCancelled,
  };

  PluginInstallJob copyWith({
    PluginInstallPhase? phase,
    String? Function()? registry,
    int? attempt,
    int? attempts,
    String? log,
    PluginOperationResult? result,
    PluginFailure? failure,
  }) => PluginInstallJob(
    request: request,
    requestId: requestId,
    phase: phase ?? this.phase,
    registry: registry == null ? this.registry : registry(),
    attempt: attempt ?? this.attempt,
    attempts: attempts ?? this.attempts,
    log: log ?? this.log,
    result: result ?? this.result,
    failure: failure ?? this.failure,
  );
}

class PluginInstallsController extends Notifier<Map<String, PluginInstallJob>> {
  static const _logLimit = 16 * 1024;
  static final _random = Random();

  PluginHost? _host;
  int _generation = 0;
  Future<void> _tail = Future.value();
  final Set<String> _cancelledQueued = {};
  final Set<String> _cancelledRemovals = {};
  final Map<String, List<Completer<PluginInstallJob>>> _waiters = {};

  @override
  Map<String, PluginInstallJob> build() {
    _host = ref.watch(pluginHostProvider);
    _generation++;
    _tail = Future.value();
    _cancelledQueued.clear();
    return const {};
  }

  Future<PluginInstallJob> install(PluginInstallRequest request) {
    if (ref.exists(installedPluginsProvider)) {
      final removals = ref.read(installedPluginsProvider.notifier);
      if (removals._removals[request.name]?._committing == true) throw StateError('uninstall in progress');
      removals.cancelRemoval(request.name);
    }
    final host = _host;
    final running = state[request.name];
    if (running != null && running.isActive) {
      if (!request.localArchive) return _waitFor(running.requestId);
      return Future.value(
        running.copyWith(
          phase: PluginInstallPhase.failed,
          failure: PluginFailure(PluginFailureKind.inUse, appL10n.pluginsInstalling, appL10n.pluginsInstalling),
        ),
      );
    }
    final job = PluginInstallJob(
      request: request,
      requestId: 'dsh-app-${DateTime.now().microsecondsSinceEpoch}-${_random.nextInt(1 << 32)}',
    );
    if (host == null || !host.canInstall || (request.localArchive && !host.isLocal)) {
      final failed = job.copyWith(
        phase: PluginInstallPhase.failed,
        failure: host == null
            ? PluginFailure(
                PluginFailureKind.connection,
                appL10n.commonEngineUnreachable,
                appL10n.statePluginConnectFirst,
              )
            : host.installRefused
            ? _installRefusedFailure()
            : describePluginError(const DshRemoteException('METHOD_NOT_ALLOWED', 'install not allowed')),
      );
      _put(failed);
      return Future.value(failed);
    }
    _put(job);
    final generation = _generation;
    final done = Completer<PluginInstallJob>();
    _tail = _tail.then((_) async {
      final finished = await _run(host, generation, job);
      done.complete(finished);
    });
    return done.future;
  }

  Future<void> cancel(String name) async {
    final job = state[name];
    final host = _host;
    if (job == null || !job.cancellable || host == null) return;
    if (job.phase == PluginInstallPhase.queued || job.phase == PluginInstallPhase.verifying) {
      _cancelledQueued.add(job.requestId);
      _put(job.copyWith(phase: PluginInstallPhase.cancelled, failure: describeCancelled));
      return;
    }
    if (job.phase == PluginInstallPhase.removing && host.isLocal && ref.read(operatingSystemProvider) == 'ohos') {
      _cancelledRemovals.add(job.requestId);
      _put(job.copyWith(phase: PluginInstallPhase.cancelling));
      return;
    }
    _put(job.copyWith(phase: PluginInstallPhase.cancelling));
    try {
      final status = await host.client.cancelInstall(job.requestId);
      if (status == PluginCancelStatus.tooLate) {
        _update(name, job.requestId, (j) => j.copyWith(phase: PluginInstallPhase.applying));
      }
    } on Object {
      _update(name, job.requestId, (j) => j.phase == PluginInstallPhase.cancelling ? j.copyWith(phase: job.phase) : j);
    }
  }

  void dismiss(String name) {
    final job = state[name];
    if (job == null || job.isActive) return;
    state = {...state}..remove(name);
  }

  static PluginFailure get describeCancelled =>
      PluginFailure(PluginFailureKind.cancelled, appL10n.statePluginInstallCancelled, appL10n.statePluginNoChanges);

  Future<PluginInstallJob> _waitFor(String requestId) {
    final completer = Completer<PluginInstallJob>();
    (_waiters[requestId] ??= []).add(completer);
    return completer.future;
  }

  Future<PluginInstallJob> _run(PluginHost host, int generation, PluginInstallJob job) async {
    final name = job.request.name;
    final requestId = job.requestId;
    if (_cancelledQueued.remove(requestId) || generation != _generation || !ref.mounted) {
      final current = ref.mounted ? state[name] : null;
      final cancelled = current?.requestId == requestId ? current! : job.copyWith(phase: PluginInstallPhase.cancelled);
      _settle(cancelled);
      return cancelled;
    }
    final client = host.client;
    final events = client.pluginManagerEvents.listen((event) {
      if (generation != _generation) return;
      switch (event) {
        case PluginInstallStateEvent(requestId: final id) when id == requestId:
          _update(name, requestId, (j) {
            if (j.phase == PluginInstallPhase.cancelling && event.phase != 'applying') {
              return j;
            }
            return switch (event.phase) {
              'installing' => j.copyWith(
                phase: PluginInstallPhase.installing,
                registry: () => event.registry,
                attempt: event.attemptIndex,
                attempts: event.attemptTotal,
              ),
              'applying' => j.copyWith(phase: PluginInstallPhase.applying),
              'cancelling' => j.copyWith(phase: PluginInstallPhase.cancelling),
              _ => j,
            };
          });
        case PluginInstallLogEvent(requestId: final id) when id == requestId && event.text.isNotEmpty:
          _update(name, requestId, (j) {
            final log = j.log + event.text;
            return j.copyWith(log: log.length > _logLimit ? log.substring(log.length - _logLimit) : log);
          });
        default:
          break;
      }
    });
    final settleUsage = ref.read(usageStatsProvider.notifier).beginOperation(UsageOperation.pluginInstall);
    PluginInstallJob finish(PluginInstallJob Function(PluginInstallJob) change) {
      _update(name, requestId, change);
      final current = ref.mounted ? state[name] : null;
      final finished = current?.requestId == requestId ? current! : change(job);
      _settle(finished);
      settleUsage?.call(switch (finished.phase) {
        PluginInstallPhase.succeeded => UsageOutcome.ready,
        PluginInstallPhase.failed => UsageOutcome.failed,
        PluginInstallPhase.cancelled => UsageOutcome.cancelled,
        _ => UsageOutcome.unknown,
      });
      return finished;
    }

    try {
      if (job.request.localArchive) {
        final bundles = await client.listBundles();
        if (_cancelledQueued.remove(requestId) || generation != _generation || !ref.mounted) {
          return finish((j) => j.copyWith(phase: PluginInstallPhase.cancelled, failure: describeCancelled));
        }
        if (bundles.any((b) => b.name == name && (b.installed || b.availability != 'missing' || b.official))) {
          return finish(
            (j) => j.copyWith(
              phase: PluginInstallPhase.failed,
              failure: PluginFailure(
                PluginFailureKind.alreadyInstalled,
                appL10n.statePluginAlreadyInstalled,
                appL10n.statePluginUninstallFirst,
              ),
            ),
          );
        }
      }
      if (job.request.integrity case final expected?) {
        _update(name, requestId, (j) => j.copyWith(phase: PluginInstallPhase.verifying));
        final reported = await ref.read(npmIntegrityProvider)(name, expected.version);
        if (_cancelledQueued.remove(requestId) || generation != _generation || !ref.mounted) {
          return finish((j) => j.copyWith(phase: PluginInstallPhase.cancelled, failure: describeCancelled));
        }
        if (reported == null) {
          return finish(
            (j) => j.copyWith(
              phase: PluginInstallPhase.failed,
              failure: PluginFailure(
                PluginFailureKind.network,
                appL10n.marketVerificationUnavailableTitle,
                appL10n.marketVerificationUnavailableBody,
              ),
            ),
          );
        }
        if (reported != expected.integrity) {
          return finish(
            (j) => j.copyWith(
              phase: PluginInstallPhase.failed,
              failure: PluginFailure(
                PluginFailureKind.mismatch,
                appL10n.marketMismatchTitle,
                appL10n.marketMismatchMessage(expected.version),
                detail: 'pua.json  ${expected.integrity}\nnpm          $reported',
              ),
            ),
          );
        }
      }
      if (job.request.replaceInstalled) {
        _update(name, requestId, (j) => j.copyWith(phase: PluginInstallPhase.removing));
        final removed = await client.removeBundle(name);
        if (!removed.succeeded) {
          return finish(
            (j) => j.copyWith(
              phase: PluginInstallPhase.failed,
              result: removed,
              failure: describeOperationFailure(removed, isLocal: host.isLocal),
            ),
          );
        }
        if (_cancelledRemovals.remove(requestId)) {
          return finish(
            (j) => j.copyWith(
              phase: PluginInstallPhase.cancelled,
              result: removed,
              failure: PluginFailure(
                PluginFailureKind.cancelled,
                appL10n.statePluginInstallCancelled,
                appL10n.pluginsUninstalledNamed(job.request.title ?? name),
              ),
            ),
          );
        }
        if (_cancelledQueued.remove(requestId)) {
          return finish((j) => j.copyWith(phase: PluginInstallPhase.cancelled, failure: describeCancelled));
        }
      }
      _update(
        name,
        requestId,
        (j) => j.phase == PluginInstallPhase.cancelling ? j : j.copyWith(phase: PluginInstallPhase.installing),
      );
      PluginOperationResult result;
      try {
        result = await client.installBundle(
          job.request.spec,
          requestId: requestId,
          enabled: true,
          saveExact: true,
          registry: job.request.registry,
          approvedBuilds: job.request.approvedBuilds.isEmpty ? null : job.request.approvedBuilds,
        );
      } on DshException catch (error) {
        if (error is DshRemoteException) rethrow;
        result = await _recover(
          client,
          requestId,
          name,
          requireResult: job.request.localArchive || (host.isLocal && ref.read(operatingSystemProvider) == 'ohos'),
        );
      }
      if (result.succeeded) {
        if (!job.request.replaceInstalled && !job.request.finishesUpdate && !job.request.localArchive && ref.mounted) {
          unawaited(ref.read(marketEngagementProvider.notifier).reportInstall(pluginStatsTarget(name)));
        }
        return finish((j) => j.copyWith(phase: PluginInstallPhase.succeeded, result: result));
      }
      final failure = describeOperationFailure(result, isLocal: host.isLocal, published: job.request.published);
      return finish(
        (j) => j.copyWith(
          phase: failure.kind == PluginFailureKind.cancelled ? PluginInstallPhase.cancelled : PluginInstallPhase.failed,
          result: result,
          failure: failure,
        ),
      );
    } on Object catch (error) {
      return finish((j) => j.copyWith(phase: PluginInstallPhase.failed, failure: describePluginError(error)));
    } finally {
      _cancelledRemovals.remove(requestId);
      unawaited(events.cancel());
      if (generation == _generation && ref.mounted) {
        unawaited(ref.read(installedPluginsProvider.notifier).refresh().catchError((Object _) {}));
      }
    }
  }

  Future<PluginOperationResult> _recover(
    DshClient client,
    String requestId,
    String name, {
    required bool requireResult,
  }) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final result = await client.waitForInstall(requestId);
        if (result != null) return result;
        break;
      } on DshRemoteException {
        break;
      } on DshException {
        await Future<void>.delayed(Duration(seconds: 2 * (attempt + 1)));
      }
    }
    if (requireResult) throw const _InstallResultUnknown();
    try {
      final bundles = await client.listBundles();
      if (bundles.any((b) => b.name == name && b.installed)) {
        return PluginOperationResult(application: PluginApplication.applied, target: name, bundle: name);
      }
    } on DshException catch (_) {}
    throw const _InstallResultUnknown();
  }

  void _put(PluginInstallJob job) {
    if (!ref.mounted) return;
    state = {...state, job.request.name: job};
    _settle(job);
  }

  void _settle(PluginInstallJob job) {
    if (job.isActive) return;
    for (final waiter in _waiters.remove(job.requestId) ?? const <Completer<PluginInstallJob>>[]) {
      if (!waiter.isCompleted) waiter.complete(job);
    }
  }

  void _update(String name, String requestId, PluginInstallJob Function(PluginInstallJob) change) {
    if (!ref.mounted) return;
    final current = state[name];
    if (current == null || current.requestId != requestId) return;
    final next = change(current);
    state = {...state, name: next};
    _settle(next);
  }
}

final pluginInstallsProvider = NotifierProvider<PluginInstallsController, Map<String, PluginInstallJob>>(
  PluginInstallsController.new,
);
