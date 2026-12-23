import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../ui_config/ui_skill.dart' show guideSkillName;
import 'attachments.dart';
import 'compose_inbox.dart';
import 'ui_mode_state.dart';

enum AskAiTopic {
  overview,

  phoneControl,

  phoneAlways,

  appRules,

  fullAccess,

  phoneFiles,

  allowForChat,

  plugins,

  remote;

  String get question => switch (this) {
    overview => appL10n.askAiQuestionOverview,
    phoneControl => appL10n.askAiQuestionPhoneControl,
    phoneAlways => appL10n.askAiQuestionPhoneAlways,
    appRules => appL10n.askAiQuestionAppRules,
    fullAccess => appL10n.askAiQuestionFullAccess,
    phoneFiles => appL10n.askAiQuestionPhoneFiles,
    allowForChat => appL10n.askAiQuestionAllowForChat,
    plugins => appL10n.askAiQuestionPlugins,
    remote => appL10n.askAiQuestionRemote,
  };

  String get guidePage => switch (this) {
    overview || fullAccess || phoneFiles => '10-settings',
    phoneControl || phoneAlways || appRules => '04-phone-control',
    allowForChat => '01-chat',
    plugins => '08-plugins',
    remote => '03-engine-hosts',
  };
}

enum GuideRoute {
  skill,

  attachment,

  none,
}

GuideRoute guideRouteFor({required bool local, required bool filesAllowed}) => local
    ? GuideRoute.skill
    : filesAllowed
    ? GuideRoute.attachment
    : GuideRoute.none;

typedef GuidePageReader = Future<String> Function(String asset);

final guidePageReaderProvider = Provider<GuidePageReader>((ref) => rootBundle.loadString);

String guidePageAsset(String page, {required bool english}) =>
    'assets/skills/$guideSkillName/${english ? 'en' : 'zh'}-$page.md';

String guideAttachmentName(String page) => '$guideSkillName-${page.replaceFirst(RegExp(r'^\d+-'), '')}.md';

const freeQuestionGuidePage = '10-settings';

Future<ComposeRequest> askAiRequest(
  AskAiTopic topic, {
  required GuideRoute route,
  required GuidePageReader read,
  bool? english,
}) => askAiQuestionRequest(topic.question, topic.guidePage, route: route, read: read, english: english);

Future<ComposeRequest> askAiQuestionRequest(
  String question,
  String guidePage, {
  required GuideRoute route,
  required GuidePageReader read,
  bool? english,
}) async {
  final fallback = ComposeRequest(text: appL10n.askAiAboutApp(question), note: appL10n.askAiNoGuide);
  switch (route) {
    case GuideRoute.skill:
      return ComposeRequest(text: '/$guideSkillName $question');
    case GuideRoute.none:
      return fallback;
    case GuideRoute.attachment:
      final String page;
      try {
        page = await read(guidePageAsset(guidePage, english: english ?? AppLocale.usesEnglishFallback));
      } catch (_) {
        return fallback;
      }
      final file = DraftAttachment.sniff(guideAttachmentName(guidePage), Uint8List.fromList(utf8.encode(page)));
      return ComposeRequest(text: appL10n.askAiWithGuide(question), attachments: [file]);
  }
}

final askAiAvailableProvider = Provider<bool>((ref) => !ref.watch(uiModeProvider.select((s) => s.web)));
