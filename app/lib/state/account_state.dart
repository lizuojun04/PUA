library;

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show Brightness;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/l10n.dart';
import '../runtime/local_footprint.dart';
import '../runtime/runtime_bridge.dart';
import 'mobile_runtime.dart';
import '../runtime/runtime_state.dart';
import 'account_api.dart';
import 'connection_state.dart';
import 'read_list_epoch.dart';

export 'account_api.dart';


final accountApiProvider = Provider<AccountApi?>((ref) {
  final conn = ref.watch(localConnectionProvider).value;
  if (conn == null || !conn.isLocal) return null;
  final origin = loopbackCallbackOrigin(ref.read(localDshEndpointProvider)?.baseUrl);
  if (origin == null) return null;
  return DshAccountApi(conn.client, callbackOrigin: origin);
});

abstract interface class AccountBrowser {
  Future<bool> open(Uri url);
}

class SystemAccountBrowser implements AccountBrowser {
  const SystemAccountBrowser();

  @override
  Future<bool> open(Uri url) async {
    final modes = Platform.operatingSystem == 'ohos'
        ? const [LaunchMode.externalApplication]
        : const [LaunchMode.inAppBrowserView, LaunchMode.externalApplication];
    for (final mode in modes) {
      try {
        if (await launchUrl(url, mode: mode)) return true;
      } catch (_) {
      }
    }
    return false;
  }
}

final accountBrowserProvider = Provider<AccountBrowser>((ref) => const SystemAccountBrowser());

final accountEngineStarterProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    final phase = ref.read(localRuntimeProvider).status.phase;
    if (phase == RuntimePhase.installed || phase == RuntimePhase.error) {
      await ref.read(localRuntimeProvider.notifier).start();
    }
  };
});


enum AccountPhase {
  unknown,
  signedOut,
  signingIn,
  signedIn,

  unsupported,
}

enum SignInStage {
  preparing,

  waitingBrowser,

  finishing,
}

enum SignInFailureKind {
  offline,

  service,

  rejected,

  timeout,

  storage,

  engine,

  interrupted,

  unsupported,

  noRuntime,
}

class SignInFailure {
  const SignInFailure(this.kind);

  final SignInFailureKind kind;

  String get title => switch (kind) {
    SignInFailureKind.offline => appL10n.stateAccountUnreachable,
    SignInFailureKind.service => appL10n.stateAccountUnavailable,
    SignInFailureKind.rejected => appL10n.stateSignInIncomplete,
    SignInFailureKind.timeout => appL10n.stateSignInTimeout,
    SignInFailureKind.storage => appL10n.stateSignInSaveFailed,
    SignInFailureKind.engine => appL10n.stateEngineNotReady,
    SignInFailureKind.interrupted => appL10n.stateSignInInterrupted,
    SignInFailureKind.unsupported => appL10n.stateAccountUnsupported,
    SignInFailureKind.noRuntime => appL10n.localEnvSignInNeedsRuntime,
  };

  String get message => switch (kind) {
    SignInFailureKind.offline => appL10n.stateCheckPhoneNetwork,
    SignInFailureKind.service => appL10n.stateServiceUnavailableRetry,
    SignInFailureKind.rejected => appL10n.stateAuthorizationFailed,
    SignInFailureKind.timeout => appL10n.stateAuthorizationExpired,
    SignInFailureKind.storage => appL10n.stateRestartEngineRetry,
    SignInFailureKind.engine => appL10n.stateEngineStartingRetry,
    SignInFailureKind.interrupted => appL10n.stateEngineDisconnectedSignIn,
    SignInFailureKind.unsupported => appL10n.stateUpdateRuntimeOrKey,
    SignInFailureKind.noRuntime => appL10n.localEnvSignInInstallFirst,
  };

  static SignInFailure fromCode(SignInErrorCode? code) => SignInFailure(switch (code) {
    SignInErrorCode.noResponse => SignInFailureKind.offline,
    SignInErrorCode.network => SignInFailureKind.service,
    SignInErrorCode.expired => SignInFailureKind.timeout,
    SignInErrorCode.storage => SignInFailureKind.storage,
    _ => SignInFailureKind.rejected,
  });
}

enum SignInResult { success, cancelled, failed }

enum BrowserHint {
  none,

  notOpened,

  returned,
}

