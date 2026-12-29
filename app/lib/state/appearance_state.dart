import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import '../plugins/client_plugins.dart';
import '../themes/accent.dart';
import '../themes/client_style.dart';
import '../themes/theme_library.dart';
import '../themes/theme_pack.dart';

enum AccentSource {
  preset,

  custom,

  wallpaper,
}

class AppearanceSettings {
  const AppearanceSettings({
    this.source = AccentSource.preset,
    this.presetId = 'mist',
    this.customColor = defaultCustom,
    this.themePackId,
    this.iconPluginId,
    this.loaded = false,
  });

  final AccentSource source;

  final String presetId;

  final int customColor;

  final String? themePackId;
  final String? iconPluginId;
  final bool loaded;

  static const defaultCustom = 0xFF5F7A55;

  AppearanceSettings copyWith({
    AccentSource? source,
    String? presetId,
    int? customColor,
    String? themePackId,
    bool clearThemePack = false,
    String? iconPluginId,
    bool clearIconPlugin = false,
    bool? loaded,
  }) => AppearanceSettings(
    source: source ?? this.source,
    presetId: presetId ?? this.presetId,
    customColor: customColor ?? this.customColor,
    themePackId: clearThemePack ? null : (themePackId ?? this.themePackId),
    iconPluginId: clearIconPlugin ? null : (iconPluginId ?? this.iconPluginId),
    loaded: loaded ?? this.loaded,
  );
}

class AppearanceController extends Notifier<AppearanceSettings> {
  static const _sourceKey = 'appearance.accent_source';
  static const _presetKey = 'appearance.preset';
  static const _customKey = 'appearance.custom_color';
  static const _themePackKey = 'appearance.theme_pack';
  static const _iconPluginKey = 'appearance.icon_plugin';

  static const notifyColorKey = 'appearance.notify_color';

  late Future<void> _loaded;

  @override
  AppearanceSettings build() {
    _loaded = _load();
    return const AppearanceSettings();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      final source = AccentSource.values.asNameMap()[prefs.getString(_sourceKey)] ?? AccentSource.preset;
      state = AppearanceSettings(
        source: source,
        presetId: AppAccent.preset(prefs.getString(_presetKey)).id,
        customColor: prefs.getInt(_customKey) ?? AppearanceSettings.defaultCustom,
        themePackId: prefs.getString(_themePackKey),
        iconPluginId: prefs.getString(_iconPluginKey),
        loaded: true,
      );
    } catch (_) {
      if (ref.mounted) state = state.copyWith(loaded: true);
    }
  }

  Future<void> _save(AppearanceSettings next, Future<void> Function(SharedPreferences prefs) write) async {
    await _loaded;
    if (!ref.mounted) return;
    state = next.copyWith(loaded: true);
    try {
      await write(await SharedPreferences.getInstance());
    } catch (_) {
    }
  }

  Future<void> selectPreset(String id) =>
      _save(state.copyWith(source: AccentSource.preset, presetId: id, clearThemePack: true), (p) async {
        await p.setString(_sourceKey, AccentSource.preset.name);
        await p.setString(_presetKey, id);
        await p.remove(_themePackKey);
      });

  Future<void> selectCustom([int? color]) =>
      _save(state.copyWith(source: AccentSource.custom, customColor: color, clearThemePack: true), (p) async {
        await p.setString(_sourceKey, AccentSource.custom.name);
        if (color != null) await p.setInt(_customKey, color);
        await p.remove(_themePackKey);
      });

  Future<void> selectWallpaper() => _save(
    state.copyWith(source: AccentSource.wallpaper, clearThemePack: true),
    (p) async {
      await p.setString(_sourceKey, AccentSource.wallpaper.name);
      await p.remove(_themePackKey);
    },
  );

  Future<void> selectThemePack(String? id) => _save(
    state.copyWith(themePackId: id, clearThemePack: id == null),
    (p) async {
      if (id == null || id.isEmpty) {
        await p.remove(_themePackKey);
      } else {
        await p.setString(_themePackKey, id);
      }
    },
  );

  Future<void> selectIconPlugin(String? id) => _save(
    state.copyWith(iconPluginId: id, clearIconPlugin: id == null),
    (p) async {
      if (id == null) {
        await p.remove(_iconPluginKey);
      } else {
        await p.setString(_iconPluginKey, id);
      }
    },
  );

  Future<void> removeClientPlugin(ClientPlugin plugin) async {
    await _loaded;
    await ref.read(clientPluginStoreProvider).remove(plugin);
    if (state.themePackId == plugin.themeId) await selectThemePack(null);
    if (state.iconPluginId == plugin.id) await selectIconPlugin(null);
    ref.invalidate(clientPluginCatalogProvider);
  }

  Future<void> leaveWallpaper() => selectPreset(state.presetId);
}

final appearanceProvider = NotifierProvider<AppearanceController, AppearanceSettings>(AppearanceController.new);

class DynamicColorChannel {
  const DynamicColorChannel([this._methods = const MethodChannel('dsh/dynamic_color')]);

  final MethodChannel _methods;

