// 设置 › 界面 › 精简模式: one switch per part of the app it can put away
// (lib/state/slim_mode_state.dart). First run's step names them the same way
// (ui/onboarding/slim_step.dart).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/slim_mode_state.dart';
import '../theme/app_icons.dart';
import 'settings_widgets.dart';

extension SlimFeatureText on SlimFeature {
  IconData get icon => switch (this) {
    SlimFeature.pets => AppIcons.pet,
    SlimFeature.community => AppIcons.community,
  };

  String title(L10n l10n) => switch (this) {
    SlimFeature.pets => l10n.slimPets,
    SlimFeature.community => l10n.hubSettingsCommunity,
  };

  /// One line on what goes with it.
  String detail(L10n l10n) => switch (this) {
    SlimFeature.pets => l10n.slimPetsDetail,
    SlimFeature.community => l10n.slimCommunityDetail,
  };
}

class SlimModeSection extends ConsumerWidget {
  const SlimModeSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final slim = ref.watch(slimModeProvider);
    return SettingsSection(
      title: l10n.slimTitle,
      spot: Spots.slimMode,
      footer: Text(l10n.slimFooter),
      children: [
        for (final feature in SlimFeature.values)
          SettingsSwitchTile(
            key: ValueKey('slim-${feature.name}'),
            icon: feature.icon,
            tinted: false,
            title: feature.title(l10n),
            subtitle: feature.detail(l10n),
            value: slim.shows(feature),
            onChanged: slim.loaded
                ? (shown) => unawaited(ref.read(slimModeProvider.notifier).show(feature, shown))
                : null,
          ),
      ],
    );
  }
}