class AccountState {
  const AccountState({
    this.phase = AccountPhase.unknown,
    this.stage,
    this.attemptId,
    this.authorizeUrl,
    this.expiresAt,
    this.browserHint = BrowserHint.none,
    this.profile,
    this.profileFailed = false,
    this.links,
    this.failure,
    this.connected = false,
  });

  final AccountPhase phase;
  final SignInStage? stage;
  final String? attemptId;
  final String? authorizeUrl;
  final DateTime? expiresAt;
  final BrowserHint browserHint;

  final AccountProfile? profile;
  final bool profileFailed;

  final AccountLinks? links;

  final SignInFailure? failure;

  final bool connected;

  bool get signedIn => phase == AccountPhase.signedIn;
  bool get signingIn => phase == AccountPhase.signingIn;

  AccountState copyWith({
    AccountPhase? phase,
    SignInStage? stage,
    String? attemptId,
    String? authorizeUrl,
    DateTime? expiresAt,
    BrowserHint? browserHint,
    AccountProfile? profile,
    bool? profileFailed,
    AccountLinks? links,
    SignInFailure? failure,
    bool? connected,
    bool clearAttempt = false,
    bool clearProfile = false,
    bool clearFailure = false,
  }) => AccountState(
    phase: phase ?? this.phase,
    stage: clearAttempt ? stage : (stage ?? this.stage),
    attemptId: clearAttempt ? attemptId : (attemptId ?? this.attemptId),
    authorizeUrl: clearAttempt ? authorizeUrl : (authorizeUrl ?? this.authorizeUrl),
    expiresAt: clearAttempt ? expiresAt : (expiresAt ?? this.expiresAt),
    browserHint: browserHint ?? (clearAttempt ? BrowserHint.none : this.browserHint),
    profile: clearProfile ? profile : (profile ?? this.profile),
    profileFailed: profileFailed ?? (clearProfile ? false : this.profileFailed),
    links: links ?? this.links,
    failure: clearFailure ? failure : (failure ?? this.failure),
    connected: connected ?? this.connected,
  );
}


class _Run {
  final completer = Completer<SignInResult>();

  bool preparing = true;
  bool cancelled = false;
  String? attemptId;
  SignInPhase? phase;
  String? openedUrl;
  Timer? deadline;
}

class AccountController extends Notifier<AccountState> {
  static const engineWait = Duration(seconds: 90);

  static const returnGrace = Duration(milliseconds: 1500);

  static const fallbackAttemptTimeout = Duration(minutes: 11);

  AccountApi? _api;
  StreamSubscription<AccountView>? _sub;
  StreamSubscription<DshConnectionState>? _muxSub;
  MuxGeneration? _muxGeneration;
  MuxGeneration? _viewMuxGeneration;
  Timer? _retry;
  int _retryDelay = 2;
  bool _built = false;
  _Run? _run;
  Completer<AccountApi>? _apiWaiter;
  Brightness? _theme;
  Timer? _returnTimer;
  int _profileGeneration = 0;
  int _apiGeneration = 0;
  int? _viewGeneration;
  int? _profileIdentityGeneration;

  bool get readListIdentityKnown {
    if (_viewGeneration == null ||
        state.phase == AccountPhase.signedIn &&
            (_profileIdentityGeneration != _viewGeneration || state.profile?.id?.isNotEmpty != true)) {
      return false;
    }
    final api = _api;
    if (api is DshAccountApi && _viewMuxGeneration?.number != api.client.mux.lastReadyGenerationNumber) {
      return false;
    }
    final current = api is DshAccountApi ? api.client.mux.generation : null;
    return current == null || _viewGeneration == _apiGeneration && identical(_viewMuxGeneration, current);
  }

  bool readListIdentityFor(DshClient client) =>
      readListIdentityKnown && _api is DshAccountApi && identical((_api! as DshAccountApi).client, client);

  bool _scopeCurrent(AccountApi api, int generation) =>
      ref.mounted &&
      identical(api, _api) &&
      generation == _apiGeneration &&
      (api is! DshAccountApi || _muxGeneration != null && identical(api.client.mux.generation, _muxGeneration));

  bool get _connected => _api != null && (_api is! DshAccountApi || _muxGeneration != null);

  @override
  AccountState build() {
    _built = false;
    ref.onDispose(_dispose);
    ref.listen<AccountApi?>(accountApiProvider, (_, next) => _attach(next), fireImmediately: true);
    _built = true;
    return AccountState(connected: _connected);
  }


