import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../clipboard/paste_reader.dart';
import '../links/link_router.dart' show linkRouterProvider;
import '../state/android_features.dart';
import '../l10n/l10n.dart';
import '../share_code/share_codec.dart';
import '../share_code/share_link.dart';
import '../share_code/share_models.dart';

class ForumShareSummary {
  const ForumShareSummary({required this.kind, required this.title, this.detail});

  final ShareKind kind;
  final String title;

  final String? detail;

  String get kindLabel => kind == ShareKind.plugin ? appL10n.statePluginLabel : appL10n.stateConfigLabel;
}

ForumShareSummary summarizeShareLink(ShareLink link, {String? label}) {
  if (link.isGist) return ForumShareSummary(kind: ShareKind.profile, title: label ?? appL10n.stateConfigShare);
  try {
    final payload = decodeShareCode(link.code!);
    switch (payload) {
      case PluginShare(:final plugin):
        return ForumShareSummary(
          kind: ShareKind.plugin,
          title: plugin.displayTitle,
          detail: [?plugin.author, ?plugin.summary].where((s) => s.trim().isNotEmpty).join(' · ').ifEmpty(),
        );
      case ProfileShare():
        final parts = [
          if (payload.plugins.isNotEmpty) appL10n.stateSharePluginCount(payload.plugins.length),
          if (payload.skills.isNotEmpty) appL10n.stateShareSkillCount(payload.skills.length),
          if (payload.settings.isNotEmpty) appL10n.stateShareSettingCount(payload.settings.length),
        ];
        return ForumShareSummary(
          kind: ShareKind.profile,
          title: (payload.name?.trim().isNotEmpty ?? false)
              ? payload.name!.trim()
              : (label ?? appL10n.stateConfigShare),
          detail: parts.isEmpty ? null : parts.join(' · '),
        );
    }
  } catch (_) {
    return ForumShareSummary(kind: link.kind ?? ShareKind.plugin, title: label ?? appL10n.stateShareCode);
  }
}

extension on String {
  String? ifEmpty() => trim().isEmpty ? null : this;
}

String shareLinkMarkdown(ShareLink link) {
  final summary = summarizeShareLink(link);
  final title = '${summary.kindLabel}：${summary.title}'.replaceAll(RegExp(r'[\[\]]'), '');
  return '[$title](${link.webLink})';
}

final forumShareInstallerProvider = Provider<Future<bool> Function(ShareLink link)>((ref) {
  return (link) => ref.read(linkRouterProvider).open(link.appLink);
});

typedef ForumShareCodePick = ({ShareLink? link, String? reason});

final forumShareCodePickerProvider = Provider<Future<ForumShareCodePick> Function(BuildContext context)>((ref) {
  return (context) async {
    if (ref.read(operatingSystemProvider) == 'ohos') {
      final result = await ref.read(pasteReaderProvider).begin().finish();
      if (!context.mounted) return (link: null, reason: null);
      final text = result.text;
      if (text == null) return (link: null, reason: pasteFailureText(result));
      final link = ShareLink.find(text);
      return (link: link, reason: link == null ? appL10n.stateCopyShareCodeFirst : null);
    }
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    final link = text.isEmpty ? null : ShareLink.find(text);
    return (link: link, reason: link == null ? appL10n.stateCopyShareCodeFirst : null);
  };
});
