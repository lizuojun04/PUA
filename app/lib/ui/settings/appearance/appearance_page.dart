import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/appearance_state.dart';
import '../../../state/settings_state.dart';
import '../../../ui_config/ui_config.dart';
import '../../../wallpaper/wallpaper_import.dart';
import '../../common/expand_reveal.dart';
import '../../common/pressable.dart';
import '../../shell/page_frame.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../settings_widgets.dart';
import 'app_icon_picker.dart';
import 'client_plugins_section.dart';
import 'hue_slider.dart';
import 'icon_shortcut_sheet.dart';
import 'launch_screen_section.dart';
import 'theme_packs_section.dart';
import 'tile_style_picker.dart';
import 'wallpaper_section.dart';

export 'hue_slider.dart' show HueSlider;

class AppearanceEntryTile extends ConsumerWidget {
  const AppearanceEntryTile({super.key, this.tint = 0});

  final int tint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final accent = ref.watch(accentProvider);
    final style = ref.watch(activeClientStyleProvider);
    final seed = style.colors['accent'] ?? accent.seedFor(Theme.of(context).brightness);
    final requested = ref.watch(uiThemeModeProvider.select((s) => s.value));
    final mode = switch (style.fixedMode ?? requested) {
      ThemeMode.light => l10n.commonLight,
      ThemeMode.dark => l10n.commonDark,
      ThemeMode.system => l10n.commonFollowSystem,
    };
    return SettingsTile(
      icon: AppIcons.theme,
      tint: tint,
      spot: SettingsIndex.entry(SettingsPageId.appearance),
      value: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AccentDot(color: seed, size: 10),
          const SizedBox(width: 6),
          Text('${accent.label} · $mode'),
        ],
      ),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AppearancePage())),
    );
  }
}

class AppearancePage extends ConsumerWidget {
  const AppearancePage({super.key, this.showThemePacks});

  final bool? showThemePacks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final appearance = ref.watch(appearanceProvider);
    final wallpaper = ref.watch(wallpaperAccentProvider).value;
    final includeThemePacks = showThemePacks ?? ThemeRevealHost.presentIn(context);
    return AppPage.list(
      title: l10n.pluginsTheme,
      children: [
        SettingsSection(
          title: l10n.hubThemeLightDark,
          children: [SpotAnchor(spot: Spots.darkMode, child: const ThemeModePicker())],
        ),
        SettingsSection(
          title: l10n.pluginsColors,
          children: [
            SpotAnchor(spot: Spots.accent, child: const PalettePicker()),
            ExpandReveal(open: appearance.source == AccentSource.custom, child: const CustomAccentPanel()),
            if (wallpaper != null) _WallpaperRow(wallpaper: wallpaper, on: appearance.source == AccentSource.wallpaper),
          ],
        ),
        SettingsSection(
          title: l10n.pluginsFeatureIcons,
          children: [SpotAnchor(spot: Spots.tileStyle, child: const TileStylePicker())],
        ),
        SettingsSection(
          title: l10n.pluginsAppIcon,
          children: [
            SpotAnchor(spot: Spots.appIcon, child: const AppIconPicker()),
            const IconShortcutTile(),
          ],
        ),
        SettingsSection(
          title: l10n.launchScreenTitle,
          footer: Text(l10n.launchFooter),
          children: [SpotAnchor(spot: Spots.launchScreen, child: const LaunchScreenSection())],
        ),
        SettingsSection(
          title: l10n.wallpaperTitle,
          footer: Text(WallpaperImport.videosHere ? l10n.wallpaperFooterMedia : l10n.wallpaperFooter),
          children: [SpotAnchor(spot: Spots.wallpaper, child: const WallpaperSection())],
        ),
        if (includeThemePacks) ...[
          const ClientPluginsSection(),
          SettingsSection(
            title: AppLocale.usesEnglishFallback ? 'Theme Packs & Workshop' : '主题包与创意工坊',
            children: const [ThemePacksSection()],
          ),
        ],
      ],
    );
  }
}

abstract final class PickerGrid {
  static const inset = 16.0;
  static const gap = 12.0;
  static const labelGap = 8.0;

