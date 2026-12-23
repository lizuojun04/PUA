import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show FontLoader;

import '../../../l10n/l10n.dart';
import '../../../pets/pet_name_alias.dart';
import '../../../themes/theme_library.dart';
import '../../../themes/theme_pack.dart';
import '../../../themes/theme_pack_validator.dart';
import '../../theme/accent.dart';
import 'theme_packs_section.dart' show themeImportProblemText;

enum ThemeFontRole { ui, reading, heading, code }

enum ThemeImageSlot {
  backdrop('backdrop'),
  hero('hero'),
  assistantAvatar('avatar-assistant'),
  userAvatar('avatar-user');

  const ThemeImageSlot(this.stem);

  final String stem;
}

const _fontExtensions = ['.ttf', '.otf'];

String _t(String zh, String en) => AppLocale.usesEnglishFallback ? en : zh;

Future<({String name, Uint8List bytes})?> _pickBounded(List<String> extensions, int maxBytes) async {
  final picked = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: extensions);
  if (picked == null) return null;
  final length = await picked.length();
  if (length != null && length > maxBytes) throw const ThemeImportException(ThemeImportProblem.tooLarge);
  final builder = BytesBuilder(copy: false);
  await for (final chunk in picked.readAsByteStream()) {
    builder.add(chunk);
    if (builder.length > maxBytes) throw const ThemeImportException(ThemeImportProblem.tooLarge);
  }
  return (name: picked.name, bytes: builder.takeBytes());
}

class ThemeStudioController extends ChangeNotifier {
  ThemeStudioController({this.initial, this.editing = false, this.existingIds = const {}}) {
    final base = initial ?? ThemePack.paper;
    _pack = _opened = editing ? base.copyWith(id: base.publicId) : _remix(base);
    final folder = base.folderPath;
    if (folder != null) {
      try {
        _onDisk = {
          for (final entity in Directory(folder).listSync(followLinks: false))
            if (entity is File) entity.uri.pathSegments.last,
        };
      } on FileSystemException catch (_) {}
    }
  }

  final ThemePack? initial;

  final bool editing;

  final Set<String> existingIds;

  late ThemePack _pack;
  late final ThemePack _opened;
  final List<({ThemePack pack, bool titlesEdited, Map<String, Uint8List> assets})> _history = [];
  static const _maxUndo = 30;
  Set<String> _onDisk = const {};
  bool _titlesEdited = false;
  Directory? _staging;
  int _staged = 0;

  static const blankTemplate = ThemePack(
    id: 'blank-canvas',
    name: '纯净空白',
    titleZh: '纯净空白',
    titleEn: 'Blank Canvas',
    description: 'Clean default surfaces with no pre-filled overrides.',
  );

  ThemePack get pack => _pack;

  bool get canUndo => _history.isNotEmpty;

  final Map<String, Uint8List> assets = {};

  final Map<String, String> fontFamilies = {};

  String? error;

  bool get isDirty => _pack != _opened || assets.isNotEmpty;

  ThemePack get previewPack =>
      _pack.copyWith(id: 'draft-preview', folderPath: _staging?.path, assetRevision: _pack.assetRevision + _staged);

  void _stage(String name, Uint8List bytes) {
    try {
      var folder = _staging;
      if (folder == null) {
        folder = _staging = Directory.systemTemp.createTempSync('dsh-theme-studio-');
        for (final saved in _onDisk) {
          if (themeImageExtensions.any(saved.toLowerCase().endsWith)) {
            File('${_pack.folderPath}/$saved').copySync('${folder.path}/$saved');
          }
        }
      }
      final file = File('${folder.path}/$name')..writeAsBytesSync(bytes);
      evictThemeImage(file);
      _staged++;
    } on FileSystemException catch (_) {}
  }

  @override
  void dispose() {
    try {
      _staging?.deleteSync(recursive: true);
    } on FileSystemException catch (_) {}
    super.dispose();
  }

