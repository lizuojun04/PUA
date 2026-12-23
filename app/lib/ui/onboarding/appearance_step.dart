import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../performance/performance_state.dart';
import '../settings/appearance/appearance_page.dart' show PalettePicker, ThemeModePicker;
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import 'onboarding_scaffold.dart';

class AppearanceStepPage extends ConsumerWidget {
  const AppearanceStepPage({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final lowEnd = ref.watch(performanceProvider.select((s) => s.available && s.loaded && s.tier == DeviceTier.low));
    final mode = ref.watch(performancePrefsProvider.select((p) => p.mode));
    return OnboardingScaffold(
      children: [
        const Spacer(),
        OnboardingHeader(
          icon: AppIcons.theme,
          title: l10n.setupAppearanceTitle,
          message: l10n.setupAppearanceMessage,
        ),
        const SizedBox(height: 28),
        SettingsSection(
          key: const ValueKey('setup-appearance-card'),
          margin: EdgeInsets.zero,
          children: [
            const ThemeModePicker(),
            SizedBox(height: PalettePicker.heightFor(context), child: const PalettePicker(custom: false)),
          ],
        ),
        if (lowEnd) ...[
          const SizedBox(height: 12),
          SettingsSection(
            margin: EdgeInsets.zero,
            children: [
              SettingsSwitchTile(
                key: const ValueKey('setup-light-mode'),
                title: l10n.setupLightMode,
                subtitle: l10n.performanceLightHint,
                value: mode != PerformanceMode.full,
                onChanged: (on) => unawaited(
                  ref.read(performancePrefsProvider.notifier).setMode(on ? PerformanceMode.light : PerformanceMode.full),
                ),
              ),
            ],
          ),
        ],
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        FilledButton(onPressed: onDone, child: Text(l10n.commonContinue)),
      ],
    );
  }
}
