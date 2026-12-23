import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:shared_preferences/shared_preferences.dart';

import '../runtime/container_paths.dart';

class CustomWallpaper {
  const CustomWallpaper({
    required this.path,
    required this.width,
    required this.height,
    this.edge,
    this.zoom = 1,
    this.alignX = 0,
    this.alignY = 0,
    this.blur = defaultBlur,
    this.lighten = defaultLighten,
    this.dim = defaultDim,
    this.guard = true,
    this.animated = false,
    this.play = true,
    this.on = true,
    this.poster,
    this.audio = false,
    this.volume = 0,
  });

  static const maxBytes = 15 * 1024 * 1024;

  static const maxVideoBytes = 30 * 1024 * 1024;

  static const maxZoom = 5.0;

  static const defaultBlur = 0.3;
  static const defaultLighten = 0.2;
  static const defaultDim = 0.2;

  static const prefsKey = 'wallpaper_custom';

  final String path;

  final int width;
  final int height;

  final int? edge;

  final double zoom;

  final double alignX;
  final double alignY;

  final double blur;

  final double lighten;
  final double dim;

  final bool guard;

  final bool animated;

  final bool play;

  final bool on;

  final String? poster;

  final bool audio;

  final double volume;

  bool get video => poster != null;

  String get still => poster ?? path;

  List<String> get files => [path, ?poster];

  double toneFor(Brightness brightness) => brightness == Brightness.dark ? dim : lighten;

  Rect window(Size screen) => windowIn(Size(width.toDouble(), height.toDouble()), screen);

  Rect windowIn(Size picture, Size screen) {
    if (picture.isEmpty || screen.isEmpty) return Offset.zero & picture;
    final cover = (picture.width / picture.height > screen.width / screen.height)
        ? Size(picture.height * screen.width / screen.height, picture.height)
        : Size(picture.width, picture.width * screen.height / screen.width);
    final z = zoom.clamp(1.0, maxZoom);
    final seen = Size(cover.width / z, cover.height / z);
    final spareX = picture.width - seen.width;
    final spareY = picture.height - seen.height;
    return Rect.fromLTWH(
      spareX / 2 * (1 + alignX.clamp(-1.0, 1.0)),
      spareY / 2 * (1 + alignY.clamp(-1.0, 1.0)),
      seen.width,
      seen.height,
    );
  }

  CustomWallpaper copyWith({
    double? zoom,
    double? alignX,
    double? alignY,
    double? blur,
    double? lighten,
    double? dim,
    bool? guard,
    bool? play,
    bool? on,
    double? volume,
  }) => CustomWallpaper(
    path: path,
    width: width,
    height: height,
    edge: edge,
    zoom: zoom ?? this.zoom,
    alignX: alignX ?? this.alignX,
    alignY: alignY ?? this.alignY,
    blur: blur ?? this.blur,
    lighten: lighten ?? this.lighten,
    dim: dim ?? this.dim,
    guard: guard ?? this.guard,
    animated: animated,
    play: play ?? this.play,
    on: on ?? this.on,
    poster: poster,
    audio: audio,
    volume: volume ?? this.volume,
  );

  CustomWallpaper withTone(Brightness brightness, double tone) =>
      brightness == Brightness.dark ? copyWith(dim: tone) : copyWith(lighten: tone);

  CustomWallpaper replacedBy({
    required String path,
    required int width,
    required int height,
    int? edge,
    bool animated = false,
    String? poster,
    bool audio = false,
  }) => CustomWallpaper(
    path: path,
    width: width,
    height: height,
    edge: edge,
    blur: blur,
    lighten: lighten,
    dim: dim,
    guard: guard,
    animated: animated,
    play: play,
    poster: poster,
    audio: audio,
  );

  Map<String, Object?> toJson() => {
    'path': path,
    'width': width,
    'height': height,
    'edge': ?edge,
    'zoom': zoom,
    'alignX': alignX,
    'alignY': alignY,
    'blur': blur,
    'lighten': lighten,
    'dim': dim,
    'guard': guard,
    'animated': animated,
    'play': play,
    'on': on,
    'poster': ?poster,
    if (audio) 'audio': true,
    if (volume != 0) 'volume': volume,
  };

  static CustomWallpaper? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final path = raw['path'];
    final width = raw['width'];
    final height = raw['height'];
    if (path is! String || path.isEmpty || width is! int || height is! int || width <= 0 || height <= 0) {
      return null;
    }
    double unit(Object? v, double fallback, {double lo = 0, double hi = 1}) =>
        v is num && v.isFinite ? v.toDouble().clamp(lo, hi) : fallback;
    final edge = raw['edge'];
    final poster = raw['poster'];
    return CustomWallpaper(
      path: path,
      width: width,
      height: height,
      edge: edge is int ? edge : null,
      zoom: unit(raw['zoom'], 1, lo: 1, hi: maxZoom),
      alignX: unit(raw['alignX'], 0, lo: -1),
      alignY: unit(raw['alignY'], 0, lo: -1),
      blur: unit(raw['blur'], defaultBlur),
      lighten: unit(raw['lighten'], defaultLighten),
      dim: unit(raw['dim'], defaultDim),
      guard: raw['guard'] != false,
      animated: raw['animated'] == true,
      play: raw['play'] != false,
      on: raw['on'] != false,
      poster: poster is String && poster.isNotEmpty ? poster : null,
      audio: raw['audio'] == true,
      volume: unit(raw['volume'], 0),
    );
  }

  static Future<CustomWallpaper?> load([SharedPreferences? prefs]) async {
    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      final raw = store.getString(prefsKey);
      if (raw == null) return null;
      var json = Map<String, Object?>.from(jsonDecode(raw) as Map);
      final paths = ContainerPaths.enabled ? await ContainerPaths.load() : null;
      if (paths != null) {
        final relocated = await paths.decodeOwned(json, 'wallpaper');
        if (relocated == null) return null;
        json = relocated;
      }
      final wallpaper = fromJson(json);
      if (wallpaper == null || !wallpaper.files.every((f) => File(f).existsSync())) return null;
      if (paths != null) {
        final saved = jsonEncode(await paths.encodeOwned(wallpaper.toJson(), 'wallpaper'));
        if (saved != raw) {
          try {
            await store.setString(prefsKey, saved);
          } catch (_) {
          }
        }
      }
      return wallpaper;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> save(CustomWallpaper wallpaper) async {
    final prefs = await SharedPreferences.getInstance();
    final json = ContainerPaths.enabled
        ? await (await ContainerPaths.load()).encodeOwned(wallpaper.toJson(), 'wallpaper')
        : wallpaper.toJson();
    return prefs.setString(prefsKey, jsonEncode(json));
  }

  @override
  bool operator ==(Object other) =>
      other is CustomWallpaper &&
      other.path == path &&
      other.width == width &&
      other.height == height &&
      other.edge == edge &&
      other.zoom == zoom &&
      other.alignX == alignX &&
      other.alignY == alignY &&
      other.blur == blur &&
      other.lighten == lighten &&
      other.dim == dim &&
      other.guard == guard &&
      other.animated == animated &&
      other.play == play &&
      other.on == on &&
      other.poster == poster &&
      other.audio == audio &&
      other.volume == volume;

  @override
  int get hashCode => Object.hash(
    path,
    width,
    height,
    edge,
    zoom,
    alignX,
    alignY,
    blur,
    lighten,
    dim,
    guard,
    animated,
    play,
    on,
    poster,
    audio,
    volume,
  );
}