  ThemePack _remix(ThemePack base) {
    final publicId = base.publicId;
    final stem = publicId.length > 30 ? publicId.substring(0, 30).replaceAll(RegExp(r'-+$'), '') : publicId;
    var id = '$stem-custom';
    for (var n = 2; existingIds.contains(id) || ThemePack.builtInById(id) != null; n++) {
      id = '$stem-custom-$n';
    }
    return ThemePack(
      id: id,
      name: AppLocale.usesEnglishFallback ? '${base.displayName('en')} · Custom' : '${base.name} · 自定义',
      description: base.description,
      palette: base.palette,
      surfaces: base.surfaces,
      typography: base.typography,
      shapes: base.shapes,
      components: base.components,
      emptyState: base.emptyState,
      folderPath: base.folderPath,
      assetRevision: base.assetRevision,
    );
  }

  void _pushUndo() {
    _history.add((pack: _pack, titlesEdited: _titlesEdited, assets: Map<String, Uint8List>.of(assets)));
    if (_history.length > _maxUndo) _history.removeAt(0);
  }

  void _syncStagedAssets(Map<String, Uint8List> previous) {
    final folder = _staging;
    if (folder == null) return;
    final keys = {...previous.keys, ...assets.keys};
    for (final name in keys) {
      final before = previous[name];
      final after = assets[name];
      if (identical(before, after)) continue;
      final file = File('${folder.path}/$name');
      try {
        if (after != null) {
          file.writeAsBytesSync(after);
        } else if (_onDisk.contains(name) && _pack.folderPath != null) {
          File('${_pack.folderPath}/$name').copySync(file.path);
        } else if (file.existsSync()) {
          file.deleteSync();
        }
        evictThemeImage(file);
        _staged++;
      } on FileSystemException catch (_) {}
    }
  }

  void update(ThemePack next, {bool record = true}) {
    if (record && next != _pack) _pushUndo();
    _pack = next;
    error = null;
    notifyListeners();
  }

  void undo() {
    if (_history.isEmpty) return;
    final prevAssets = Map<String, Uint8List>.of(assets);
    final entry = _history.removeLast();
    _pack = entry.pack;
    _titlesEdited = entry.titlesEdited;
    assets
      ..clear()
      ..addAll(entry.assets);
    _syncStagedAssets(prevAssets);
    error = null;
    notifyListeners();
  }

  void applyTemplate(ThemePack template) {
    update(
      _pack.copyWith(
        palette: template.palette,
        surfaces: template.surfaces,
        typography: template.typography,
        shapes: template.shapes,
        components: template.components,
        emptyState: template.emptyState,
      ),
    );
  }

  void clearColorOverrides({required bool dark}) => palette(
    (p) => dark ? p.copyWith(dark: const ThemeColorOverrides()) : p.copyWith(light: const ThemeColorOverrides()),
  );

  void harmonizeFromSeed() => palette(
    (p) => p.copyWith(seedDark: () => null, light: const ThemeColorOverrides(), dark: const ThemeColorOverrides()),
  );