  Future<SignInResult> signIn({Brightness? brightness}) {
    if (state.signedIn) return Future.value(SignInResult.success);
    if (state.phase == AccountPhase.unsupported) return Future.value(SignInResult.failed);
    if (brightness != null) _theme = brightness;
    if (_run case final run?) {
      unawaited(reopenBrowser());
      return run.completer.future;
    }
    final run = _run = _Run();
    ref.read(readListCredentialEpochProvider.notifier).advance();
    _set(
      state.copyWith(
        phase: AccountPhase.signingIn,
        stage: SignInStage.preparing,
        clearAttempt: true,
        clearFailure: true,
        clearProfile: true,
      ),
    );
    unawaited(_start(run));
    return run.completer.future;
  }

  Future<void> cancel() async {
    final run = _run;
    if (run == null) return;
    run.cancelled = true;
    if (_apiWaiter case final waiter? when !waiter.isCompleted) {
      _apiWaiter = null;
      waiter.completeError(const _Cancelled());
    }
    final api = _api;
    final generation = _apiGeneration;
    final id = run.attemptId;
    if (api != null && id != null && _scopeCurrent(api, generation)) {
      try {
        final view = await api.cancelSignIn(id);
        if (identical(_run, run)) _onView(view, api, generation);
      } catch (_) {
      }
      if (!_scopeCurrent(api, generation)) return;
    }
    if (identical(_run, run)) _settle(run, SignInResult.cancelled);
  }

  Future<void> reopenBrowser() async {
    final url = state.authorizeUrl;
    final run = _run;
    if (url == null || run == null) return;
    await _openBrowser(run, url);
  }

  void noteAppResumed() {
    if (!state.signingIn || state.stage != SignInStage.waitingBrowser || _run?.openedUrl == null) return;
    _returnTimer?.cancel();
    _returnTimer = Timer(returnGrace, () {
      if (ref.mounted && state.signingIn && state.stage == SignInStage.waitingBrowser) {
        _set(state.copyWith(browserHint: BrowserHint.returned));
      }
    });
  }

  void dismissFailure() {
    if (state.failure != null) _set(state.copyWith(clearFailure: true));
  }

  Future<void> signOut() async {
    final api = _api;
    final generation = _apiGeneration;
    if (api == null || !_scopeCurrent(api, generation)) throw StateError(appL10n.stateEngineDisconnected);
    ref.read(readListCredentialEpochProvider.notifier).advance();
    _onView(await api.signOut(), api, generation);
  }

  Future<bool?> hasRunningAccountTasks() async {
    try {
      return await _api?.hasRunningAccountTasks();
    } catch (_) {
      return null;
    }
  }

  Future<AccountBalance?> balance() async {
    final api = _api;
    if (api == null || !state.signedIn) return null;
    return api.getBalance();
  }

  Future<void> refreshProfile() async {
    final api = _api;
    final apiGeneration = _apiGeneration;
    if (api == null || !state.signedIn || _viewGeneration != apiGeneration || !_scopeCurrent(api, apiGeneration)) {
      return;
    }
    final generation = ++_profileGeneration;
    try {
      final profile = await api.getProfile();
      if (generation != _profileGeneration || !_scopeCurrent(api, apiGeneration) || !state.signedIn) {
        return;
      }
      _profileIdentityGeneration = profile == null ? null : apiGeneration;
      _set(state.copyWith(profile: profile, profileFailed: profile == null));
    } catch (_) {
      if (generation != _profileGeneration || !_scopeCurrent(api, apiGeneration) || !state.signedIn) {
        return;
      }
      _set(state.copyWith(profileFailed: true));
    }
  }


  void _attach(AccountApi? api) {
    if (identical(api, _api)) return;
    final previous = _api;
    if (api == null &&
        previous is DshAccountApi &&
        _viewMuxGeneration?.number != previous.client.mux.lastReadyGenerationNumber) {
      _viewGeneration = null;
      _profileIdentityGeneration = null;
      _viewMuxGeneration = null;
    }
    _sub?.cancel();
    _sub = null;
    _muxSub?.cancel();
    _muxSub = null;
    _muxGeneration = null;
    _retry?.cancel();
    _api = api;
    _apiGeneration++;
    _profileGeneration++;
    if (api == null) {
      if (!_built) return;
      final run = _run;
      if (run != null && !run.preparing) {
        _fail(run, const SignInFailure(SignInFailureKind.interrupted));
        return;
      }
      _set(state.copyWith(connected: false, phase: state.signingIn ? AccountPhase.unknown : null));
      return;
    }
    _viewGeneration = null;
    _profileIdentityGeneration = null;
    _viewMuxGeneration = null;
    _retryDelay = 2;
    if (api is DshAccountApi) {
      _muxSub = api.client.mux.states.listen(
        (next) => _observeMux(api, readyEvent: next == DshConnectionState.connected),
      );
      _observeMux(api);
      if (_muxGeneration == null) unawaited(_awaitMux(api, _apiGeneration));
    } else {
      _subscribe(api);
    }
    if (_apiWaiter case final waiter? when !waiter.isCompleted) {
      _apiWaiter = null;
      waiter.complete(api);
    }
    if (_built) _set(state.copyWith(connected: _connected));
  }

