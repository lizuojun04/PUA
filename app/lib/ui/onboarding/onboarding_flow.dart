import 'package:flutter/material.dart';

import 'access_step.dart';
import 'appearance_step.dart';
import 'connect_page.dart';
import 'official_channels_page.dart';
import 'onboarding_scaffold.dart';
import 'runtime_setup_page.dart';
import 'slim_step.dart';
import 'welcome_page.dart';

enum OnboardingStep { welcome, officialChannels, runtime, slim, appearance, access, apiKey, finishing }

class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({
    super.key,
    required this.step,
    required this.onWelcomeDone,
    required this.onOfficialChannelsDone,
    required this.onRuntimeDone,
    required this.onKeyDone,
    this.chooseRuntime = false,
    this.onRemote,
    this.onLocal,
    this.onSlimDone,
    this.onAppearanceDone,
    this.onAccessDone,
    this.onFinished,
    this.beside = false,
  });

  final OnboardingStep step;
  final VoidCallback onWelcomeDone;
  final VoidCallback onOfficialChannelsDone;
  final VoidCallback onRuntimeDone;
  final VoidCallback onKeyDone;

  final bool chooseRuntime;

  final VoidCallback? onRemote;

  final VoidCallback? onLocal;

  final VoidCallback? onSlimDone;

  final VoidCallback? onAppearanceDone;

  final VoidCallback? onAccessDone;

  final VoidCallback? onFinished;

  final bool beside;

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> {
  late DateTime _since = DateTime.now();

  @override
  void didUpdateWidget(OnboardingFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.step != widget.step) _since = DateTime.now();
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.step;
    final Widget page = switch (step) {
      OnboardingStep.welcome => WelcomePage(onStart: widget.onWelcomeDone),
      OnboardingStep.officialChannels => OfficialChannelsPage(onContinue: widget.onOfficialChannelsDone),
      OnboardingStep.runtime => RuntimeSetupPage(
        onDone: widget.onRuntimeDone,
        choose: widget.chooseRuntime,
        onRemote: widget.onRemote,
        onLocal: widget.onLocal,
      ),
      OnboardingStep.slim => SlimStepPage(onDone: widget.onSlimDone ?? () {}),
      OnboardingStep.appearance => AppearanceStepPage(onDone: widget.onAppearanceDone ?? () {}),
      OnboardingStep.access => AccessStepPage(onDone: widget.onAccessDone ?? () {}),
      OnboardingStep.apiKey => ConnectPage(onDone: widget.onKeyDone),
      OnboardingStep.finishing => RuntimeSetupPage(
        onDone: widget.onFinished ?? widget.onRuntimeDone,
        waiting: true,
        onRemote: widget.onRemote,
      ),
    };
    final steps = !widget.chooseRuntime && !widget.beside
        ? const <OnboardingStep>[]
        : step == OnboardingStep.slim && !widget.beside
        ? const [OnboardingStep.runtime, OnboardingStep.slim]
        : const [
            OnboardingStep.runtime,
            OnboardingStep.slim,
            OnboardingStep.appearance,
            OnboardingStep.access,
            OnboardingStep.apiKey,
          ];
    final index = steps.indexOf(step);
    return OnboardingSwitcher(
      child: KeyedSubtree(
        key: ValueKey(step),
        child: index < 0
            ? page
            : OnboardingProgress(
                step: index + 1,
                steps: steps.length,
                since: _since,
                runtime: widget.beside && step != OnboardingStep.runtime,
                onRemote: widget.onRemote,
                child: page,
              ),
      ),
    );
  }
}