  void randomizeLook([math.Random? rng]) {
    final r = rng ?? math.Random();
    final hue = r.nextInt(360).toDouble();
    final chroma = 0.08 + r.nextDouble() * 0.05;
    final derived = AppAccent.derive(AppAccent.hueColor(hue, chroma: chroma));
    const presets = [
      ThemeSurfacePreset.glass,
      ThemeSurfacePreset.elevated,
      ThemeSurfacePreset.paper,
      ThemeSurfacePreset.outlined,
    ];
    const gradients = ThemeBackdropGradient.values;
    const patterns = [
      ThemeBackdropPattern.none,
      ThemeBackdropPattern.dots,
      ThemeBackdropPattern.cross,
      ThemeBackdropPattern.waves,
      ThemeBackdropPattern.grain,
    ];
    const bubbles = [
      ThemeUserBubbleStyle.soft,
      ThemeUserBubbleStyle.outlined,
      ThemeUserBubbleStyle.accent,
      ThemeUserBubbleStyle.gradient,
    ];
    const replies = [
      ThemeAssistantStyle.plain,
      ThemeAssistantStyle.card,
      ThemeAssistantStyle.leftRule,
      ThemeAssistantStyle.glass,
    ];
    const dividers = [ThemeTurnDivider.none, ThemeTurnDivider.hairline, ThemeTurnDivider.dots, ThemeTurnDivider.fade];
    final preset = presets[r.nextInt(presets.length)];
    final pattern = patterns[r.nextInt(patterns.length)];
    final crisp = preset == ThemeSurfacePreset.paper || preset == ThemeSurfacePreset.outlined;
    update(
      _pack.copyWith(
        palette: ThemePaletteSpec(
          seed: derived.seed.toARGB32(),
          seedDark: derived.seedDark.toARGB32(),
          tintHue: hue,
          tintChroma: 0.35 + r.nextDouble() * 0.45,
          glowOpacity: preset == ThemeSurfacePreset.paper ? 0.0 : (0.35 + r.nextDouble() * 0.45),
        ),
        surfaces: _pack.surfaces.copyWith(
          preset: preset,
          chromeBlur: () => null,
          sheetBlur: () => null,
          cardOpacity: () => null,
          pillOpacity: () => null,
          hairlineWidth: () => null,
          rimOpacity: () => null,
          shadowOpacity: () => null,
          pattern: pattern,
          patternOpacity: pattern == ThemeBackdropPattern.grain ? 0.045 : 0.07,
          backdropGradient: gradients[r.nextInt(gradients.length)],
          glowLayout: ThemeGlowLayout.values[r.nextInt(ThemeGlowLayout.values.length)],
        ),
        shapes: _pack.shapes.copyWith(
          cornerScale: crisp ? 0.75 : (0.95 + r.nextDouble() * 0.35),
          borderWidth: crisp ? 1.0 : 0.6,
          bubbleCorners: ThemeBubbleCorners.values[r.nextInt(ThemeBubbleCorners.values.length)],
        ),
        components: _pack.components.copyWith(
          userBubbleStyle: bubbles[r.nextInt(bubbles.length)],
          assistantStyle: replies[r.nextInt(replies.length)],
          turnDivider: dividers[r.nextInt(dividers.length)],
        ),
      ),
    );
  }

  void fail(String message) {
    error = message;
    notifyListeners();
  }

  void palette(ThemePaletteSpec Function(ThemePaletteSpec p) change) =>
      update(_pack.copyWith(palette: change(_pack.palette)));

  void surfaces(ThemeSurfaceSpec Function(ThemeSurfaceSpec s) change) =>
      update(_pack.copyWith(surfaces: change(_pack.surfaces)));

  void typography(ThemeTypographySpec Function(ThemeTypographySpec t) change) =>
      update(_pack.copyWith(typography: change(_pack.typography)));

  void shapes(ThemeShapeSpec Function(ThemeShapeSpec s) change) => update(_pack.copyWith(shapes: change(_pack.shapes)));

  void components(ThemeComponentSpec Function(ThemeComponentSpec c) change) =>
      update(_pack.copyWith(components: change(_pack.components)));

  void emptyState(ThemeEmptyStateSpec Function(ThemeEmptyStateSpec e) change) =>
      update(_pack.copyWith(emptyState: change(_pack.emptyState)));

  void setMeta({
    ValueGetter<String?>? titleZh,
    ValueGetter<String?>? titleEn,
    ValueGetter<String?>? author,
    ValueGetter<String?>? license,
    ValueGetter<String?>? source,
  }) {
    if (titleZh != null || titleEn != null) _titlesEdited = true;
    final p = _pack;
    update(
      ThemePack(
        id: p.id,
        name: p.name,
        titleZh: titleZh != null ? titleZh() : p.titleZh,
        titleEn: titleEn != null ? titleEn() : p.titleEn,
        description: p.description,
        tags: p.tags,
        author: author != null ? author() : p.author,
        license: license != null ? license() : p.license,
        source: source != null ? source() : p.source,
        palette: p.palette,
        surfaces: p.surfaces,
        typography: p.typography,
        shapes: p.shapes,
        components: p.components,
        emptyState: p.emptyState,
        folderPath: p.folderPath,
        assetRevision: p.assetRevision,
      ),
    );
  }

