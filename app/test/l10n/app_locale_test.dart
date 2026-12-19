import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/locale_state.dart';
import 'package:dsh_app/ui/settings/language_tile.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/ui/workshop/workshop_text.dart';
import 'package:dsh_app/workshop/workshop_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() {
    AppLanguageController.initial = AppLanguage.zh;
    AppLocale.use(AppLocale.zhCN);
  });

  group('AppLocale.resolve', () {
    test('a fixed choice wins over the system for both languages', () {
      expect(AppLocale.resolve(AppLocale.en, const [Locale('zh', 'CN')]), AppLocale.en);
      expect(AppLocale.resolve(AppLocale.zhCN, const [Locale('en', 'US')]), AppLocale.zhCN);
    });

    test('any Chinese system language is Chinese', () {
      for (final l in const [
        Locale('zh'),
        Locale('zh', 'TW'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      ]) {
        expect(AppLocale.resolve(null, [l]), AppLocale.zhCN, reason: '$l');
      }
    });

    test('the first matching system language decides; unsupported languages fall back to English', () {
      expect(AppLocale.resolve(null, const [Locale('fr'), Locale('zh')]), AppLocale.zhCN);
      expect(AppLocale.resolve(null, const [Locale('fr'), Locale('en')]), AppLocale.en);
      expect(AppLocale.resolve(null, const [Locale('fr'), Locale('de')]), AppLocale.en);
      expect(AppLocale.resolve(null, const []), AppLocale.zhCN);
    });
  });

  group('AppLanguage', () {
    test('parses all 3 options and defaults unknown values to system', () {
      expect(AppLanguage.parse('system'), AppLanguage.system);
      expect(AppLanguage.parse('zh'), AppLanguage.zh);
      expect(AppLanguage.parse('en'), AppLanguage.en);
      expect(AppLanguage.parse('ja'), AppLanguage.system);
      expect(AppLanguage.parse('fr'), AppLanguage.system);
      expect(AppLanguage.parse(null), AppLanguage.system);

      expect(AppLanguage.system.locale, isNull);
      expect(AppLanguage.zh.locale, AppLocale.zhCN);
      expect(AppLanguage.en.locale, AppLocale.en);
    });
  });

  test('appL10n follows AppLocale.use and never falls back to Chinese for non-zh locales', () {
    expect(appL10n.commonCancel, '取消');
    expect(AppLocale.isChinese, isTrue);
    expect(AppLocale.usesEnglishFallback, isFalse);

    AppLocale.use(AppLocale.en);
    expect(appL10n.commonCancel, 'Cancel');
    expect(AppLocale.isChinese, isFalse);
    expect(AppLocale.usesEnglishFallback, isTrue);
    expect(appL10n.commonItemCount(1), '1 item');
    expect(appL10n.commonItemCount(3), '3 items');
    expect(appL10n.monthDay(DateTime(2026, 3, 5)), 'Mar 5');

    expect(AppLocale.supported, [AppLocale.zhCN, AppLocale.en]);
    expect(L10n.supportedLocales.map((l) => l.languageCode), unorderedEquals(['zh', 'en']));
    AppLocale.use(const Locale('ja'));
    expect(AppLocale.current, AppLocale.en);

    AppLocale.use(const Locale('zh'));
    expect(AppLocale.current, AppLocale.zhCN);
    expect(appL10n.monthDay(DateTime(2026, 3, 5)), '3月5日');
  });

  test('CJK glyph locale and desktop fonts follow active locale', () {
    expect(AppLocale.glyphLocaleFor(AppLocale.zhCN), isNull);
    expect(AppLocale.glyphLocaleFor(AppLocale.en), AppLocale.zhCN);

    expect(AppType.desktopFamily('windows', locale: AppLocale.zhCN), 'Noto Sans SC');
  });

  test('workshopTitleOf prefers exact locale, then English for non-zh locales', () {
    final meta = WorkshopMetadata.fromJson({
      'kind': 'theme',
      'id': 'rain',
      'version': '1.0.0',
      'minApp': '1.0.0',
      'title': {'zh': '雨声', 'en': 'Rain'},
      'description': '',
      'author': 'tester',
      'license': 'MIT',
      'source': 'https://example.com/rain',
      'sha256': 'a' * 64,
      'size': 128,
      'tags': const <String>[],
    }, submission: false);
    expect(workshopTitleOf(meta, 'zh'), '雨声');
    expect(workshopTitleOf(meta, 'en'), 'Rain');
    expect(workshopTitleOf(meta, 'ja'), 'Rain');
    expect(workshopTitleOf(meta, 'ru'), 'Rain');
    expect(workshopTitleOf(meta, 'es'), 'Rain');
    expect(workshopTitleOf(meta, 'ko'), 'Rain');
  });

  testWidgets('context.l10n falls back to appL10n without the delegate', (tester) async {
    late String text;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            text = context.l10n.commonCancel;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(text, '取消');
  });

  testWidgets('the language picker lists all 3 options and stores the choice', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const Scaffold(body: LanguageSettingsTile()),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('settings-language')), findsOneWidget);
    expect(find.text('语言'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('settings-language')));
    await tester.pumpAndSettle();

    for (final label in const ['跟随系统', '简体中文', 'English']) {
      expect(find.text(label), findsWidgets, reason: label);
    }

    await tester.tap(find.byKey(const ValueKey('language-option-en')));
    await tester.pumpAndSettle();
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppLanguageController.prefsKey), 'en');

    await tester.tap(find.byKey(const ValueKey('settings-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('language-option-zh')));
    await tester.pumpAndSettle();
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppLanguageController.prefsKey), 'zh');
  });
}
