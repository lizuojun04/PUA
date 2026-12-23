import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/l10n.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/hosts_state.dart';
import '../../state/sessions_state.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../phone/phone_widgets.dart';

const _receiptKey = 'engine_reset_receipt';
const _receiptUnknown = 'unknown';
const _receiptCommitted = 'committed';

Future<void> _keepReceipt(String? value) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(_receiptKey);
    } else {
      await prefs.setString(_receiptKey, value);
    }
  } catch (_) {}
}

Future<void> _reopen(ProviderContainer container, ScaffoldMessengerState? messenger, String failed) async {
  try {
    await container.read(runtimeBridgeProvider).reopenApp();
  } catch (_) {
    messenger?.showSnackBar(SnackBar(content: Text(failed)));
  }
}

Future<void> resetOnHarmony(BuildContext context, WidgetRef ref, ResetKeep keep) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  await _keepReceipt(_receiptUnknown);
  if (ref.read(activeHostProvider).isLocal) ref.read(currentSessionProvider.notifier).select(null);
  try {
    await ref.read(localRuntimeProvider.notifier).resetAndReinstall(keep);
    await _keepReceipt(_receiptCommitted);
    messenger?.showSnackBar(SnackBar(content: Text(l10n.harmonyResetReopening)));
  } on RuntimeResetFailure catch (failure) {
    await _keepReceipt(switch (failure.commitState) {
      RuntimeResetCommitState.committed => _receiptCommitted,
      RuntimeResetCommitState.unknown => _receiptUnknown,
      RuntimeResetCommitState.notCommitted => null,
    });
    if (context.mounted) await showResetOutcome(context, failure);
  } catch (_) {
    await _keepReceipt(null);
    messenger?.showSnackBar(SnackBar(content: Text(l10n.phoneEngineResetFailed)));
  }
}

Future<void> showResetOutcome(BuildContext context, RuntimeResetFailure failure) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final code = failure.cause is PlatformException ? (failure.cause as PlatformException).code : null;
  if (code == 'reset_busy') {
    messenger?.showSnackBar(SnackBar(content: Text(l10n.harmonyResetInstalling)));
    return;
  }
  final (title, body) = switch (failure.commitState) {
    RuntimeResetCommitState.committed => (l10n.harmonyResetCommittedTitle, l10n.harmonyResetCommittedBody),
    RuntimeResetCommitState.unknown => (l10n.harmonyResetUnknownTitle, l10n.harmonyResetUnknownBody),
    RuntimeResetCommitState.notCommitted when code == 'ohos_reset_pending' => (
      l10n.harmonyResetOlderPendingTitle,
      l10n.harmonyResetOlderPendingBody,
    ),
    RuntimeResetCommitState.notCommitted => (l10n.harmonyResetNotCommittedTitle, l10n.harmonyResetNotCommittedBody),
  };
  final container = ProviderScope.containerOf(context, listen: false);
  final again = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonLater)),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.harmonyReopenApp)),
      ],
    ),
  );
  if (again == true) await _reopen(container, messenger, l10n.engineReopenFailed);
}

class ResetPendingNote extends ConsumerWidget {
  const ResetPendingNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return PhoneNote(
      tone: NoteTone.warn,
      title: l10n.harmonyResetPendingTitle,
      text: l10n.harmonyResetPendingBody,
      action: TextButton(
        onPressed: () => unawaited(
          _reopen(
            ProviderScope.containerOf(context, listen: false),
            ScaffoldMessenger.maybeOf(context),
            l10n.engineReopenFailed,
          ),
        ),
        child: Text(l10n.harmonyReopenApp),
      ),
    );
  }
}

class ResetReceiptHost extends ConsumerStatefulWidget {
  const ResetReceiptHost({super.key});

  @override
  ConsumerState<ResetReceiptHost> createState() => _ResetReceiptHostState();
}

class _ResetReceiptHostState extends ConsumerState<ResetReceiptHost> {
  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    String? receipt;
    try {
      receipt = (await SharedPreferences.getInstance()).getString(_receiptKey);
    } catch (_) {}
    if (receipt == null || !mounted) return;
    if (ref.read(localRuntimeProvider).status.resetPending) return;
    await _keepReceipt(null);
    if (!mounted) return;
    final l10n = context.l10n;
    showBriefNotice(context, receipt == _receiptCommitted ? l10n.harmonyResetDone : l10n.harmonyResetMaybeDone);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