  void setName(String name) {
    final p = _pack;
    final next = _titlesEdited
        ? p.copyWith(name: name)
        : ThemePack(
            id: p.id,
            name: name,
            description: p.description,
            tags: p.tags,
            author: p.author,
            license: p.license,
            source: p.source,
            palette: p.palette,
            surfaces: p.surfaces,
            typography: p.typography,
            shapes: p.shapes,
            components: p.components,
            emptyState: p.emptyState,
            folderPath: p.folderPath,
            assetRevision: p.assetRevision,
          );
    update(next);
  }

  void setColor(String key, int? argb, {required bool dark}) => palette(
    (p) => dark ? p.copyWith(dark: p.dark.withToken(key, argb)) : p.copyWith(light: p.light.withToken(key, argb)),
  );

  void setSeed(int argb, {double? tintHue}) => palette(
    (p) => p.copyWith(
      seed: argb,
      seedDark: argb == p.seed ? null : () => null,
      tintHue: tintHue == null ? null : () => tintHue,
      light: argb == p.seed ? null : p.light.withToken('primary', null),
      dark: argb == p.seed ? null : p.dark.withToken('primary', null),
    ),
  );

  void setUserBubble(int? argb, {bool dark = false}) {
    int? ink;
    if (argb != null) {
      final luminance = Color(argb).computeLuminance();
      ink = (luminance + 0.05) * (luminance + 0.05) > 0.15 ? 0xFF1F1E1B : 0xFFF7F7F7;
    }
    palette((p) {
      final next = (dark ? p.dark : p.light).withToken('userBubble', argb).withToken('onUserBubble', ink);
      return dark ? p.copyWith(dark: next) : p.copyWith(light: next);
    });
  }

  void setBackdropColor(int? argb, {required bool dark}) => palette((p) {
    final current = dark ? p.dark : p.light;
    final flat = current.backdropTop == current.backdropBottom;
    var next = current.withToken('backdropTop', argb);
    if (flat) next = next.withToken('backdropBottom', argb);
    return dark ? p.copyWith(dark: next) : p.copyWith(light: next);
  });

  void setBackdropBottom(int? argb, {required bool dark}) => palette((p) {
    final current = dark ? p.dark : p.light;
    final next = current.withToken('backdropBottom', argb);
    return dark ? p.copyWith(dark: next) : p.copyWith(light: next);
  });

  void setPreset(ThemeSurfacePreset preset) {
    if (preset == _pack.surfaces.preset) return;
    final crisp = preset == ThemeSurfacePreset.paper || preset == ThemeSurfacePreset.outlined;
    update(
      _pack.copyWith(
        surfaces: _pack.surfaces.copyWith(
          preset: preset,
          chromeBlur: () => null,
          sheetBlur: () => null,
          cardOpacity: () => null,
          pillOpacity: () => null,
          hairlineWidth: () => null,
          rimOpacity: () => null,
          shadowOpacity: () => null,
        ),
        shapes: _pack.shapes.copyWith(borderWidth: crisp ? 1.0 : 0.6),
      ),
    );
  }

  String fontOf(ThemeFontRole role) => switch (role) {
    ThemeFontRole.ui => _pack.typography.uiFont,
    ThemeFontRole.reading => _pack.typography.readingFont,
    ThemeFontRole.heading => _pack.typography.headingFont,
    ThemeFontRole.code => _pack.typography.codeFont,
  };

  void chooseFont(ThemeFontRole role, String value) {
    final t = _pack.typography;
    var next = _pack.copyWith(
      typography: switch (role) {
        ThemeFontRole.ui => t.copyWith(uiFont: value),
        ThemeFontRole.reading => t.copyWith(readingFont: value, headingFont: value),
        ThemeFontRole.heading => t.copyWith(headingFont: value),
        ThemeFontRole.code => t.copyWith(codeFont: value),
      },
    );
    if (role == ThemeFontRole.reading) {
      next = next.copyWith(
        components: next.components.copyWith(useReadingFontForReply: value != 'system'),
        emptyState: ThemeTypographySpec.isCustomFontAsset(value)
            ? null
            : next.emptyState.copyWith(useReadingFontForGreeting: value == 'serif'),
      );
    }
    update(next);
  }

