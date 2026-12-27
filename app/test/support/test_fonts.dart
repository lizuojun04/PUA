import 'dart:io';
import 'dart:ui' show loadFontFromList;

import 'package:flutter/material.dart';

const cjkFamily = 'Noto Sans CJK SC';

const sansFamily = 'Roboto';

bool _loaded = false;

Future<void> loadTestFonts() async {
  if (_loaded) return;
  _loaded = true;
  final flutterRoot =
      Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path;
  final material = '$flutterRoot/bin/cache/artifacts/material_fonts';

  Future<void> face(String path, List<String> families) async {
    final file = File(path);
    if (!file.existsSync()) {
      throw StateError('Test font missing: $path');
    }
    final bytes = file.readAsBytesSync();
    for (final family in families) {
      await loadFontFromList(bytes, fontFamily: family);
    }
  }

  await face('$material/MaterialIcons-Regular.otf', const ['MaterialIcons']);
  await face('assets/fonts/DshIcons.ttf', const ['DshIcons']);
  await face('assets/fonts/SymbolsNerdFontMono-Regular.ttf', const ['NerdSymbols']);
  for (final style in ['Regular', 'Medium', 'Bold', 'Italic']) {
    await face('assets/fonts/JetBrainsMono-$style.ttf', const ['JetBrainsMono']);
  }
  final fontDir = Platform.environment['DSH_TEST_FONT_DIR'] ?? '/usr/share/fonts/noto-cjk';
  const sans = [sansFamily, cjkFamily];
  const aliases = [...sans, 'monospace', 'Noto Sans Mono CJK SC'];
  await face('$fontDir/NotoSansCJK-Light.ttc', sans);
  await face('$fontDir/NotoSansCJK-Regular.ttc', aliases);
  await face('$fontDir/NotoSansCJK-Bold.ttc', aliases);
}

ThemeData withTestFonts(ThemeData theme) {
  TextStyle? named(TextStyle? style) => style?.fontFamily != null ? style : style?.copyWith(fontFamily: sansFamily);

  ButtonStyle? button(ButtonStyle? style) {
    final text = style?.textStyle;
    if (style == null || text == null) return style;
    return style.copyWith(textStyle: WidgetStateProperty.resolveWith((states) => named(text.resolve(states))));
  }

  return theme.copyWith(
    filledButtonTheme: FilledButtonThemeData(style: button(theme.filledButtonTheme.style)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: button(theme.outlinedButtonTheme.style)),
    textButtonTheme: TextButtonThemeData(style: button(theme.textButtonTheme.style)),
    elevatedButtonTheme: ElevatedButtonThemeData(style: button(theme.elevatedButtonTheme.style)),
    chipTheme: theme.chipTheme.copyWith(
      labelStyle: named(theme.chipTheme.labelStyle),
      secondaryLabelStyle: named(theme.chipTheme.secondaryLabelStyle),
    ),
    dialogTheme: theme.dialogTheme.copyWith(
      titleTextStyle: named(theme.dialogTheme.titleTextStyle),
      contentTextStyle: named(theme.dialogTheme.contentTextStyle),
    ),
    snackBarTheme: theme.snackBarTheme.copyWith(contentTextStyle: named(theme.snackBarTheme.contentTextStyle)),
    popupMenuTheme: theme.popupMenuTheme.copyWith(textStyle: named(theme.popupMenuTheme.textStyle)),
    listTileTheme: theme.listTileTheme.copyWith(
      titleTextStyle: named(theme.listTileTheme.titleTextStyle),
      subtitleTextStyle: named(theme.listTileTheme.subtitleTextStyle),
    ),
    tooltipTheme: theme.tooltipTheme.copyWith(textStyle: named(theme.tooltipTheme.textStyle)),
    appBarTheme: theme.appBarTheme.copyWith(titleTextStyle: named(theme.appBarTheme.titleTextStyle)),
    tabBarTheme: theme.tabBarTheme.copyWith(
      labelStyle: named(theme.tabBarTheme.labelStyle),
      unselectedLabelStyle: named(theme.tabBarTheme.unselectedLabelStyle),
    ),
  );
}
