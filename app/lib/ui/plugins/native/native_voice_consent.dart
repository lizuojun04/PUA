import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_capabilities.dart';
import '../../../plugins/native/native_state.dart';
import '../../../state/hosts_state.dart';
import '../../common/app_dialog.dart';

Future<bool> askNativeVoiceConsent(BuildContext context, WidgetRef ref, String package) async {
  final host = ref.read(activeHostProvider);
  final consents = ref.read(nativeVoiceConsentProvider.notifier);
  final known = consents.of(host, package);
  if (known != null) return known;
  if (!context.mounted) return false;
  final l10n = context.l10n;
  final title = ref.read(nativePluginTitleProvider(package));
  final answer = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.plugslotsVoiceAsk(title)),
      content: Text(l10n.plugslotsVoiceWhen),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.plugslotsVoiceDeny)),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.plugslotsAllow)),
      ],
    ),
  );
  if (answer == null) return false;
  await consents.set(host, package, answer);
  return answer;
}