  List<String> get fontFiles {
    bool isFont(String name) => _fontExtensions.any(name.toLowerCase().endsWith);
    return {..._pack.referencedFonts, ...assets.keys.where(isFont), ..._onDisk.where(isFont)}.toList()..sort();
  }

  String? imageOf(ThemeImageSlot slot) => switch (slot) {
    ThemeImageSlot.backdrop => _pack.surfaces.backdropImage,
    ThemeImageSlot.hero => _pack.emptyState.heroImage,
    ThemeImageSlot.assistantAvatar => _pack.components.assistantAvatar,
    ThemeImageSlot.userAvatar => _pack.components.userAvatar,
  };

  ThemePack _withImage(ThemeImageSlot slot, String? name) => switch (slot) {
    ThemeImageSlot.backdrop => _pack.copyWith(surfaces: _pack.surfaces.copyWith(backdropImage: () => name)),
    ThemeImageSlot.hero => _pack.copyWith(
      emptyState: _pack.emptyState.copyWith(
        heroImage: () => name,
        heroStyle: name != null
            ? ThemeHeroStyle.customImage
            : (_pack.emptyState.heroStyle == ThemeHeroStyle.customImage ? ThemeHeroStyle.badge : null),
      ),
    ),
    ThemeImageSlot.assistantAvatar => _pack.copyWith(
      components: _pack.components.copyWith(assistantAvatar: () => name),
    ),
    ThemeImageSlot.userAvatar => _pack.copyWith(components: _pack.components.copyWith(userAvatar: () => name)),
  };

  void setImage(ThemeImageSlot slot, String? name) => update(_withImage(slot, name));

  Future<void> pickImage(ThemeImageSlot slot) async {
    try {
      final picked = await _pickBounded(const ['png', 'webp', 'gif'], themeImageByteCap);
      if (picked != null) useImage(slot, picked.bytes);
    } on ThemeImportException catch (e) {
      fail(themeImportProblemText(e, english: AppLocale.usesEnglishFallback));
    } on Object {
      fail(_t('读取图片失败。', 'Could not read the image.'));
    }
  }

  void useImage(ThemeImageSlot slot, Uint8List bytes) {
    final extension = themeImageExtensions.where((e) => themeImageHeaderMatches('x$e', bytes)).firstOrNull;
    if (extension == null) return fail(_t('这不是 PNG、WebP 或 GIF 图片。', 'Not a PNG, WebP or GIF image.'));
    final name = '${slot.stem}$extension';
    try {
      ThemePackValidator.validateParts(
        ThemePack(
          id: 'asset-check',
          name: 'check',
          surfaces: ThemeSurfaceSpec(backdropImage: name),
        ).toJson(),
        {name: bytes},
      );
    } on ThemeValidationException catch (e) {
      return fail(_t('这张图片没通过检查（${e.code}）。', 'This image did not pass the check (${e.code}).'));
    }
    _pushUndo();
    assets[name] = bytes;
    _stage(name, bytes);
    update(_withImage(slot, name), record: false);
  }

  String _fontNameFor(String base, String extension, Uint8List bytes) {
    for (var n = 1; ; n++) {
      final name = n == 1 ? '$base$extension' : '$base-$n$extension';
      final alias = petNameAlias(name);
      final picked = assets.keys.where((k) => petNameAlias(k) == alias).firstOrNull;
      if (picked != null) {
        if (listEquals(assets[picked], bytes)) return picked;
        continue;
      }
      final saved = _onDisk.where((k) => petNameAlias(k) == alias).firstOrNull;
      if (saved == null) return name;
      try {
        if (listEquals(File('${_pack.folderPath}/$saved').readAsBytesSync(), bytes)) return saved;
      } on FileSystemException catch (_) {}
    }
  }

