import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../state/android_features.dart';
import '../ui/features/feature_catalog.dart';
import '../ui/settings/index/settings_pages.dart';
import 'link_router.dart';

const pageLinkHost = 'open';

const catalogPageLinks = <String>{'schedules', 'cordis', 'agent-team', 'forum', 'community', 'ds-bot', 'workspaces'};

Set<String> get pageLinkIds => {
  ...SettingsIndex.linkIds,
  ...catalogPageLinks,
};

String? pageLinkId(Uri uri) {
  if (uri.scheme.toLowerCase() != appLinkScheme || uri.host.toLowerCase() != pageLinkHost) return null;
  if (uri.userInfo.isNotEmpty || uri.hasPort || uri.hasQuery || uri.hasFragment) return null;
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segments.length != 1) return null;
  final id = segments.single;
  return pageLinkIds.contains(id) ? id : null;
}

Widget? pageForId(String id, String? sessionId) {
  if (settingsPageForLink(id, sessionId: sessionId) case final page?) return page;
  if (!catalogPageLinks.contains(id)) return null;
  for (final section in featureSections) {
    for (final item in section.items) {
      if (item.id != id || item.needsSession || item.action != null) continue;
      return item.native?.call(sessionId);
    }
  }
  return null;
}

typedef PageResolver = Widget? Function(String id, String? sessionId);

final pageLinkResolverProvider = Provider<PageResolver>((ref) {
  final os = ref.watch(operatingSystemProvider);
  if (os == 'ohos') {
    return (id, sessionId) {
      final target = SettingsIndex.ohosLink(id);
      return SettingsIndex.androidOnlyLink(target) ? null : pageForId(target, sessionId);
    };
  }
  final android = ref.watch(androidSystemFeaturesProvider);
  return (id, sessionId) =>
      SettingsIndex.ohosOnlyLink(id) || (!android && SettingsIndex.androidOnlyLink(id, ios: os == 'ios'))
      ? null
      : pageForId(id, sessionId);
});

VoidCallback registerPageLinks(LinkRouter router, {String? Function()? session, PageResolver page = pageForId}) =>
    router.registerLinkHandler(pageLinkHost, (uri) async {
      final id = pageLinkId(uri);
      final context = router.context;
      if (id == null || context == null || !context.mounted) return false;
      final widget = page(id, session?.call());
      if (widget == null) {
        if (!SettingsIndex.androidOnlyLink(id)) return false;
        router.toast(appL10n.harmonyPageUnavailable);
        return true;
      }
      unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => widget)));
      return true;
    });

bool openReplyPageLink(BuildContext context, String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.scheme.toLowerCase() != appLinkScheme || uri.host.toLowerCase() != pageLinkHost) {
    return false;
  }
  try {
    unawaited(ProviderScope.containerOf(context, listen: false).read(linkRouterProvider).open(uri));
  } catch (_) {
  }
  return true;
}
