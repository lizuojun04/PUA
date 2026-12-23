import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/access_state.dart';
import '../../state/android_features.dart';
import '../../state/phone_state.dart';
import '../../state/slim_mode_state.dart';
import '../../state/system_actions_state.dart';
import '../common/risk_notice.dart';
import '../onboarding/onboarding_scaffold.dart';
import '../phone/phone_disclosure_sheet.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'access_widgets.dart';
import 'phone_mode_sheet.dart';

class AccessPickPage extends ConsumerStatefulWidget {
  const AccessPickPage({super.key, required this.onPicked, required this.onSkip});

  final void Function(Set<AccessFeature> features, PhoneConfirmMode? phoneMode) onPicked;
  final VoidCallback onSkip;

  @override
  ConsumerState<AccessPickPage> createState() => _AccessPickPageState();
}

class _AccessPickPageState extends ConsumerState<AccessPickPage> {
  final _picked = <AccessFeature>{};
  bool _asking = false;

  PhoneConfirmMode? _phoneMode;

  Future<void> _toggle(AccessFeature feature) async {
    if (_asking) return;
    if (_picked.contains(feature)) {
      if (feature == AccessFeature.phone) _phoneMode = null;
      return setState(() => _picked.remove(feature));
    }
    _asking = true;
    try {
      final bool ok;
      if (feature == AccessFeature.phone) {
        ok = await _phoneDisclosure() && await _chooseMode();
      } else if (feature == AccessFeature.systemActions) {
        ok = await _systemActionsDisclosure();
      } else if (feature == AccessFeature.files) {
        ok = await confirmRisk(context, RiskNotices.phoneFilesFirstRun);
      } else {
        ok = true;
      }
      if (ok && mounted) setState(() => _picked.add(feature));
    } finally {
      _asking = false;
    }
  }

  Future<bool> _phoneDisclosure() async {
    if (ref.read(phoneProvider).disclosureAccepted) return true;
    if (!await showPhoneDisclosure(context)) return false;
    await ref.read(phoneProvider.notifier).acceptDisclosure();
    return true;
  }

  Future<bool> _systemActionsDisclosure() async {
    if (ref.read(systemActionsProvider).disclosureAccepted) return true;
    if (!await showPhoneDisclosure(context, harmony: true)) return false;
    await ref.read(systemActionsProvider.notifier).acceptDisclosure();
    return true;
  }

  Future<bool> _chooseMode() async {
    if (!mounted) return false;
    final mode = await showPhoneModeSheet(context);
    if (mode == null) return false;
    _phoneMode = mode;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final metered = ref.watch(accessReadingsProvider.select((r) => r.value?.metered == true));
    final os = ref.watch(operatingSystemProvider);
    final pets = ref.watch(slimModeProvider.select((s) => s.shows(SlimFeature.pets)));
    return OnboardingScaffold(
      children: [
        const Spacer(),
        OnboardingHeader(icon: AppIcons.systemAccess, title: l10n.accessPickTitle, message: l10n.accessPickMessage),
        const SizedBox(height: 28),
        SettingsSection(
          key: const ValueKey('access-pick-card'),
          margin: EdgeInsets.zero,
          children: [
            for (final feature in accessFeaturesFor(os))
              if (pets || feature != AccessFeature.pet)
                AccessFeatureRow(
                  feature: feature,
                  selected: _picked.contains(feature),
                  onTap: () => unawaited(_toggle(feature)),
                  lines: feature == AccessFeature.voice && accessVoiceDownloads(os)
                      ? [
                          (text: l10n.accessFeatureVoiceNeeds, color: null),
                          (text: l10n.accessVoiceModel(voiceModelApproxMb), color: null),
                          if (metered) (text: l10n.accessVoiceMetered, color: colors.warning),
                        ]
                      : const [],
                ),
          ],
        ),
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        AccessActions(
          primary: l10n.accessPickConfirm,
          onPrimary: _picked.isEmpty
              ? null
              : () => widget.onPicked({..._picked}, _picked.contains(AccessFeature.phone) ? _phoneMode : null),
          secondary: [(l10n.accessSkip, widget.onSkip)],
        ),
      ],
    );
  }
}
