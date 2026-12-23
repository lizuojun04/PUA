import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../launch/launch_state.dart';
import '../../launch/startup_trace.dart';
import '../../runtime/local_footprint.dart';
import '../../desktop/platform.dart';
import '../../desktop/ui/desktop_layout_state.dart';
import '../../desktop/ui/desktop_startup.dart';
import '../../desktop/window.dart';
import '../../diagnostics/diagnostics_publish.dart';
import '../../diagnostics/automatic_diagnostics.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../share_code/guest_fs.dart';
import '../../state/android_features.dart';
import '../../state/engine_control.dart';
import '../../state/hosts_state.dart';
import '../../state/notify_state.dart';
import '../../state/ohos_linux_state.dart';
import '../../state/onboarding_state.dart';
import '../../state/settings_state.dart';
import '../../state/ui_mode_state.dart';
import '../../ui_config/ui_skill.dart';
import '../../usage/usage_stats.dart';
import '../common/usage_privacy_notice.dart';
import '../onboarding/onboarding_flow.dart';
import '../onboarding/setup_progress.dart';
import '../remote/remote_screen.dart';
import '../theme/theme.dart';
import '../web/mode_home.dart';
import 'brand_mark.dart';
import 'usage_upgrade_notice.dart';

OnboardingStep? initialOnboardingStep({
  required RuntimeStatus status,
  required bool hasApiKey,
  required OnboardingPrefs prefs,
  bool hasCustomProvider = false,
}) {
  if (isDesktop) return null;
  final installedCurrent = status.installedVersion != null && status.installedVersion == status.bundledVersion;
  final needsRuntime = switch (status.phase) {
    RuntimePhase.notInstalled || RuntimePhase.installing => true,
    RuntimePhase.error => !installedCurrent,
    _ => false,
  };
  final freshWelcome =
      needsRuntime && !prefs.localDeclined && prefs.setupStep == null && runtimeStepAsks(status) && !prefs.welcomeSeen;
  if (freshWelcome) return OnboardingStep.welcome;
  if (!prefs.officialChannelsSeen && status.phase != RuntimePhase.installing) {
    return OnboardingStep.officialChannels;
  }
  if (prefs.setupStep case final resume?
      when !prefs.localDeclined && (installedCurrent || status.installedVersion == null)) {
    final connected = hasApiKey || hasCustomProvider || prefs.keySkipped;
    return switch (resume) {
      SetupStep.slim => OnboardingStep.slim,
      SetupStep.appearance => OnboardingStep.appearance,
      SetupStep.access => OnboardingStep.access,
      SetupStep.connect when !connected => OnboardingStep.apiKey,
      _ => needsRuntime ? OnboardingStep.finishing : null,
    };
  }
  if (needsRuntime) {
    if (status.phase == RuntimePhase.installing) return OnboardingStep.runtime;
    if (prefs.localDeclined) return null;
    return OnboardingStep.runtime;
  }
  if (!hasApiKey && !hasCustomProvider && !prefs.keySkipped) return OnboardingStep.apiKey;
  return null;
}

bool runtimeStepAsks(RuntimeStatus status) =>
    status.installedVersion == null && status.phase != RuntimePhase.installing;

class RootGate extends ConsumerStatefulWidget {
  const RootGate({super.key, this.home});

  @visibleForTesting
  final Widget? home;

  @override
  ConsumerState<RootGate> createState() => _RootGateState();
}

class _RootGateState extends ConsumerState<RootGate> {
  bool _decided = false;

  bool _publishedDiagnostics = false;
  bool _launchReady = false;
  OnboardingStep? _step;
  bool _autoStartDone = false;
  void Function(UsageOutcome, {UsageOperation? actual})? _setupUsage;

  void _observeSetup(UsageOperation kind) {
    _setupUsage?.call(UsageOutcome.unknown);
    _setupUsage = ref.read(usageStatsProvider.notifier).beginOperation(kind);
  }

  bool _chooseRuntime = false;

  bool _pickingRemote = false;

  bool _beside = false;

  bool _besideEngine = false;

  ProviderContainer get _container => ProviderScope.containerOf(context, listen: false);

  StreamSubscription<void>? _pairRequests;