  Future<void> _awaitMux(DshAccountApi api, int generation) async {
    try {
      await api.client.mux.ready();
      if (ref.mounted && identical(api, _api) && generation == _apiGeneration) _observeMux(api);
    } on Object catch (_) {}
  }

  void _observeMux(DshAccountApi api, {bool readyEvent = false}) {
    if (!ref.mounted || !identical(api, _api)) return;
    final current = api.client.mux.generation;
    final lostReady = readyEvent && current == null;
    if (!lostReady && identical(current, _muxGeneration)) return;
    _sub?.cancel();
    _sub = null;
    _retry?.cancel();
    _muxGeneration = current;
    _apiGeneration++;
    _profileGeneration++;
    if (current != null || lostReady) {
      _viewGeneration = null;
      _profileIdentityGeneration = null;
      _viewMuxGeneration = null;
    }
    if (current != null) {
      _retryDelay = 2;
      _subscribe(api);
    }
    if (_built) _set(state.copyWith(connected: current != null));
  }

  void _subscribe(AccountApi api) {
    final generation = _apiGeneration;
    _sub = api.watch().listen(
      (view) {
        if (!_scopeCurrent(api, generation)) return;
        _retryDelay = 2;
        _onView(view, api, generation);
      },
      onError: (Object error) {
        if (_scopeCurrent(api, generation)) unawaited(_recover(api));
      },
      onDone: () {
        if (_scopeCurrent(api, generation)) _scheduleResubscribe(api);
      },
      cancelOnError: true,
    );
  }

  Future<void> _recover(AccountApi api) async {
    final generation = _apiGeneration;
    try {
      final view = await api.getState();
      _onView(view, api, generation);
    } on DshHttpException catch (e) {
      if (e.statusCode == 404 && _scopeCurrent(api, generation)) {
        _viewGeneration = generation;
        _viewMuxGeneration = _muxGeneration;
        _set(state.copyWith(phase: AccountPhase.unsupported, clearAttempt: true));
        if (_run case final run?) _fail(run, const SignInFailure(SignInFailureKind.unsupported));
        return;
      }
    } catch (_) {}
    if (_scopeCurrent(api, generation)) _scheduleResubscribe(api);
  }

  void _scheduleResubscribe(AccountApi api) {
    _retry?.cancel();
    final generation = _apiGeneration;
    final delay = Duration(seconds: _retryDelay);
    _retryDelay = (_retryDelay * 2).clamp(2, 30);
    _retry = Timer(delay, () {
      if (_scopeCurrent(api, generation)) _subscribe(api);
    });
  }

  Future<AccountApi> _waitForApi() {
    if (_api case final api?) return Future.value(api);
    final waiter = _apiWaiter ??= Completer<AccountApi>();
    return waiter.future.timeout(engineWait);
  }