  static TextStyle labelStyle(BuildContext context, {required bool selected}) {
    final theme = Theme.of(context);
    return theme.textTheme.labelMedium!.copyWith(
      color: selected ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
    );
  }
}


class ThemeModePicker extends ConsumerWidget {
  const ThemeModePicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final modes = [
      (ThemeMode.light, l10n.commonLight),
      (ThemeMode.dark, l10n.commonDark),
      (ThemeMode.system, l10n.commonFollowSystem),
    ];
    final mode = ref.watch(uiThemeModeProvider);
    final style = ref.watch(activeClientStyleProvider);
    final (light, dark) = _themesFor(ref.watch(accentProvider), ref.watch(activeThemePackProvider), style);
    const room = _ModeTile.room;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        PickerGrid.inset - room,
        PickerGrid.inset - room,
        PickerGrid.inset - room,
        PickerGrid.inset,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (mode.fromUiJson)
            const Padding(
              padding: EdgeInsets.only(left: room, right: room, bottom: 8),
              child: Align(alignment: Alignment.centerLeft, child: FromUiJsonBadge(UiSettingKey.themeMode)),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, (m, label)) in modes.indexed) ...[
                if (i > 0) const SizedBox(width: PickerGrid.gap - 2 * room),
                Expanded(
                  child: _ModeTile(
                    label: label,
                    selected: (style.fixedMode ?? mode.value) == m,
                    enabled: !mode.fromUiJson,
                    light: m == ThemeMode.dark ? null : light,
                    dark: m == ThemeMode.light ? null : dark,
                    onTap: () => unawaited(
                      ThemeRevealHost.run(context, () async {
                        if (style.fixedMode != null && style.fixedMode != m) {
                          await ref.read(appearanceProvider.notifier).selectThemePack(null);
                        }
                        if (context.mounted) await ref.read(settingsProvider.notifier).setThemeMode(m);
                      }),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

(ThemeData, ThemeData) _themesFor(AppAccent accent, ThemePack? pack, ClientStyle style) {
  final key = (accent, pack, style);
  final hit = _themeCache[key];
  if (hit != null) return hit;
  if (_themeCache.length > 6) _themeCache.clear();
  return _themeCache[key] = (
    buildLightTheme(accent: accent, themePack: pack, clientStyle: style),
    buildDarkTheme(accent: accent, themePack: pack, clientStyle: style),
  );
}

final _themeCache = <(AppAccent, ThemePack?, ClientStyle), (ThemeData, ThemeData)>{};

class _ModeTile extends StatelessWidget {
  const _ModeTile({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.enabled,
    this.light,
    this.dark,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool enabled;

  final ThemeData? light;
  final ThemeData? dark;

  static const ring = 2.0;
  static const gap = 3.0;

  static const room = ring + gap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final quick = AppMotion.of(context, AppMotion.quick);
    final fade = AppMotion.of(context, AppMotion.standard);
    Widget preview(ThemeData? end) => end == null
        ? const SizedBox.shrink()
        : TweenAnimationBuilder<ThemeData>(
            tween: ThemeDataTween(end: end),
            duration: fade,
            curve: AppMotion.std,
            builder: (context, t, _) => CustomPaint(painter: _PhonePainter(t), size: Size.infinite),
          );
    final content = Column(
      children: [
        AspectRatio(
          aspectRatio: 0.8,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: selected ? 1.0 : 0.0),
            duration: AppMotion.of(context, AppMotion.quick),
            curve: AppMotion.std,
            builder: (context, ringAlpha, child) => CustomPaint(
              foregroundPainter: _RingPainter(
                color: scheme.primary.withValues(alpha: ringAlpha),
                width: ring,
                radius: AppShape.md + ring + gap,
              ),
              child: child,
            ),
            child: Padding(
              padding: const EdgeInsets.all(room),
              child: ClipRSuperellipse(
                key: ValueKey('theme-mode-$label'),
                borderRadius: AppShape.radiusMd,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (light != null) preview(light),
                    if (dark != null)
                      ClipRect(clipper: light == null ? null : const _RightHalf(), child: preview(dark)),
                    DecoratedBox(
                      decoration: ShapeDecoration(
                        shape: RoundedSuperellipseBorder(
                          borderRadius: AppShape.radiusMd,
                          side: BorderSide(color: scheme.outlineVariant, width: 0.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: PickerGrid.labelGap - room),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: AnimatedDefaultTextStyle(
            duration: quick,
            style: PickerGrid.labelStyle(context, selected: selected),
            child: Text(label, textAlign: TextAlign.center, maxLines: 1),
          ),
        ),
      ],
    );
    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: enabled ? onTap : null,
      child: Pressable(
        onTap: onTap,
        enabled: enabled,
        child: enabled ? content : Opacity(opacity: 0.5, child: content),
      ),
    );
  }
}

class _RightHalf extends CustomClipper<Rect> {
  const _RightHalf();

  @override
  Rect getClip(Size size) => Rect.fromLTWH(size.width / 2, 0, size.width / 2, size.height);

  @override
  bool shouldReclip(_RightHalf oldClipper) => false;
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.color, required this.width, required this.radius});

  final Color color;
  final double width;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (color.a == 0) return;
    final rect = (Offset.zero & size).deflate(width / 2);
    canvas.drawRSuperellipse(
      RSuperellipse.fromRectAndRadius(rect, Radius.circular(radius - width / 2)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color || old.width != width || old.radius != radius;
}

class _PhonePainter extends CustomPainter {
  _PhonePainter(this.theme);

  final ThemeData theme;

  @override
  void paint(Canvas canvas, Size size) {
    final s = theme.extension<DshSurfaces>()!;
    final scheme = theme.colorScheme;
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [s.backdropTop, s.backdropBottom],
        ).createShader(rect),
    );
    void glow(Offset c, double r, Color color) {
      final b = Rect.fromCircle(center: c, radius: r);
      canvas.drawRect(b, Paint()..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)]).createShader(b));
    }

    glow(Offset(w * 0.92, 0), h * 0.7, s.glowPrimary);
    glow(Offset(0, h), h * 0.62, s.glowSecondary);

    final glass = Paint()..color = s.chrome.fallbackFill;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5
      ..color = s.chrome.hairline;
    final unit = w / 100;

    final header = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(w / 2, 12 * unit), width: 44 * unit, height: 9 * unit),
      const Radius.circular(99),
    );
    canvas
      ..drawRRect(header, glass)
      ..drawRRect(header, edge);

    final ink = Paint()..color = scheme.onSurface.withValues(alpha: theme.brightness == Brightness.dark ? 0.26 : 0.2);
    RRect bar(double x, double y, double width, double height) =>
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, width, height), Radius.circular(height / 2));

    final bubble = RRect.fromRectAndRadius(
      Rect.fromLTWH(w - 12 * unit - 46 * unit, 30 * unit, 46 * unit, 15 * unit),
      Radius.circular(6 * unit),
    );
    canvas.drawRRect(bubble, Paint()..color = s.userBubble);
    canvas.drawRRect(bar(w - 12 * unit - 38 * unit, 35.5 * unit, 30 * unit, 4 * unit), ink);
    canvas.drawRRect(bar(12 * unit, 54 * unit, 66 * unit, 4.5 * unit), ink);
    canvas.drawRRect(bar(12 * unit, 63 * unit, 76 * unit, 4.5 * unit), ink);
    canvas.drawRRect(bar(12 * unit, 72 * unit, 48 * unit, 4.5 * unit), ink);

    final composerH = 15 * unit;
    final composer = RRect.fromRectAndRadius(
      Rect.fromLTWH(8 * unit, h - 8 * unit - composerH, w - 16 * unit, composerH),
      const Radius.circular(99),
    );
    canvas
      ..drawRRect(composer, glass)
      ..drawRRect(composer, edge);
    final send = composer.outerRect;
    canvas.drawCircle(
      Offset(send.right - send.height / 2, send.center.dy),
      send.height / 2 - 2.5 * unit,
      Paint()..color = scheme.primary,
    );
  }

  @override
  bool shouldRepaint(_PhonePainter old) => old.theme != theme;
}


