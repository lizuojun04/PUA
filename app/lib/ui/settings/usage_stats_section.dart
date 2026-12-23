import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/android_features.dart';
import '../../usage/usage_stats.dart';
import 'settings_widgets.dart';

class UsageStatsSection extends ConsumerStatefulWidget {
  const UsageStatsSection({super.key});

  @override
  ConsumerState<UsageStatsSection> createState() => _UsageStatsSectionState();
}

class _UsageStatsSectionState extends ConsumerState<UsageStatsSection> {
  @override
  void initState() {
    super.initState();
    unawaited(ref.read(usageStatsProvider.notifier).markNoticed());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final enabled = ref.watch(usageStatsProvider.select((s) => s.enabled));
    final os = ref.watch(operatingSystemProvider);
    final ohos = os == 'ohos';
    return SettingsSection(
      title: l10n.usageStatsSection,
      footer: Text(switch (os) {
        'ohos' => l10n.harmonyUsageNotSent,
        'android' => l10n.usageStatsAndroidFooter,
        _ => l10n.usageStatsFooter,
      }),
      children: [
        SettingsSwitchTile(
          spot: Spots.usageStats,
          value: enabled && !ohos,
          onChanged: ohos ? null : (on) => unawaited(ref.read(usageStatsProvider.notifier).setEnabled(on)),
        ),
      ],
    );
  }
}