  Future<void> pickFont(ThemeFontRole role) async {
    try {
      final picked = await _pickBounded(const ['ttf', 'otf'], themeFontByteCap);
      if (picked != null) await useFont(role, picked.name, picked.bytes);
    } on ThemeImportException catch (e) {
      fail(themeImportProblemText(e, english: AppLocale.usesEnglishFallback));
    } on Object {
      fail(_t('读取字体失败。', 'Could not read the font.'));
    }
  }

  Future<void> useFont(ThemeFontRole role, String pickedName, Uint8List bytes) async {
    if (!isValidThemeFontBytes(bytes)) return fail(_t('这不是有效的 TTF/OTF 字体。', 'Not a valid TTF/OTF font.'));
    final extension = String.fromCharCodes(bytes.sublist(0, 4)) == 'OTTO' ? '.otf' : '.ttf';
    final stem = pickedName
        .replaceFirst(RegExp(r'\.[^.]*$'), '')
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-')
        .replaceAll(RegExp(r'^[-_]+|-+$'), '');
    final base = stem.isEmpty ? 'font-${role.name}' : stem.substring(0, stem.length.clamp(0, 60));
    final name = _fontNameFor(base, extension, bytes);
    assets[name] = bytes;
    try {
      final family = 'dsh-studio-${identityHashCode(bytes)}-$name';
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      fontFamilies[name] = family;
    } on Object catch (_) {}
    chooseFont(role, name);
  }

  bool isMissing(String? name) => name != null && !assets.containsKey(name) && !_onDisk.contains(name);

  Set<String> get missingAssets {
    final pack = forSave;
    return {...pack.referencedImages, ...pack.referencedFonts}.where(isMissing).toSet();
  }

  void replaceWith(ThemePack parsed) {
    _titlesEdited = true;
    update(
      parsed.copyWith(
        id: editing ? _pack.id : parsed.id,
        folderPath: _pack.folderPath,
        assetRevision: _pack.assetRevision,
      ),
    );
  }

  ThemePack get forSave {
    final empty = _pack.emptyState;
    return _pack.copyWith(
      id: _pack.id.trim().toLowerCase(),
      name: _pack.name.trim(),
      description: _pack.description.trim(),
      emptyState: empty.heroStyle != ThemeHeroStyle.customImage && empty.heroImage != null
          ? empty.copyWith(heroImage: () => null)
          : null,
    );
  }

  bool get savesOverInitial => editing && initial != null && forSave.id == initial!.publicId;

  String? get saveBlocker {
    final pack = forSave;
    if (pack.name.isEmpty) return _t('请填写主题名称。', 'Please enter a theme name.');
    if (!isValidThemeId(pack.id) || ThemePack.builtInById(pack.id) != null) {
      return _t(
        '主题 ID 只能用小写字母、数字和连字符，且不能和内置主题重名。',
        'The ID takes lower-case letters, digits and hyphens, and cannot be a built-in theme\'s.',
      );
    }
    if (!savesOverInitial && existingIds.contains(pack.id)) {
      return _t(
        '主题 ID「${pack.id}」已经有了，换一个以免盖掉原来的主题。',
        'A theme with ID "${pack.id}" already exists. Pick another ID so it is not replaced.',
      );
    }
    final empty = pack.emptyState;
    final drawsGlyph = empty.heroStyle == ThemeHeroStyle.glyph || empty.heroStyle == ThemeHeroStyle.seal;
    if (drawsGlyph && empty.heroGlyph == null) {
      return _t('文字和印章样式要先填 1–4 个字。', 'The glyph and seal styles need 1–4 characters.');
    }
    if (empty.heroStyle == ThemeHeroStyle.customImage && empty.heroImage == null) {
      return _t('请先选一张主视觉图。', 'Pick a hero image first.');
    }
    final missing = missingAssets;
    if (missing.isNotEmpty) {
      return _t(
        '还缺素材文件：${missing.join('、')}。请在用到它的地方重新选一个。',
        'Missing files: ${missing.join(', ')}. Pick them again where they are used.',
      );
    }
    return null;
  }
}
