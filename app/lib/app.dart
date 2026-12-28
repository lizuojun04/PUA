import 'dart:async';

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'desktop/platform.dart';
import 'desktop/ui/desktop_scale.dart';
import 'desktop/ui/desktop_notices.dart';
import 'state/phone_operator_state.dart' show phoneOperatorBridgeProvider;
import 'pets/pet_sheets.dart';
import 'l10n/l10n.dart';
import 'performance/performance_state.dart';
import 'performance/refresh_rate.dart';
import 'remote/remote_background.dart';
import 'state/app_info.dart';
import 'state/exec_host_bridge_state.dart' show execHostBridgeStatusProvider;
import 'state/appearance_state.dart';
import 'state/live_activity_state.dart' show liveActivityProvider;
import 'state/locale_state.dart';
import 'state/notify_state.dart' show notifyChannelProvider;
import 'state/settings_state.dart' show settingsProvider;
import 'state/talk_days_state.dart' show talkDaysProvider;
import 'state/tile_style_state.dart';
import 'state/visit_days_state.dart' show visitDaysProvider;
import 'ui/chat/dsh_ui/dsh_ui_model.dart' show DshUiAppAccent;
import 'ui/chat/run_info.dart' show runActivityProvider;
import 'ui/common/side_insets.dart';
import 'ui/fx/bot_avatar/bot_avatar.dart' show BotAvatar;
import 'ui/launch/launch_overlay.dart';
import 'ui/shell/root_gate.dart';
import 'ui/theme/theme.dart';
import 'ui_config/ui_config_state.dart';
import 'usage/usage_stats.dart';

class DshApp extends ConsumerStatefulWidget {
  const DshApp({super.key, this.home});

  final Widget? home;

  @override
  ConsumerState<DshApp> createState() => _DshAppState();
}

class _DshAppState extends ConsumerState<DshApp> with WidgetsBindingObserver {
  AppAccent? _accent;
  Locale? _locale;
  bool? _glassBlur;
  bool? _instantPages;
  bool? _fluid;
  ThemePack? _themePack;
  ClientStyle? _clientStyle;
  Map<String, String> _loadedFonts = const {};
  ThemeData? _light;
  ThemeData? _dark;

  Locale? _shown;

  bool _settled = false;

  bool? _reducedBefore;

  final _layers = GlobalKey(debugLabel: 'app layers');

  @override
  void initState() {
    super.initState();
    ref.read(tileStyleProvider);
    ref.read(usageStatsProvider);
    RefreshRateService.instance.start();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (ref.read(appLanguageProvider) != AppLanguage.system) return;
    setState(() {});
    final channel = ref.read(notifyChannelProvider);
    unawaited(channel.status());
    unawaited(channel.refreshChannels());
  }

  @override
  void didHaveMemoryPressure() {
    PetSheets.instance.trim();
    BotAvatar.clearStillCache();
  }

  @override
  void didChangeAccessibilityFeatures() => setState(() {});

  @override
  void didChangePlatformBrightness() => setState(() {});

  void _themesFor(
    AppAccent accent,
    Locale locale,
    bool glassBlur,
    bool instantPages,
    bool fluid,
    ThemePack? themePack,
    ClientStyle clientStyle,
    Map<String, String> loadedFonts, {
    required bool needDark,
  }) {
    final changed =
        accent != _accent ||
        locale != _locale ||
        glassBlur != _glassBlur ||
        instantPages != _instantPages ||
        fluid != _fluid ||
        themePack != _themePack ||
        clientStyle != _clientStyle ||
        !mapEquals(loadedFonts, _loadedFonts);
    if (changed) {
      _accent = accent;
      _locale = locale;
      _glassBlur = glassBlur;
      _instantPages = instantPages;
      _fluid = fluid;
      _themePack = themePack;
      _clientStyle = clientStyle;
      _loadedFonts = loadedFonts;
      _light = null;
      _dark = null;
      DshUiAppAccent.set((clientStyle.colors['accent'] ?? accent.seed).toARGB32());
    }
    final glyphs = AppLocale.glyphLocaleFor(locale);
    if (needDark) {
      _dark ??= buildDarkTheme(
        accent: accent,
        glyphLocale: glyphs,
        locale: locale,
        glassBlur: glassBlur,
        instantPages: instantPages,
        fluid: fluid,
        themePack: themePack,
        clientStyle: clientStyle,
        loadedFonts: loadedFonts,
      );
    } else {
      _light ??= buildLightTheme(
        accent: accent,
        glyphLocale: glyphs,
        locale: locale,
        glassBlur: glassBlur,
        instantPages: instantPages,
        fluid: fluid,
        themePack: themePack,
        clientStyle: clientStyle,
        loadedFonts: loadedFonts,
      );
    }
  }