  Future<void> _start(_Run run) async {
    if (ref.exists(localRuntimeProvider) && ref.read(localRuntimeProvider).status.runtimeMissing) {
      _fail(run, const SignInFailure(SignInFailureKind.noRuntime));
      return;
    }
    try {
      await ref.read(accountEngineStarterProvider)();
    } catch (_) {
    }
    final AccountApi api;
    try {
      api = await _waitForApi();
    } on _Cancelled {
      return;
    } on TimeoutException {
      _fail(run, const SignInFailure(SignInFailureKind.engine));
      return;
    }
    if (!ref.mounted || !identical(_run, run)) return;
    if (api is DshAccountApi) {
      try {
        await api.client.mux.ready().timeout(engineWait);
      } on Object catch (error) {
        if (ref.mounted && identical(api, _api)) _fail(run, _classify(error));
        return;
      }
      if (!ref.mounted || !identical(api, _api) || !identical(_run, run)) return;
      _observeMux(api);
    }
    final generation = _apiGeneration;
    if (!_scopeCurrent(api, generation)) return;
    final AccountView view;
    try {
      view = await api.startSignIn();
    } catch (error) {
      if (_scopeCurrent(api, generation)) _fail(run, _classify(error));
      return;
    }
    run.preparing = false;
    final attempt = view.attempt;
    if (!_scopeCurrent(api, generation) || !identical(_run, run)) {
      if (_scopeCurrent(api, generation) && attempt != null && attempt.phase.isActive && !view.signedIn) {
        unawaited(api.cancelSignIn(attempt.id).then<void>((_) {}, onError: (_) {}));
      }
      return;
    }
    if (attempt == null && !view.signedIn) {
      _fail(run, const SignInFailure(SignInFailureKind.rejected));
      return;
    }
    run.attemptId ??= attempt?.id;
    _armDeadline(run, attempt?.expiresAt);
    _onView(view, api, generation);
    if (!identical(_run, run)) return;
    try {
      final latest = await api.getState();
      if (!identical(_run, run) || !_scopeCurrent(api, generation)) return;
      _onView(latest, api, generation);
      if (identical(_run, run) && !latest.signedIn && latest.attempt?.id != run.attemptId) {
        _settle(run, SignInResult.cancelled);
      }
    } catch (_) {}
  }

  void _onView(AccountView view, AccountApi api, int generation) {
    if (!_scopeCurrent(api, generation)) return;
    final prev = state;
    final run = _run;
    final attempt = view.attempt;
    if (run != null && attempt != null && attempt.phase.isActive && run.attemptId != attempt.id) {
      run
        ..attemptId = attempt.id
        ..phase = null;
    }
    final own = run != null && attempt != null && attempt.id == run.attemptId;
    if (own && !view.signedIn && run.phase != null && attempt.phase.index < run.phase!.index) {
      return;
    }
    if (own) run.phase = attempt.phase;
    _viewGeneration = generation;
    _viewMuxGeneration = _muxGeneration;
    final next = prev.copyWith(links: view.links, connected: true);
    if (view.credentialsChanged) _statusChanged();

    if (view.signedIn) {
      _profileIdentityGeneration = null;
      _set(next.copyWith(phase: AccountPhase.signedIn, clearAttempt: true, clearFailure: true));
      if (prev.phase != AccountPhase.signedIn && !view.credentialsChanged) {
        _statusChanged();
      }
      unawaited(refreshProfile());
      if (run != null) {
        final api = _api;
        _finish(run, SignInResult.success);
        if (api != null) unawaited(_afterSignIn(api, generation));
      }
      return;
    }

    if (attempt != null && attempt.phase.isActive) {
      final stage = switch (attempt.phase) {
        SignInPhase.initializing => SignInStage.preparing,
        SignInPhase.waitingBrowser => SignInStage.waitingBrowser,
        _ => SignInStage.finishing,
      };
      final waiting = stage == SignInStage.waitingBrowser;
      _set(
        next.copyWith(
          phase: AccountPhase.signingIn,
          stage: stage,
          attemptId: attempt.id,
          authorizeUrl: attempt.authorizeUrl ?? prev.authorizeUrl,
          expiresAt: attempt.expiresAt,
          browserHint: waiting ? null : BrowserHint.none,
          clearProfile: true,
        ),
      );
      if (prev.phase == AccountPhase.signedIn && !view.credentialsChanged) _statusChanged();
      final url = attempt.authorizeUrl;
      if (own && waiting && url != null && url != run.openedUrl) {
        _armDeadline(run, attempt.expiresAt);
        unawaited(_openBrowser(run, url));
      }
      return;
    }

    if (run != null) {
      if (!own) return;
      final failed = attempt.phase == SignInPhase.failed || attempt.phase == SignInPhase.expired;
      _set(
        next.copyWith(
          phase: AccountPhase.signedOut,
          clearAttempt: true,
          clearProfile: true,
          failure: failed ? SignInFailure.fromCode(attempt.errorCode) : null,
        ),
      );
      _finish(run, failed ? SignInResult.failed : SignInResult.cancelled);
      return;
    }
    _set(next.copyWith(phase: AccountPhase.signedOut, clearAttempt: true, clearProfile: true));
    if (prev.phase == AccountPhase.signedIn && !view.credentialsChanged) _statusChanged();
  }

