library;

import 'json.dart';
import 'session_api.dart';

class CotTranslationLimits {
  const CotTranslationLimits({
    required this.maxTextChars,
    required this.provider,
    required this.targetLanguage,
    this.availableProviders = const [],
  });

  factory CotTranslationLimits.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final preferences = asMapOrEmpty(map['preferences']);
    final max = asInt(map['maxTextChars']) ?? 0;
    return CotTranslationLimits(
      maxTextChars: max > 0 ? max : 4000,
      provider: asString(preferences['provider']) ?? 'bing',
      targetLanguage: asString(preferences['targetLanguage']) ?? 'auto',
      availableProviders: asStringList(map['availableProviders']),
    );
  }

  final int maxTextChars;

  final String provider;

  final String targetLanguage;
  final List<String> availableProviders;

  bool get usable => availableProviders.isEmpty || availableProviders.contains(provider);

  String targetFor(String uiLanguage) => targetLanguage == 'auto' ? uiLanguage : targetLanguage;
}

class ReasoningFragment {
  const ReasoningFragment(this.text, this.suffix, {required this.complete});

  final String text;

  final String suffix;

  final bool complete;
}

final RegExp _paragraphBreak = RegExp(r'\r?\n(?:[\t ]*\r?\n)+');

List<ReasoningFragment> reasoningFragments(String text, {required bool running, required int maxTextChars}) {
  final out = <ReasoningFragment>[];
  final limit = maxTextChars < 1 ? 1 : maxTextChars;
  var start = 0;
  final matches = _paragraphBreak.allMatches(text).toList();
  for (var i = 0; ; i++) {
    final match = i < matches.length ? matches[i] : null;
    final paragraph = text.substring(start, match?.start ?? text.length);
    var offset = 0;
    while (paragraph.length - offset > limit) {
      var cut = offset + limit;
      final unit = paragraph.codeUnitAt(cut - 1);
      if (unit >= 0xD800 && unit <= 0xDBFF) cut -= 1;
      final head = paragraph.substring(offset, cut);
      final ws = RegExp(r'\s+\S*$').firstMatch(head);
      if (ws != null && ws.start > 0) cut = offset + ws.start;
      final source = paragraph.substring(offset, cut);
      final lead = RegExp(r'\s+').matchAsPrefix(paragraph, cut);
      final suffix = lead?.group(0) ?? '';
      offset = cut + suffix.length;
      out.add(ReasoningFragment(source, suffix, complete: true));
    }
    out.add(ReasoningFragment(paragraph.substring(offset), match?.group(0) ?? '', complete: match != null || !running));
    if (match == null) return out;
    start = match.end;
  }
}

extension CotTranslationApi on DshClient {
  Future<CotTranslationLimits> cotTranslationLimits() async =>
      CotTranslationLimits.fromJson(await rpc.call('cotTranslation/limits'));

  Future<String> translateReasoning(
    String text, {
    required String targetLanguage,
    required String provider,
    String? sessionId,
  }) async {
    final value = await rpc.call('cotTranslation/translate', {
      'request': {'text': text, 'targetLanguage': targetLanguage, 'provider': provider, 'sessionId': ?sessionId},
    });
    return asString(value) ?? '';
  }
}