  Locale _resolveLocale() {
    final locale = AppLocale.resolve(
      ref.watch(appLanguageProvider).locale,
      WidgetsBinding.instance.platformDispatcher.locales,
    );
    if (locale != _shown) {
      final first = _shown == null;
      _shown = locale;
      AppLocale.use(locale);
      if (!first) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ref.invalidate(runActivityProvider);
          ref.invalidate(liveActivityProvider);
          unawaited(ref.read(notifyChannelProvider).refreshChannels(locale: locale.languageCode));
          _rebuildAll();
        });
      }
    }
    return locale;
  }

  void _rebuildAll() {
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    if (mounted) (context as Element).visitChildren(mark);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.home == null) ref.watch(remoteBackgroundProvider);
    if (Platform.isAndroid) {
      ref.watch(phoneOperatorBridgeProvider);
    }
    if (Platform.isAndroid) {
      ref.listen(execHostBridgeStatusProvider, (_, _) {});
    }
    if (widget.home == null) {
      ref.listen(visitDaysProvider, (_, _) {});
      ref.listen(talkDaysProvider, (_, _) {});
    }
    unawaited(RefreshRateService.instance.setMode(ref.watch(performancePrefsProvider.select((p) => p.refreshRate))));
    final clientStyle = ref.watch(activeClientStyleProvider);
    final requestedMode = ref.watch(uiThemeModeProvider.select((s) => s.value));
    final themeMode = clientStyle.fixedMode ?? requestedMode;
    final appearance = ref.watch(appearanceProvider);
    final waiting =
        !appearance.loaded ||
        (appearance.source == AccentSource.wallpaper && ref.watch(wallpaperAccentProvider).isLoading);
    final locale = _resolveLocale();
    final performance = ref.watch(
      performanceDefaultsProvider.select(
        (p) => (
          blur: p.blur,
          reduceMotion: p.reduceMotion,
          fluidMotion: p.fluidMotion,
          progressiveBlur: p.progressiveBlur,
          textShimmer: p.textShimmer,
          textScramble: p.textScramble,
          dynamicToolbar: p.dynamicToolbar,
        ),
      ),
    );
    final reduced =
        performance.reduceMotion || WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    final fluid = performance.fluidMotion && !reduced;
    FrameClock.instance.enabled = !isDesktop && fluid;
    SteadyFrameBinding.wheelFactor = isDesktop ? ref.watch(settingsProvider.select((s) => s.wheelSpeed)) / 100 : 1;
    SteadyFrameBinding.wheelDuration = isDesktop && !reduced
        ? ref.watch(settingsProvider.select((s) => s.wheelDuration))
        : 0;
    final platformBrightness =
        MediaQuery.maybePlatformBrightnessOf(context) ?? WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final needDark =
        themeMode == ThemeMode.dark || (themeMode == ThemeMode.system && platformBrightness == Brightness.dark);
    _themesFor(
      ref.watch(accentProvider),
      locale,
      performance.blur,
      reduced,
      fluid,
      ref.watch(activeThemePackProvider),
      clientStyle,
      ref.watch(activeThemeFontsProvider),
      needDark: needDark,
    );
    if (!waiting && !_settled) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _settled = true);
    }
    final reducedChanged = _reducedBefore != null && _reducedBefore != reduced;
    _reducedBefore = reduced;
    return MaterialApp(
      title: AppInfo.name,
      debugShowCheckedModeBanner: false,
      theme: _light,
      darkTheme: _dark,
      themeMode: themeMode,
      themeAnimationStyle: _settled && !reduced && !reducedChanged && !ThemeRevealHost.active
          ? AnimationStyle(duration: AppMotion.standard, curve: AppMotion.std)
          : AnimationStyle(duration: Duration.zero),
      locale: AppLocale.delegateLocale(locale),
      supportedLocales: AppLocale.supported,
      localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
      builder: (context, child) {
        final media = MediaQuery.of(context);
        final content = AppMotionScope(
          fluid: fluid,
          progressiveBlur: performance.progressiveBlur && !reduced,
          textShimmer: performance.textShimmer && !reduced,
          textScramble: performance.textScramble && !reduced,
          dynamicToolbar: performance.dynamicToolbar && !reduced,
          child: ThemeRevealHost(
            child: Stack(
              fit: StackFit.expand,
              children: [
                LaunchUnder(
                  child: MirroredSideInsets(child: child!),
                ),
                const LaunchLayer(),
              ],
            ),
          ),
        );
        return MediaQuery(
          key: _layers,
          data: media.copyWith(disableAnimations: media.disableAnimations || performance.reduceMotion),
          child: isDesktop ? DesktopScale(child: DesktopNotices(child: content)) : content,
        );
      },
      home: widget.home ?? const RootGate(),
    );
  }
}