  @override
  void initState() {
    super.initState();
    if (!isDesktop) return;
    void showDevices() => ref.read(desktopSectionProvider.notifier).show(DesktopSection.devices);
    _pairRequests = DesktopWindow.instance.onPairRequested.listen((_) => showDevices());
    if (DesktopWindow.instance.consumePairRequest()) showDevices();
  }

  @override
  void dispose() {
    unawaited(_pairRequests?.cancel());
    super.dispose();
  }

  void _goTo(OnboardingStep? step) {
    if (!mounted) return;
    if (step == null) {
      _setupUsage?.call(UsageOutcome.ready);
      _setupUsage = null;
    }
    setState(() => _step = step);
  }

  void _afterOfficialChannels() {
    unawaited(_prefs.markOfficialChannelsSeen());
    final settings = ref.read(settingsProvider);
    final status = ref.read(localRuntimeProvider).status;
    final prefs = ref.read(onboardingPrefsProvider).copyWith(officialChannelsSeen: true);
    _chooseRuntime = runtimeStepAsks(status);
    final next = initialOnboardingStep(
      status: status,
      hasApiKey: settings.hasApiKey,
      hasCustomProvider: settings.customProviderIds.isNotEmpty,
      prefs: prefs,
    );
    if (_chooseRuntime && next != null) ref.read(localFootprintProvider);
    _goTo(next);
    if (prefs.setupStep != null) _resumeBeside(prefs.setupStep, status);
  }

  void _afterRuntime() {
    _autoStartDone = true;
    unawaited(EngineControl.ensureStarted(_container));
    final settings = ref.read(settingsProvider);
    final prefs = ref.read(onboardingPrefsProvider);
    _goTo(settings.hasModelAccess || prefs.keySkipped ? null : OnboardingStep.apiKey);
  }

  void _afterKey() {
    if (_beside) return _finishBeside();
    _autoStartDone = true;
    unawaited(EngineControl.ensureStarted(_container));
    _goTo(null);
  }


  OnboardingPrefsController get _prefs => ref.read(onboardingPrefsProvider.notifier);

  void _startUnpack() {
    ref.read(installEtaProvider);
    unawaited(ref.read(runtimeInstallProvider.notifier).install());
    unawaited(ref.read(notifyChannelProvider).status().then<void>((_) {}, onError: (_) {}));
  }

  void _startEngineBeside() {
    if (_besideEngine) return;
    _besideEngine = true;
    _autoStartDone = true;
    unawaited(EngineControl.ensureStarted(_container));
  }

  void _chooseLocal() {
    _observeSetup(UsageOperation.onboardingLocal);
    _beside = true;
    unawaited(_prefs.setSetupStep(SetupStep.slim));
    _startUnpack();
    _goTo(OnboardingStep.slim);
    unawaited(showUsagePrivacyNotice(context, platform: ref.read(operatingSystemProvider)));
  }

  void _afterSlim() {
    if (!_beside) return _goTo(null);
    unawaited(_prefs.setSetupStep(SetupStep.appearance));
    _goTo(OnboardingStep.appearance);
  }

  void _afterAppearance() {
    unawaited(_prefs.setSetupStep(SetupStep.access));
    _goTo(OnboardingStep.access);
  }

  void _afterAccess() {
    final connected = ref.read(settingsProvider).hasModelAccess || ref.read(onboardingPrefsProvider).keySkipped;
    if (connected) return _finishBeside();
    unawaited(_prefs.setSetupStep(SetupStep.connect));
    _goTo(OnboardingStep.apiKey);
  }

  void _finishBeside() {
    if (ref.read(setupRuntimeProvider) != SetupRuntime.ready) {
      unawaited(_prefs.setSetupStep(SetupStep.finishing));
      _goTo(OnboardingStep.finishing);
      return;
    }
    _startEngineBeside();
    _leaveBeside();
    _goTo(null);
  }

  void _afterFinishing() {
    _startEngineBeside();
    _leaveBeside();
    final settings = ref.read(settingsProvider);
    final prefs = ref.read(onboardingPrefsProvider);
    _goTo(settings.hasModelAccess || prefs.keySkipped ? null : OnboardingStep.apiKey);
  }

