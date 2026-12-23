import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/android_features.dart';
import '../../state/hosts_state.dart';
import '../../state/onboarding_state.dart';
import '../../state/sessions_state.dart';
import '../common/app_dialog.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'reset_outcome.dart';

abstract final class LocalUninstall {
  static final _inFlight = Expando<Future<void>>();

  static Future<void> run(ProviderContainer container) {
    final pending = _inFlight[container];
    if (pending != null) return pending;
    final operation = Future<void>.microtask(() => _run(container)).whenComplete(() {
      _inFlight[container] = null;
    });
    _inFlight[container] = operation;
    return operation;
  }

  static Future<void> _run(ProviderContainer container) async {
    final prefs = container.read(onboardingPrefsProvider.notifier);
    final previousDeclined = container.read(onboardingPrefsProvider).localDeclined;
    await prefs.setLocalDeclined(true);
    try {
      await container.read(localRuntimeProvider.notifier).resetKeeping(const ResetKeep());
    } on RuntimeResetFailure catch (error) {
      if (error.commitState == RuntimeResetCommitState.notCommitted) await prefs.setLocalDeclined(previousDeclined);
      rethrow;
    } catch (_) {
      await prefs.setLocalDeclined(previousDeclined);
      rethrow;
    }
    if (container.read(activeHostProvider).isLocal) container.read(currentSessionProvider.notifier).select(null);
  }
}

class LocalUninstallRow extends ConsumerWidget {
  const LocalUninstallRow({super.key, required this.enabled});

  final bool enabled;

  Future<void> _confirm(BuildContext context, {required bool harmony}) async {
    final l10n = context.l10n;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.localEnvUninstallTitle),
        content: Text(harmony ? l10n.harmonyUninstallBody : l10n.localEnvUninstallBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DshColors.of(dialog).danger,
              foregroundColor: DshColors.of(dialog).onDanger,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.localEnvUninstallConfirm),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    Feel.thud();
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await LocalUninstall.run(container);
      if (harmony) messenger?.showSnackBar(SnackBar(content: Text(l10n.harmonyResetReopening)));
    } on RuntimeResetFailure catch (failure) {
      if (harmony && context.mounted) {
        await showResetOutcome(context, failure);
      } else {
        messenger?.showSnackBar(SnackBar(content: Text(l10n.localEnvUninstallFailed)));
      }
    } catch (_) {
      messenger?.showSnackBar(SnackBar(content: Text(l10n.localEnvUninstallFailed)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final harmony = ref.watch(operatingSystemProvider) == 'ohos';
    return SettingsTile(
      icon: AppIcons.delete,
      tinted: false,
      danger: enabled,
      spot: Spots.engineUninstall,
      subtitle: harmony ? l10n.harmonyUninstallHint : l10n.localEnvUninstallHint,
      chevron: false,
      onTap: enabled ? () => unawaited(_confirm(context, harmony: harmony)) : null,
    );
  }
}
