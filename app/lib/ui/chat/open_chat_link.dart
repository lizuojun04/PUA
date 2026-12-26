import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../links/chat_links.dart';
import '../common/app_dialog.dart';

const _links = MethodChannel('dsh/links');

Future<void> openChatLink(BuildContext context, Uri url) async {
  if (Platform.isAndroid && isRedNoteLink(url)) {
    final resolved = await resolveChatLink(url);
    if (!context.mounted) return;
    final opened = await _links
        .invokeMethod<bool>('openRedNote', {'url': resolved.toString(), 'note': redNoteId(resolved)})
        .catchError((_) => false);
    if (opened == true || !context.mounted) return;
    final l10n = context.l10n;
    final browser = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.botsLinkOpenFailed(url.host)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCopyLink)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.webOpenInBrowser)),
        ],
      ),
    );
    if (browser == false) await Clipboard.setData(ClipboardData(text: url.toString()));
    if (browser != true) return;
  }
  await launchUrl(url, mode: LaunchMode.externalApplication).catchError((_) => false);
}
