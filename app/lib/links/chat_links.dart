import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/l10n.dart';
import '../ui/common/app_dialog.dart';

const _links = MethodChannel('dsh/links');

bool _domain(String host, String root) => host == root || host.endsWith('.$root');

bool isRedNoteLink(Uri uri) =>
    (uri.scheme == 'https' || uri.scheme == 'http') &&
    uri.userInfo.isEmpty &&
    !uri.hasPort &&
    (_domain(uri.host, 'xiaohongshu.com') || _domain(uri.host, 'xhslink.com') || _domain(uri.host, 'rednote.com'));

final _note = RegExp(r'^/(?:explore|discovery/item|search_result|user/profile/[a-fA-F0-9]{24})/([a-fA-F0-9]{24})/?$');

String? redNoteId(Uri uri) => isRedNoteLink(uri) ? _note.firstMatch(uri.path)?.group(1) : null;

/// Only a note route can cross the boundary from Markdown to an app URI.
Uri? redNoteWebLink(Uri uri) {
  if (uri.scheme != 'xhsdiscover' ||
      uri.host != 'item' ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      !RegExp(r'^/[a-fA-F0-9]{24}$').hasMatch(uri.path)) {
    return null;
  }
  return uri.replace(scheme: 'https', host: 'www.xiaohongshu.com', path: '/explore${uri.path}');
}

/// Follow only official redirects. Never load the landing page or a download.
Future<Uri> resolveRedNoteLink(Uri origin, Future<Uri?> Function(Uri) location) async {
  if (!isRedNoteLink(origin) || !_domain(origin.host, 'xhslink.com')) return origin;
  var uri = origin.replace(scheme: 'https');
  final visited = <Uri>{};
  while (visited.add(uri) && visited.length <= 5) {
    final next = await location(uri);
    if (next == null || !isRedNoteLink(next)) break;
    uri = next.replace(scheme: 'https');
    if (redNoteId(uri) != null) return uri;
  }
  return origin;
}

Future<Uri> _resolve(Uri original) async {
  if (!_domain(original.host, 'xhslink.com')) return original;
  final client = HttpClient();
  try {
    return await resolveRedNoteLink(original, (uri) async {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      final response = await request.close();
      final target = response.headers.value(HttpHeaders.locationHeader);
      final redirect = response.isRedirect && target != null ? uri.resolve(target) : null;
      await response.listen(null).cancel();
      return redirect;
    }).timeout(const Duration(seconds: 6));
  } on Exception {
    return original;
  } finally {
    client.close(force: true);
  }
}

Future<void> openChatLink(BuildContext context, Uri url) async {
  if (Platform.isAndroid && isRedNoteLink(url)) {
    final resolved = await _resolve(url);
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