  void _leaveBeside() {
    _beside = false;
    unawaited(_prefs.setSetupStep(null));
  }

  Future<void> _useRemote() async {
    if (_pickingRemote) return;
    final fromChoice = _chooseRuntime && !_beside && _step == OnboardingStep.runtime;
    _pickingRemote = true;
    _observeSetup(UsageOperation.onboardingRemote);
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RemoteScreen()));
    } finally {
      _pickingRemote = false;
    }
    if (!mounted || ref.read(activeHostProvider).isLocal) {
      _setupUsage?.call(UsageOutcome.cancelled);
      _setupUsage = null;
      return;
    }
    if (_beside) _leaveBeside();
    await ref.read(onboardingPrefsProvider.notifier).setLocalDeclined(true);
    unawaited(ref.read(notifyChannelProvider).status().then<void>((_) {}, onError: (_) {}));
    _autoStartDone = true;
    _goTo(fromChoice ? OnboardingStep.slim : null);
  }

  void _publishDiagnostics() {
    if (_publishedDiagnostics || Platform.environment.containsKey('FLUTTER_TEST')) return;
    _publishedDiagnostics = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(diagnosticsPublisherProvider).publish());
    });
  }

  void _maybeAutoStart() {
    if (_autoStartDone) return;
    _autoStartDone = true;
    final settings = ref.read(settingsProvider);
    if (!settings.autoStartLocal) return;
    final status = ref.read(localRuntimeProvider).status;
    if (EngineControl.startsAtLaunch(status)) {
      unawaited(ref.read(localRuntimeProvider.notifier).start());
    }
  }

  void _resumeBeside(SetupStep? saved, RuntimeStatus status) {
    if (saved == null) return;
    _beside = switch (_step) {
      OnboardingStep.slim ||
      OnboardingStep.appearance ||
      OnboardingStep.access ||
      OnboardingStep.apiKey ||
      OnboardingStep.finishing => true,
      _ => false,
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_beside) return unawaited(_prefs.setSetupStep(null));
      switch (setupRuntimeOf(status)) {
        case SetupRuntime.absent:
          _startUnpack();
        case SetupRuntime.ready when _step != OnboardingStep.finishing:
          _startEngineBeside();
        case _:
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(automaticDiagnosticsProvider);
    final settingsLoaded = ref.watch(settingsProvider.select((s) => s.loaded));
    final runtimeLoaded = ref.watch(localRuntimeProvider.select((s) => s.loaded));
    final prefsLoaded = ref.watch(onboardingPrefsProvider.select((p) => p.loaded));
    final uiModeLoaded = widget.home != null || ref.watch(uiModeProvider.select((m) => m.loaded));
    ref.read(activeHostProvider);

    ref.listen(localRuntimeProvider.select((s) => s.status.phase), (prev, next) {
      if (_decided &&
          _step == null &&
          next == RuntimePhase.notInstalled &&
          prev != RuntimePhase.notInstalled &&
          !ref.read(onboardingPrefsProvider).localDeclined) {
        _chooseRuntime = false;
        _goTo(OnboardingStep.runtime);
      }
    });
    ref.listen(setupRuntimeProvider, (prev, next) {
      if (_beside && next == SetupRuntime.ready && prev != SetupRuntime.ready && _step != OnboardingStep.finishing) {
        _startEngineBeside();
      }
    });
    ref.listen(uiSkillAutoInstallProvider, (_, _) {});
    ref.listen(localRuntimeProvider.select((s) => s.status.installedVersion), (prev, next) {
      if (prev != next) ref.invalidate(guestFsProvider);
    });
    ref.listen(localRuntimeProvider.select((s) => s.status.phase), (_, next) {
      if (next == RuntimePhase.running) {
        _publishDiagnostics();
        if (ref.read(operatingSystemProvider) == 'ohos') unawaited(ref.read(ohosLinuxProvider.notifier).restore());
      } else {
        _publishedDiagnostics = false;
      }
    });
    if (!_publishedDiagnostics && ref.read(localRuntimeProvider).status.phase == RuntimePhase.running) {
      _publishDiagnostics();
    }

    final Widget child;
    final desktopReady = !isDesktop || ref.watch(desktopFirstRunDoneProvider.select((done) => done != null));
    final loaded = settingsLoaded && runtimeLoaded && prefsLoaded && desktopReady;
    final RuntimeStatus? runtimeStatus = !_decided && loaded ? ref.read(localRuntimeProvider).status : null;
    final OnboardingPrefs? onboardingPrefs = !_decided && loaded ? ref.read(onboardingPrefsProvider) : null;
    final pendingStep = _decided
        ? _step
        : (loaded
              ? () {
                  final settings = ref.read(settingsProvider);
                  return initialOnboardingStep(
                    status: runtimeStatus!,
                    hasApiKey: settings.hasApiKey,
                    hasCustomProvider: settings.customProviderIds.isNotEmpty,
                    prefs: onboardingPrefs!,
                  );
                }()
              : null);
    final waitingUiMode = pendingStep == null && !uiModeLoaded;
    if (!loaded || waitingUiMode) {
      StartupTrace.mark(
        'waiting: settings $settingsLoaded, engine $runtimeLoaded, setup $prefsLoaded, uiMode $uiModeLoaded',
      );
      child = const _Splash();
    } else {
      if (!_decided) {
        _decided = true;
        _step = pendingStep;
        _chooseRuntime = runtimeStepAsks(runtimeStatus!);
        if (_chooseRuntime && _step != null) ref.read(localFootprintProvider);
        if (_step != OnboardingStep.officialChannels) {
          _resumeBeside(onboardingPrefs!.setupStep, runtimeStatus);
        }
      }
      if (_step case final step?) {
        child = OnboardingFlow(
          step: step,
          chooseRuntime: _chooseRuntime,
          beside: _beside,
          onLocal: _chooseRuntime ? _chooseLocal : null,
          onSlimDone: _afterSlim,
          onAppearanceDone: _afterAppearance,
          onAccessDone: _afterAccess,
          onFinished: _afterFinishing,
          onRemote: _useRemote,
          onWelcomeDone: () {
            unawaited(ref.read(onboardingPrefsProvider.notifier).markWelcomeSeen());
            _chooseRuntime = runtimeStepAsks(ref.read(localRuntimeProvider).status);
            final seen = ref.read(onboardingPrefsProvider).officialChannelsSeen;
            _goTo(seen ? OnboardingStep.runtime : OnboardingStep.officialChannels);
          },
          onOfficialChannelsDone: _afterOfficialChannels,
          onRuntimeDone: _afterRuntime,
          onKeyDone: _afterKey,
        );
      } else {
        if (!_autoStartDone) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _maybeAutoStart();
          });
        }
        child = UsageUpgradeNotice(child: widget.home ?? const ModeHome());
      }
    }
    if (child is! _Splash && !_launchReady) {
      _launchReady = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        StartupTrace.mark('first page');
        final launch = LaunchController.active.value;
        if (launch == null) return StartupTrace.finished();
        launch.ready();
      });
    }
    if (isDesktop) return child is _Splash ? const DesktopStartup() : child;
    return AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.page),
      switchInCurve: AppMotion.enter,
      switchOutCurve: AppMotion.exit,
      child: KeyedSubtree(
        key: ValueKey(child is _Splash ? 'splash' : (_step == null ? 'home' : 'onboarding')),
        child: child,
      ),
    );
  }
}

class _Splash extends StatefulWidget {
  const _Splash();

  @override
  State<_Splash> createState() => _SplashState();
}

class _ResetFinishing extends ConsumerWidget {
  const _ResetFinishing();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(operatingSystemProvider) != 'ohos' ||
        ref.watch(localRuntimeProvider.select((s) => s.progress)) == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Text(context.l10n.harmonyResetFinishing, style: Theme.of(context).textTheme.bodySmall),
    );
  }
}

class _SplashState extends State<_Splash> {
  bool _visible = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dshSystemOverlay(Theme.of(context).brightness),
      child: AppBackdrop(
        child: Center(
          child: AnimatedOpacity(
            opacity: _visible ? 1 : 0,
            duration: AppMotion.of(context, AppMotion.slow),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [BrandMark(size: 64, tile: true), _ResetFinishing()],
            ),
          ),
        ),
      ),
    );
  }
}