class PalettePicker extends ConsumerWidget {
  const PalettePicker({super.key, this.custom = true});

  final bool custom;

  static double heightFor(BuildContext context) {
    final label = PickerGrid.labelStyle(context, selected: true);
    final line = MediaQuery.textScalerOf(context).scale(label.fontSize!) * (label.height ?? 1.35);
    return 2 * PickerGrid.inset + disc + 2 * (ringGap + ringWidth) + PickerGrid.labelGap + line;
  }

  static const disc = 30.0;
  static const ringGap = 2.5;
  static const ringWidth = 2.0;
  static const slot = 52.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final appearance = ref.watch(appearanceProvider);
    final notifier = ref.read(appearanceProvider.notifier);
    final brightness = Theme.of(context).brightness;
    final customAccent = AppAccent.derive(Color(appearance.customColor));
    bool chosen(AppAccent p) => appearance.source == AccentSource.preset && appearance.presetId == p.id;
    final items = [
      for (final p in AppAccent.presets)
        _Swatch(
          label: p.label,
          selected: chosen(p),
          color: p.seedFor(brightness),
          onTap: () => unawaited(notifier.selectPreset(p.id)),
        ),
      if (custom)
        _Swatch(
          label: l10n.pluginsCustomColor,
          selected: appearance.source == AccentSource.custom,
          color: customAccent.seedFor(brightness),
          wheel: true,
          onTap: () => unawaited(notifier.selectCustom()),
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        const ringSide = disc + 2 * (ringGap + ringWidth);
        final step = (constraints.maxWidth - 2 * PickerGrid.inset - ringSide) / (items.length - 1);
        final width = math.max(ringSide, math.min(slot, step));
        final side = PickerGrid.inset - (width - ringSide) / 2;
        final slots = [for (final item in items) SizedBox(width: width, child: item)];
        return Padding(
          padding: EdgeInsets.fromLTRB(side, PickerGrid.inset, side, PickerGrid.inset),
          child: custom
              ? Wrap(alignment: WrapAlignment.spaceBetween, runSpacing: PickerGrid.gap, children: slots)
              : Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: slots,
                ),
        );
      },
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
    this.wheel = false,
  });

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  final bool wheel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final quick = AppMotion.of(context, AppMotion.quick);
    const size = PalettePicker.disc + 2 * (PalettePicker.ringGap + PalettePicker.ringWidth);
    return Semantics(
      button: true,
      selected: selected,
      label: l10n.pluginsColorLabel(label),
      excludeSemantics: true,
      onTap: onTap,
      child: Pressable(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: size,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: selected ? 1 : 0),
                duration: quick,
                curve: AppMotion.std,
                builder: (context, t, _) => CustomPaint(
                  painter: _SwatchPainter(
                    color: color,
                    ring: t,
                    wheel: wheel ? hueWheelColors(theme.brightness) : null,
                    hole: _cardColor(context),
                    edge: scheme.onSurface.withValues(alpha: 0.08),
                  ),
                ),
              ),
            ),
            const SizedBox(height: PickerGrid.labelGap),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: AnimatedDefaultTextStyle(
                duration: quick,
                style: PickerGrid.labelStyle(context, selected: selected),
                child: Text(label, maxLines: 1),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Color _cardColor(BuildContext context) {
  final s = DshSurfaces.of(context);
  return Color.alphaBlend(s.card.fill, Color.lerp(s.backdropTop, s.backdropBottom, 0.5)!);
}

class _SwatchPainter extends CustomPainter {
  _SwatchPainter({required this.color, required this.ring, required this.hole, required this.edge, this.wheel});

  final Color color;

  final double ring;
  final Color hole;
  final Color edge;
  final List<Color>? wheel;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    const r = PalettePicker.disc / 2;
    if (ring > 0) {
      canvas.drawCircle(
        c,
        r + PalettePicker.ringGap + PalettePicker.ringWidth / 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = PalettePicker.ringWidth
          ..color = color.withValues(alpha: ring),
      );
    }
    final wheel = this.wheel;
    if (wheel == null) {
      canvas.drawCircle(c, r, Paint()..color = color);
    } else {
      final bounds = Rect.fromCircle(center: c, radius: r);
      canvas.drawCircle(c, r, Paint()..shader = SweepGradient(colors: wheel).createShader(bounds));
      canvas.drawCircle(c, r * 0.62, Paint()..color = hole);
      canvas.drawCircle(c, r * 0.44, Paint()..color = color);
    }
    canvas.drawCircle(
      c,
      r - 0.25,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..color = edge,
    );
  }

  @override
  bool shouldRepaint(_SwatchPainter old) =>
      old.color != color || old.ring != ring || old.hole != hole || old.edge != edge || old.wheel != wheel;
}

