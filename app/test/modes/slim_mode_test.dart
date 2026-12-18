import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/state/slim_mode_state.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/settings/slim_mode_section.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

Widget _app(Widget home) => ProviderScope(
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: withTestFonts(buildLightTheme()),
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: home,
  ),
);

Future<ProviderContainer> _loaded() async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  container.read(slimModeProvider);
  await container.read(slimModeProvider.notifier).ready;
  return container;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the choice', () {
    test('nothing is put away until the person says so', () async {
      final slim = (await _loaded()).read(slimModeProvider);
      expect(slim.loaded, isTrue);
      expect(slim.on, isFalse);
      expect(SlimFeature.values, [SlimFeature.pets, SlimFeature.community]);
    });

    test('kept across launches, in the order it lists them; an unknown name is let go', () async {
      final container = await _loaded();
      await container.read(slimModeProvider.notifier).set({SlimFeature.community, SlimFeature.pets});
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(SlimModeController.key), ['pets', 'community']);

      SharedPreferences.setMockInitialValues({
        SlimModeController.key: ['tavern', 'companion', 'whaleIsland', 'gone', 'pets'],
      });
      final next = (await _loaded()).read(slimModeProvider);
      expect(next.hidden, {SlimFeature.pets});
    });

    test('one switch at a time leaves the rest as they are', () async {
      final container = await _loaded();
      final notifier = container.read(slimModeProvider.notifier);
      await notifier.show(SlimFeature.community, false);
      await notifier.show(SlimFeature.pets, false);
      await notifier.show(SlimFeature.community, true);
      expect(container.read(slimModeProvider).hidden, {SlimFeature.pets});
    });
  });

  test('the pet leaves the chat', () async {
    final container = await _loaded();
    await container.read(slimModeProvider.notifier).show(SlimFeature.pets, false);
    expect(container.read(currentPetPackProvider), isNull);
  });

  test('no tips about what is put away', () {
    final all = defaultTips();
    final slim = defaultTips(hidden: {SlimFeature.pets, SlimFeature.community});
    for (final tip in [appL10n.viewTipPetBubble, appL10n.viewTipPetPlay]) {
      expect(all, contains(tip));
      expect(slim, isNot(contains(tip)));
    }
    expect(all.length - slim.length, 2);
  });

  testWidgets('设置 › 界面: a switch puts it away and brings it back', (tester) async {
    await tester.pumpWidget(_app(const Scaffold(body: SingleChildScrollView(child: SlimModeSection()))));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(SlimModeSection)));
    expect(find.text('精简模式'), findsOneWidget);
    for (final feature in SlimFeature.values) {
      expect(find.byKey(ValueKey('slim-${feature.name}')), findsOneWidget);
    }

    await tester.tap(find.byKey(const ValueKey('slim-pets')));
    await tester.pumpAndSettle();
    expect(container.read(slimModeProvider).hidden, {SlimFeature.pets});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(SlimModeController.key), ['pets']);

    await tester.tap(find.byKey(const ValueKey('slim-pets')));
    await tester.pumpAndSettle();
    expect(container.read(slimModeProvider).on, isFalse);
  });
}