  Future<void> _openBrowser(_Run run, String url) async {
    run.openedUrl = url;
    var uri = Uri.tryParse(url);
    if (uri == null) return;
    if (_theme case final theme?) {
      uri = uri.replace(
        queryParameters: {...uri.queryParameters, 'theme': theme == Brightness.dark ? 'dark' : 'light'},
      );
    }
    bool opened;
    try {
      opened = await ref.read(accountBrowserProvider).open(uri);
    } catch (_) {
      opened = false;
    }
    if (!ref.mounted || !identical(_run, run) || !state.signingIn) return;
    _set(state.copyWith(browserHint: opened ? BrowserHint.none : BrowserHint.notOpened));
  }

  Future<void> _afterSignIn(AccountApi api, int generation) async {
    try {
      await api.initializeDefaultModel();
    } catch (_) {
    }
    if (_scopeCurrent(api, generation)) ref.read(readListCredentialEpochProvider.notifier).advance();
  }

  void _statusChanged() => ref.read(readListCredentialEpochProvider.notifier).advance();

  void _armDeadline(_Run run, DateTime? expiresAt) {
    run.deadline?.cancel();
    final wait = expiresAt == null
        ? fallbackAttemptTimeout
        : expiresAt.difference(DateTime.now()) + const Duration(seconds: 15);
    run.deadline = Timer(wait.isNegative ? Duration.zero : wait, () => unawaited(_onDeadline(run)));
  }

  Future<void> _onDeadline(_Run run) async {
    final api = _api;
    final generation = _apiGeneration;
    if (!identical(_run, run) || !ref.mounted) return;
    if (api != null && _scopeCurrent(api, generation)) {
      try {
        _onView(await api.getState(), api, generation);
      } catch (_) {}
    }
    if (!identical(_run, run) ||
        !ref.mounted ||
        generation != _apiGeneration ||
        !identical(api, _api) ||
        api != null && !_scopeCurrent(api, generation)) {
      return;
    }
    if (api != null && run.attemptId != null) {
      unawaited(api.cancelSignIn(run.attemptId!).then<void>((_) {}, onError: (_) {}));
    }
    _fail(run, const SignInFailure(SignInFailureKind.timeout));
  }

  void _fail(_Run run, SignInFailure failure) {
    if (!ref.mounted || !identical(_run, run)) return;
    _set(
      state.copyWith(
        phase: AccountPhase.signedOut,
        clearAttempt: true,
        clearProfile: true,
        failure: failure,
        connected: _connected,
      ),
    );
    _finish(run, SignInResult.failed);
  }

  void _settle(_Run run, SignInResult result) {
    if (!ref.mounted || !identical(_run, run)) return;
    if (!state.signedIn) _set(state.copyWith(phase: AccountPhase.signedOut, clearAttempt: true));
    _finish(run, result);
  }

  void _finish(_Run run, SignInResult result) {
    run.deadline?.cancel();
    _returnTimer?.cancel();
    if (identical(_run, run)) _run = null;
    if (!run.completer.isCompleted) run.completer.complete(result);
  }

  SignInFailure _classify(Object error) => switch (error) {
    DshRemoteException(:final message) when message.startsWith('account: ') => SignInFailure.fromCode(
      SignInErrorCode.fromWire(message.substring('account: '.length).trim()),
    ),
    DshHttpException(statusCode: 404) => const SignInFailure(SignInFailureKind.unsupported),
    DshRemoteException() => const SignInFailure(SignInFailureKind.rejected),
    _ => const SignInFailure(SignInFailureKind.engine),
  };

  void _set(AccountState next) {
    if (ref.mounted) state = next;
  }

  void _dispose() {
    _api = null;
    _apiGeneration++;
    _profileGeneration++;
    _viewGeneration = null;
    _profileIdentityGeneration = null;
    _viewMuxGeneration = null;
    _muxGeneration = null;
    _sub?.cancel();
    _muxSub?.cancel();
    _retry?.cancel();
    _returnTimer?.cancel();
    final run = _run;
    _run = null;
    if (run != null) {
      run.deadline?.cancel();
      if (!run.completer.isCompleted) run.completer.complete(SignInResult.cancelled);
    }
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}

final accountProvider = NotifierProvider<AccountController, AccountState>(AccountController.new);

final accountBalanceProvider = FutureProvider.autoDispose<AccountBalance?>(
  (ref) async {
    final ready = ref.watch(accountProvider.select((s) => s.signedIn && s.connected));
    if (!ready) return null;
    return ref.read(accountProvider.notifier).balance();
  },
  retry: (_, _) => null,
);
