import 'dart:ui' as ui;

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/desktop/ui/desktop_bits.dart';
import 'package:dsh_app/desktop/ui/desktop_frame.dart';
import 'package:dsh_app/desktop/ui/desktop_layout_state.dart';
import 'package:dsh_app/desktop/ui/desktop_sidebar.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/pets/pet_sheets.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/ui/chat/chat_chrome.dart';
import 'package:dsh_app/ui/common/progressive_blur.dart';
import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_app/ui/pets/pet_perch.dart';
import 'package:dsh_app/ui/pets/pet_sprite.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../pets/support.dart';
import '../shell/adaptive/support.dart';
import 'support.dart';

void main() {
  setUpAll(loadDesktopFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });

  tearDown(() {
    thawClocks();
    PetSheets.instance.clear();
  });

  group('ProgressiveBlur desktop Skia soft veil', () {
    testWidgets('desktop Skia uses a gradient veil with zero BackdropFilters; mobile keeps stepped fallback', (
      tester,
    ) async {
      expect(ui.ImageFilter.isShaderFilterSupported, isFalse);

      Widget harness({required double occludedEdge}) => MaterialApp(
        theme: buildLightTheme(),
        home: AppMotionScope(
          fluid: true,
          progressiveBlur: true,
          child: Scaffold(
            body: SizedBox(
              width: 400,
              height: 80,
              child: ProgressiveBlur(
                direction: AxisDirection.up,
                height: 56,
                maxSigma: 8,
                occludedEdge: occludedEdge,
              ),
            ),
          ),
        ),
      );

      debugDesktop = false;
      await tester.pumpWidget(harness(occludedEdge: 0));
      expect(find.byType(BackdropFilter), findsNWidgets(ProgressiveBlur.maxFallbackLayers));

      debugDesktop = true;
      addTearDown(() => debugDesktop = false);
      await tester.pumpWidget(harness(occludedEdge: 0));
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.descendant(of: find.byType(ProgressiveBlur), matching: find.byType(DecoratedBox)), findsOneWidget);

      await tester.pumpWidget(harness(occludedEdge: 56));
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.descendant(of: find.byType(ProgressiveBlur), matching: find.byType(DecoratedBox)), findsNothing);
    });
  });

  group('GlassSurface desktop Skia blur and shadow fast paths', () {
    testWidgets('desktop Skia resolves a single shared unbounded blur config capped at desktopSkiaMaxBlurSigma', (
      tester,
    ) async {
      debugDesktop = true;
      addTearDown(() => debugDesktop = false);

      GlassFinish? chromeA;
      GlassFinish? chromeB;
      GlassFinish? cappedRef;
      const cappedStyle = GlassStyle(
        fill: Color(0xB3FFFFFF),
        fallbackFill: Color(0xF5FFFFFF),
        hairline: Color(0x14000000),
        rim: Color(0xD9FFFFFF),
        blurSigma: GlassSurface.desktopSkiaMaxBlurSigma,
        saturation: 1.0,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                const a = GlassSurface(tier: GlassTier.chrome, grouped: true, stadium: true);
                const b = GlassSurface(tier: GlassTier.chrome, grouped: true, circle: true);
                const ref = GlassSurface(tier: GlassTier.chrome, style: cappedStyle, grouped: true);
                chromeA = a.resolveFinish(context);
                chromeB = b.resolveFinish(context);
                cappedRef = ref.resolveFinish(context);
                return BackdropGroup(
                  child: Column(
                    children: [
                      const SizedBox(width: 140, height: 44, child: a),
                      const SizedBox(width: 44, height: 44, child: b),
                      const SizedBox(
                        width: 180,
                        height: 52,
                        child: GlassSurface(tier: GlassTier.chrome),
                      ),
                      SizedBox(
                        width: 160,
                        height: 48,
                        child: GlassSurface(
                          tier: GlassTier.card,
                          style: DshSurfaces.of(context).chrome,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();

      expect(chromeA?.filter, isNotNull);
      expect(chromeA!.filter!.filter, isNotNull);
      expect(identical(chromeA!.filter, chromeB!.filter), isTrue);
      expect(identical(chromeA!.filter, cappedRef!.filter), isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('DesktopFrame fold and resize rebuild isolation', () {
    testWidgets('sidebar fold does not rebuild chat viewport, theme dependents, or unmount DrawerSessionList', (
      tester,
    ) async {
      useDesktop(tester, const Size(1280, 800));
      mockClipboard(tester);
      var chatBuilds = 0;

      final chatProbe = Builder(
        builder: (context) {
          chatBuilds++;
          Theme.of(context);
          final vp = ChatViewport.of(context);
          return ColoredBox(
            color: vp.narrow ? Colors.red : Colors.transparent,
            child: const SizedBox.expand(),
          );
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: desktopOverrides(),
          child: MaterialApp(
            theme: buildLightTheme(),
            locale: AppLocale.zhCN,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
            home: DesktopFrame(chat: chatProbe, panel: null),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      final sessionListElementBefore = tester.element(find.byType(DrawerSessionList));
      expect(tester.getSize(find.byType(DesktopSidebar)).width, DesktopLayout.defaultWidth);

      chatBuilds = 0;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

      final widths = <double>[];
      for (var i = 0; i < 35; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        widths.add(tester.getSize(find.byType(DesktopSidebar)).width);
      }

      expect(widths.last, DesktopLayout.foldedWidth);
      expect(widths.any((w) => w < DesktopLayout.defaultWidth && w > DesktopLayout.foldedWidth), isTrue);
      expect(chatBuilds, 0, reason: 'sidebar fold must not rebuild chat or invalidate memoized desktop theme');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      for (var i = 0; i < 35; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.getSize(find.byType(DesktopSidebar)).width, DesktopLayout.defaultWidth);
      expect(tester.element(find.byType(DrawerSessionList)), same(sessionListElementBefore));
      expect(chatBuilds, 0);
    });
  });

  group('DesktopHover and StatusDot isolation', () {
    testWidgets('DesktopHover wraps its animated container in a RepaintBoundary', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: DesktopHover(onTap: () {}, child: const Text('Row')),
          ),
        ),
      );
      expect(
        find.descendant(of: find.byType(DesktopHover), matching: find.byType(RepaintBoundary)),
        findsAtLeastNWidgets(1),
      );
    });

    testWidgets('desktop StatusDot pulses via 15 Hz stepped animation inside RepaintBoundary and stops cleanly', (
      tester,
    ) async {
      debugDesktop = true;
      addTearDown(() => debugDesktop = false);

      final tone = ValueNotifier(StatusTone.busy);
      final ticking = ValueNotifier(true);
      addTearDown(tone.dispose);
      addTearDown(ticking.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: ticking,
              builder: (_, enabled, _) => TickerMode(
                enabled: enabled,
                child: ValueListenableBuilder<StatusTone>(
                  valueListenable: tone,
                  builder: (_, t, _) => StatusDot(tone: t),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final fadeFinder = find.descendant(of: find.byType(StatusDot), matching: find.byType(FadeTransition));
      expect(fadeFinder, findsOneWidget);
      expect(
        find.descendant(of: find.byType(StatusDot), matching: find.byType(RepaintBoundary)),
        findsOneWidget,
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
      final anim = tester.widget<FadeTransition>(fadeFinder).opacity;
      final initial = anim.value;
      await tester.pump(const Duration(milliseconds: 200));
      expect(anim.value, lessThan(initial));

      ticking.value = false;
      await tester.pump();
      final paused = anim.value;
      await tester.pump(const Duration(milliseconds: 300));
      expect(anim.value, paused);

      ticking.value = true;
      tone.value = StatusTone.ok;
      await tester.pump();
      tone.value = StatusTone.busy;
      await tester.pump();
      expect(tester.widget<FadeTransition>(fadeFinder).opacity, same(anim));

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('PetLayer settled polling and PetSprite minFrameMs striding', () {
    testWidgets('PetLayer settles post-frame polling when idle and wakes on perch or metric changes', (tester) async {
      usePhoneView(tester);
      final clock = TestClock();
      await warmSheets(tester, deepy, [deepy.animFor(PetStateName.idle)]);
      await tester.pumpWidget(
        testApp(
          const ChatBottomHarness(),
          overrides: [
            ...petOverrides(pack: deepy, clock: clock),
            harnessConfigProvider.overrideWith(() => HarnessConfigController(const HarnessConfig())),
          ],
        ),
      );
      final container = ProviderScope.containerOf(tester.element(find.byType(ChatBottomHarness)));
      for (var i = 0; i < 8; i++) {
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }
      expect(petLayer(tester).perch, PerchKind.composer);
      expect(petLayer(tester).isPolling, isFalse, reason: 'must not keep an infinite post-frame poll loop at rest');

      container.read(harnessConfigProvider.notifier).set(const HarnessConfig(strip: true));
      await tester.pump();
      await tester.pump();
      expect(petLayer(tester).perch, PerchKind.strip);
      for (var i = 0; i < 32; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(petLayer(tester).hopping, isFalse);
      expect(petLayer(tester).isPolling, isFalse, reason: 'returns to settled state after hop finishes');
    });

    testWidgets('PetSprite minFrameMs strides high-rate loops while preserving real-time cycle speed', (tester) async {
      final idle = deepy.animFor(PetStateName.idle);
      expect(idle.frames.first.ms, 50);
      await warmSheets(tester, deepy, [idle]);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: PetSprite(pack: deepy, anim: idle, scale: 1, minFrameMs: 120),
            ),
          ),
        ),
      );
      final state = tester.state<PetSpriteState>(find.byType(PetSprite));
      expect(state.frame, 0);

      await tester.pump(const Duration(milliseconds: 100));
      expect(state.frame, 0);

      await tester.pump(const Duration(milliseconds: 50));
      expect(state.frame, 3);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
