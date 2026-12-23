import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';

import 'gen/app_localizations.dart';

export 'gen/app_localizations.dart';

bool get wordsForIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

abstract final class AppLocale {
  static const zhCN = Locale('zh', 'CN');
  static const en = Locale('en');

  static const all = [zhCN, en];
  static const supported = all;

  static Locale _locale = zhCN;
  static L10n _l10n = lookup(zhCN);

  static Locale get current => _locale;

  static bool get isChinese => _locale.languageCode == 'zh';

  static bool get isEnglish => _locale.languageCode == 'en';

  static bool get usesEnglishFallback => !isChinese;

  static L10n get l10n => _l10n;

  static Locale? _match(Locale locale) => switch (locale.languageCode) {
    'zh' => zhCN,
    'en' => en,
    _ => null,
  };

  static Locale canonicalize(Locale locale) => _match(locale) ?? en;

  static Locale delegateLocale(Locale locale) {
    final next = canonicalize(locale);
    if (L10n.delegate.isSupported(next)) return next;
    return next.languageCode == 'zh' ? zhCN : en;
  }

  static L10n lookup(Locale locale) => lookupL10n(delegateLocale(locale));

  static Locale? glyphLocaleFor(Locale locale) => locale.languageCode == 'en' ? zhCN : null;

  static void use(Locale locale) {
    final next = canonicalize(locale);
    if (next == _locale) return;
    _locale = next;
    _l10n = lookup(next);
  }

  static Locale resolve(Locale? chosen, List<Locale>? system) {
    if (chosen != null) return canonicalize(chosen);
    for (final l in system ?? const <Locale>[]) {
      if (_match(l) case final matched?) return matched;
    }
    return (system == null || system.isEmpty) ? zhCN : en;
  }
}

L10n get appL10n => AppLocale.l10n;

extension L10nContext on BuildContext {
  L10n get l10n => Localizations.of<L10n>(this, L10n) ?? AppLocale.l10n;
}

extension L10nFormat on L10n {
  String monthDay(DateTime d) => commonMonthDay('${d.month}', d.day);
}