  Future<Color?> wallpaperAccent() async {
    try {
      final palette = await _methods.invokeMapMethod<String, Object?>('palette');
      final value = palette?['accent'] ?? palette?['accentLight'];
      return value is int ? Color(value) : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

final dynamicColorChannelProvider = Provider<DynamicColorChannel>((ref) => const DynamicColorChannel());

final wallpaperAccentProvider = FutureProvider<Color?>((ref) {
  final listener = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(listener.dispose);
  return ref.watch(dynamicColorChannelProvider).wallpaperAccent();
});

class ThemePreviewOverride {
  const ThemePreviewOverride({
    required this.pack,
    this.fonts = const {},
    this.onDispose,
  });

  final ThemePack pack;
  final Map<String, String> fonts;
  final FutureOr<void> Function()? onDispose;
}

class ThemePreviewOverrideController extends Notifier<ThemePreviewOverride?> {
  ThemePreviewOverride? _active;

  @override
  ThemePreviewOverride? build() {
    ref.onDispose(() {
      final current = _active;
      _active = null;
      if (current?.onDispose case final dispose?) {
        unawaited(Future.sync(dispose));
      }
    });
    return null;
  }

  void startThemePreview({
    required ThemePack pack,
    Map<String, String> fonts = const {},
    FutureOr<void> Function()? onDispose,
  }) {
    final previous = _active;
    final next = ThemePreviewOverride(
      pack: pack,
      fonts: Map.unmodifiable(fonts),
      onDispose: onDispose,
    );
    _active = next;
    state = next;
    if (previous?.onDispose case final dispose?) {
      unawaited(Future.sync(dispose));
    }
  }

  void clearThemePreview() {
    final previous = _active;
    if (previous == null) return;
    _active = null;
    state = null;
    if (previous.onDispose case final dispose?) {
      unawaited(Future.sync(dispose));
    }
  }
}

final themePreviewOverrideProvider =
    NotifierProvider<ThemePreviewOverrideController, ThemePreviewOverride?>(
      ThemePreviewOverrideController.new,
    );

final activeClientStyleProvider = Provider<ClientStyle>((ref) {
  final appearance = ref.watch(appearanceProvider);
  final themeId = appearance.themePackId;
  final iconId = appearance.iconPluginId;
  if (iconId == null && themeId?.startsWith(ClientPlugin.themePrefix) != true) return const ClientStyle();
  final installed = ref.watch(clientPluginsProvider).installed;
  final theme = themeId != null &&
          themeId.startsWith(ClientPlugin.themePrefix) &&
          ref.watch(themePreviewOverrideProvider) == null
      ? installed[themeId.substring(ClientPlugin.themePrefix.length)]
      : null;
  return ClientStyle(theme: theme != null && theme.colors.isNotEmpty ? theme : null, icons: installed[iconId]);
});

final activeThemePackProvider = Provider<ThemePack?>((ref) {
  final preview = ref.watch(themePreviewOverrideProvider);
  if (preview != null) return preview.pack;
  final id = ref.watch(appearanceProvider.select((s) => s.themePackId));
  if (id == null || id.isEmpty || id.startsWith(ClientPlugin.themePrefix)) return null;
  final builtIn = ThemePack.builtInById(id);
  if (builtIn != null) return builtIn;
  return ref.watch(themePackByIdProvider(id)).value;
});

final activeThemeFontsProvider = Provider<Map<String, String>>((ref) {
  final preview = ref.watch(themePreviewOverrideProvider);
  if (preview != null) return preview.fonts;
  final id = ref.watch(appearanceProvider.select((s) => s.themePackId));
  if (id == null || id.isEmpty || id.startsWith(ClientPlugin.themePrefix) || ThemePack.builtInById(id) != null) {
    return const {};
  }
  return ref.watch(themeLoadedFontsProvider(id)).value ?? const {};
});

final accentProvider = Provider<AppAccent>((ref) {
  final previewing = ref.watch(themePreviewOverrideProvider) != null;
  final s = ref.watch(appearanceProvider);
  final themePack = ref.watch(activeThemePackProvider);
  if (themePack != null) {
    final packAccent = AppAccent.fromThemePack(themePack);
    if (s.loaded && !previewing) unawaited(_publishNotifyColor(packAccent));
    return packAccent;
  }
  final plugin = ref.watch(activeClientStyleProvider.select((style) => style.theme));
  if (plugin != null) {
    final seed = plugin.colors['accent'] ?? switch (plugin.base) {
      'night' => const Color(0xff7aa2f7),
      'terminal' => const Color(0xff52bdff),
      'plain' => AppAccent.graphite.seed,
      _ => const Color(0xff83b5eb),
    };
    final accent = AppAccent.derive(seed, id: plugin.themeId, label: plugin.name);
    if (s.loaded) unawaited(_publishNotifyColor(accent));
    return accent;
  }
  final preset = AppAccent.preset(s.presetId);
  final accent = switch (s.source) {
    AccentSource.preset => preset,
    AccentSource.custom => AppAccent.derive(Color(s.customColor)),
    AccentSource.wallpaper => switch (ref.watch(wallpaperAccentProvider).value) {
      final c? => AppAccent.derive(c, id: AppAccent.wallpaperId, label: appL10n.stateWallpaper),
      null => preset,
    },
  };
  if (s.loaded && !previewing) unawaited(_publishNotifyColor(accent));
  return accent;
});

int? _published;

Future<void> _publishNotifyColor(AppAccent accent) async {
  final argb = accent.seed.toARGB32();
  if (_published == argb) return;
  _published = argb;
  try {
    await (await SharedPreferences.getInstance()).setInt(AppearanceController.notifyColorKey, argb);
  } catch (_) {
  }
}
