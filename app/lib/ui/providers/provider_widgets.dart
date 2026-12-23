import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/providers_state.dart';
import '../common/smooth_size.dart';
import '../common/status_chip.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

class ProviderHealthView {
  const ProviderHealthView(this.tone, this.label);

  factory ProviderHealthView.of(ProviderHealth health) => switch (health) {
    ProviderHealth.ready => ProviderHealthView(StatusTone.ok, appL10n.engineProviderReady),
    ProviderHealth.missingKey => ProviderHealthView(StatusTone.warn, appL10n.engineProviderMissingKey),
    ProviderHealth.misconfigured => ProviderHealthView(StatusTone.error, appL10n.engineProviderMisconfigured),
    ProviderHealth.inactive => ProviderHealthView(StatusTone.idle, appL10n.engineProviderInactive),
  };

  final StatusTone tone;
  final String label;
}

String providerSummary(CustomProvider provider, ProviderHealth health) {
  if (health != ProviderHealth.ready) return ProviderHealthView.of(health).label;
  final count = provider.models.length;
  return [
    if (provider.api case final api?) protocolLabel(api) else appL10n.engineProviderConfiguredInWeb,
    if (count > 0) appL10n.engineProviderModels(count),
  ].join(' · ');
}

String modelSummary(BuildContext context, ProviderModelSpec model, {ModelDefaults defaults = const ModelDefaults()}) {
  final l10n = context.l10n;
  return [
    if (model.label != model.id) model.id,
    if (model.contextWindow case final c?) l10n.engineProviderContext(formatTokens(c)),
    if (model.acceptsImages(routeDefault: defaults.input)) l10n.engineModelVision,
    if (model.thinks) l10n.engineModelThinking,
  ].join(' · ');
}

class Monogram extends StatelessWidget {
  const Monogram(this.name, {super.key, this.size = 32, this.letter});

  final String name;
  final double size;

  final String? letter;

  static String letterOf(String name) {
    final trimmed = name.trim();
    return trimmed.isEmpty ? '?' : trimmed.characters.first.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: dark ? Colors.white.withValues(alpha: 0.1) : theme.colorScheme.onSurface.withValues(alpha: 0.07),
          shape: const CircleBorder(),
        ),
        child: SizedBox.square(
          dimension: size,
          child: Center(
            child: Text(
              letter ?? letterOf(name),
              textScaler: TextScaler.noScaling,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: size * 0.44,
                height: 1,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ProviderDot extends StatelessWidget {
  const ProviderDot(this.tone, {super.key});

  final StatusTone tone;

  @override
  Widget build(BuildContext context) => AnimatedStatusDot(tone: tone, size: 8);
}


class SelectionTick extends StatelessWidget {
  const SelectionTick({super.key, required this.checked, this.dimmed = false});

  final bool checked;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ring = theme.brightness == Brightness.dark
        ? Colors.white.withValues(alpha: 0.22)
        : scheme.onSurface.withValues(alpha: 0.18);
    final fill = dimmed ? scheme.onSurface.withValues(alpha: 0.28) : scheme.primary;
    final quick = AppMotion.of(context, AppMotion.quick);
    return SizedBox.square(
      dimension: 20,
      child: AnimatedContainer(
        duration: quick,
        curve: AppMotion.std,
        decoration: ShapeDecoration(
          color: checked ? fill : Colors.transparent,
          shape: CircleBorder(side: checked ? BorderSide.none : BorderSide(color: ring, width: 1.5)),
        ),
        child: AnimatedOpacity(
          duration: quick,
          opacity: checked ? 1 : 0,
          child: Icon(AppIcons.selected, size: 14, color: scheme.onPrimary),
        ),
      ),
    );
  }
}

class FormFieldGroup extends StatelessWidget {
  const FormFieldGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 12, SettingsMetrics.inset, 0),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
  );
}

class FormFieldBlock extends StatelessWidget {
  const FormFieldBlock({
    super.key,
    required this.label,
    required this.child,
    this.helper,
    this.error,
    this.trailing,
    this.below,
  });

  final String label;
  final Widget child;
  final String? helper;
  final String? error;
  final Widget? trailing;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormFieldLabel(label, trailing: trailing),
          const SizedBox(height: FormFieldLabel.gap),
          child,
          SmoothSize(
            duration: AppMotion.of(context, AppMotion.standard),
            alignment: Alignment.topLeft,
            child: AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.standard),
              child: error == null && helper == null
                  ? const SizedBox.shrink()
                  : SizedBox(
                      key: ValueKey((error != null, error ?? helper)),
                      width: double.infinity,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                        child: Semantics(
                          liveRegion: error != null,
                          child: Text(
                            error ?? helper!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: error != null ? DshColors.of(context).danger : DshColors.of(context).textTertiary,
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          if (below case final below?) ...[const SizedBox(height: 10), below],
        ],
      ),
    );
  }
}

class FormFieldLabel extends StatelessWidget {
  const FormFieldLabel(this.label, {super.key, this.trailing});

  final String label;
  final Widget? trailing;

  static const indent = 4.0;
  static const gap = 4.0;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 28),
    child: Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: indent),
            child: Text(label, style: Theme.of(context).textTheme.labelLarge),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

class FormSmallButton extends StatelessWidget {
  const FormSmallButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      minimumSize: const Size(0, 28),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      textStyle: Theme.of(context).textTheme.labelMedium,
    ),
    onPressed: onPressed,
    child: Text(label),
  );
}

class FormBottomBar extends StatelessWidget {
  const FormBottomBar({super.key, required this.child});

  final Widget child;

  static const height = 88.0;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom > 0 ? 0.0 : MediaQuery.viewPaddingOf(context).bottom;
    final base = DshSurfaces.of(context).backdropBottom;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [base.withValues(alpha: 0), base.withValues(alpha: 0.96), base.withValues(alpha: 0.98)],
          stops: const [0, 0.26, 1],
        ),
      ),
      child: Padding(padding: EdgeInsets.fromLTRB(16, 24, 16, 12 + bottom), child: child),
    );
  }
}