class AccentDot extends StatelessWidget {
  const AccentDot({super.key, required this.color, this.size = 12});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: DecoratedBox(
      decoration: ShapeDecoration(
        color: color,
        shape: CircleBorder(
          side: BorderSide(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08), width: 0.5),
        ),
      ),
    ),
  );
}


class CustomAccentPanel extends ConsumerWidget {
  const CustomAccentPanel({super.key});

  static List<(double, double, String)> get suggestions => _suggestions(appL10n);

  static List<(double, double, String)> _suggestions(L10n l10n) => [
    (22.0, 0.10, l10n.pluginsCoral),
    (355.0, 0.10, l10n.pluginsRouge),
    (52.0, 0.075, l10n.pluginsOchre),
    (135.0, 0.075, l10n.pluginsMoss),
    (215.0, 0.09, l10n.pluginsLake),
    (282.0, 0.12, l10n.pluginsIndigo),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final choices = _suggestions(l10n);
    final appearance = ref.watch(appearanceProvider);
    final notifier = ref.read(appearanceProvider.notifier);
    final brightness = Theme.of(context).brightness;
    final pick = Color(appearance.customColor);
    return Padding(
      padding: const EdgeInsets.fromLTRB(PickerGrid.inset, 0, PickerGrid.inset, PickerGrid.inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HueSlider(
            hue: Oklch.fromColor(pick).h,
            brightness: brightness,
            onChanged: (h) => unawaited(notifier.selectCustom(AppAccent.hueColor(h).toARGB32())),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final (hue, chroma, name) in choices)
                Builder(
                  builder: (context) {
                    final color = AppAccent.hueColor(hue, chroma: chroma);
                    final selected = appearance.customColor == color.toARGB32();
                    return Semantics(
                      button: true,
                      selected: selected,
                      label: name,
                      excludeSemantics: true,
                      child: Pressable(
                        onTap: () => unawaited(notifier.selectCustom(color.toARGB32())),
                        child: SizedBox.square(
                          dimension: 36,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(end: selected ? 1 : 0),
                            duration: AppMotion.of(context, AppMotion.quick),
                            builder: (context, t, _) => CustomPaint(
                              painter: _ChipPainter(
                                color: AppAccent.guardedSeed(color, brightness),
                                ring: t,
                                edge: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChipPainter extends CustomPainter {
  _ChipPainter({required this.color, required this.ring, required this.edge});

  final Color color;
  final double ring;
  final Color edge;

  static const radius = 11.0;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    if (ring > 0) {
      canvas.drawCircle(
        c,
        radius + 2.5 + 1,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color.withValues(alpha: ring),
      );
    }
    canvas.drawCircle(c, radius, Paint()..color = color);
    canvas.drawCircle(
      c,
      radius - 0.25,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..color = edge,
    );
  }

  @override
  bool shouldRepaint(_ChipPainter old) => old.color != color || old.ring != ring || old.edge != edge;
}


class _WallpaperRow extends ConsumerWidget {
  const _WallpaperRow({required this.wallpaper, required this.on});

  final Color wallpaper;
  final bool on;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final notifier = ref.read(appearanceProvider.notifier);
    final seed = AppAccent.derive(
      wallpaper,
      id: AppAccent.wallpaperId,
      label: l10n.pluginsWallpaper,
    ).seedFor(Theme.of(context).brightness);
    void set(bool v) => unawaited(v ? notifier.selectWallpaper() : notifier.leaveWallpaper());
    return MergeSemantics(
      child: SettingsTile(
        title: l10n.pluginsFollowWallpaper,
        value: AccentDot(color: seed),
        onTap: () => set(!on),
        trailing: Switch.adaptive(value: on, onChanged: feelToggle(set)),
      ),
    );
  }
}
