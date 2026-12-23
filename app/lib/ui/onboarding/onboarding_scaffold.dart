import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../theme/theme.dart';
import 'setup_progress.dart';

class OnboardingProgress extends InheritedWidget {
  const OnboardingProgress({
    super.key,
    required this.step,
    required this.steps,
    this.since,
    this.runtime = false,
    this.onRemote,
    required super.child,
  });

  final int step;
  final int steps;

  final DateTime? since;

  final bool runtime;

  final VoidCallback? onRemote;

  static OnboardingProgress? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OnboardingProgress>();

  @override
  bool updateShouldNotify(OnboardingProgress oldWidget) =>
      step != oldWidget.step ||
      steps != oldWidget.steps ||
      runtime != oldWidget.runtime ||
      onRemote != oldWidget.onRemote;
}

class OnboardingScaffold extends StatelessWidget {
  const OnboardingScaffold({super.key, required this.children, this.leading, this.showRuntime = true});

  final List<Widget> children;

  final Widget? leading;

  final bool showRuntime;

  static const capsuleBottom = 12.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = OnboardingProgress.maybeOf(context);
    final capsule = showRuntime && (progress?.runtime ?? false) && MediaQuery.viewInsetsOf(context).bottom == 0;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dshSystemOverlay(theme.brightness),
      child: AppBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  children: [
                    SizedBox(
                      height: 56,
                      width: double.infinity,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (progress != null)
                            OnboardingStepBar(
                              step: progress.step,
                              steps: progress.steps,
                              animate:
                                  progress.since != null &&
                                  DateTime.now().difference(progress.since!) < const Duration(milliseconds: 400),
                            ),
                          if (leading case final leading?) Positioned(left: 12, child: leading),
                        ],
                      ),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) => SingleChildScrollView(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(minHeight: constraints.maxHeight),
                            child: IntrinsicHeight(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (capsule)
                      Padding(
                        key: const ValueKey('setup-capsule-slot'),
                        padding: const EdgeInsets.only(bottom: capsuleBottom),
                        child: Center(child: SetupProgressCapsule(onRemote: progress!.onRemote)),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class OnboardingStepBar extends StatelessWidget {
  const OnboardingStepBar({super.key, required this.step, required this.steps, this.animate = true});

  final int step;
  final int steps;

  final bool animate;

  static const width = 120.0;
  static const height = 3.0;
  static const gap = 6.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final track = scheme.onSurface.withValues(alpha: scheme.brightness == Brightness.dark ? 0.14 : 0.10);
    Widget segment(double fill) => ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: track),
            FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: fill,
              child: ColoredBox(color: scheme.primary),
            ),
          ],
        ),
      ),
    );
    return Semantics(
      label: l10n.shellOnboardingStep(step, steps),
      child: SizedBox(
        width: width,
        child: Row(
          children: [
            for (var i = 1; i <= steps; i++) ...[
              if (i > 1) const SizedBox(width: gap),
              Expanded(
                child: i < step
                    ? segment(1)
                    : i > step
                    ? segment(0)
                    : TweenAnimationBuilder<double>(
                        tween: Tween(begin: animate ? 0 : 1, end: 1),
                        duration: AppMotion.of(context, AppMotion.slow),
                        curve: AppMotion.enter,
                        builder: (context, t, _) => segment(t),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class OnboardingSwitcher extends StatelessWidget {
  const OnboardingSwitcher({super.key, required this.child, this.forward = true});

  final Widget child;
  final bool forward;

  static const _drift = 24.0;

  @override
  Widget build(BuildContext context) {
    final current = child.key;
    return AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.page),
      switchInCurve: AppMotion.enter,
      switchOutCurve: AppMotion.exit,
      transitionBuilder: (child, animation) {
        final incoming = child.key == current;
        final from = (incoming == forward ? 1 : -1) * _drift;
        return AnimatedBuilder(
          animation: animation,
          builder: (context, child) => Transform.translate(
            offset: Offset(from * (1 - animation.value), 0),
            child: Opacity(opacity: animation.value, alwaysIncludeSemantics: incoming, child: child),
          ),
          child: child,
        );
      },
      child: child,
    );
  }
}

class OnboardingHeader extends StatelessWidget {
  const OnboardingHeader({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.iconBackground,
    this.iconColor,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Color? iconBackground;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: ShapeDecoration(
            color: iconBackground ?? scheme.primaryContainer,
            shape: Squircle.border(AppShape.md),
          ),
          child: SizedBox.square(
            dimension: 52,
            child: Icon(icon, size: 26, color: iconColor ?? scheme.onPrimaryContainer),
          ),
        ),
        const SizedBox(height: 22),
        Text(title, style: theme.textTheme.headlineMedium),
        if (message case final message?) ...[
          const SizedBox(height: 6),
          Text(message, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
        ],
      ],
    );
  }
}

class OnboardingFact extends StatelessWidget {
  const OnboardingFact({super.key, required this.icon, required this.text, this.color});

  final IconData icon;
  final String text;

  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color ?? theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 14),
          Expanded(
            child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: color)),
          ),
        ],
      ),
    );
  }
}
