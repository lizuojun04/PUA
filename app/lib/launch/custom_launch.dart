import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:shared_preferences/shared_preferences.dart';

import '../runtime/container_paths.dart';

enum LaunchMediaKind {
  image,

  animation,

  video;

  static LaunchMediaKind? byName(Object? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

enum LaunchFit {
  fill,

  center,
}

enum LaunchBackdrop {
  auto,

  edge,
  white,
  black;

  static LaunchBackdrop byName(Object? name) {
    for (final b in values) {
      if (b.name == name) return b;
    }
    return auto;
  }
}

class CustomLaunch {
  const CustomLaunch({
    required this.kind,
    required this.path,
    required this.width,
    required this.height,
    this.poster,
    this.fit = LaunchFit.fill,
    this.backdrop = LaunchBackdrop.auto,
    this.edge,
    this.zoom = 1,
    this.alignX = 0,
    this.alignY = 0,
    this.on = true,
    this.bytes,
    this.durationMs,
    this.audio = false,
    this.sound = true,
  });

  static const maxImageBytes = 8 * 1024 * 1024;

  static const maxVideoBytes = 30 * 1024 * 1024;

  static const maxZoom = 5.0;

  static const prefsKey = 'launch_custom';

  final LaunchMediaKind kind;

  final String path;

  final String? poster;

  final int width;
  final int height;

  final LaunchFit fit;
  final LaunchBackdrop backdrop;

  final int? edge;

  final double zoom;

  final double alignX;
  final double alignY;

  final bool on;

  final int? bytes;

  final int? durationMs;

  final bool audio;

  final bool sound;

  bool get hasSound => kind == LaunchMediaKind.video && audio;

  Color background({required bool dark}) => switch (backdrop) {
    LaunchBackdrop.white => const Color(0xFFFFFFFF),
    LaunchBackdrop.black => const Color(0xFF000000),
    LaunchBackdrop.edge when edge != null => Color(edge!),
    _ => dark ? LaunchColors.nightTop : LaunchColors.mistTop,
  };

  CustomLaunch copyWith({
    LaunchFit? fit,
    LaunchBackdrop? backdrop,
    double? zoom,
    double? alignX,
    double? alignY,
    bool? on,
    bool? sound,
  }) => CustomLaunch(
    kind: kind,
    path: path,
    width: width,
    height: height,
    poster: poster,
    fit: fit ?? this.fit,
    backdrop: backdrop ?? this.backdrop,
    edge: edge,
    zoom: zoom ?? this.zoom,
    alignX: alignX ?? this.alignX,
    alignY: alignY ?? this.alignY,
    on: on ?? this.on,
    bytes: bytes,
    durationMs: durationMs,
    audio: audio,
    sound: sound ?? this.sound,
  );

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'path': path,
    'width': width,
    'height': height,
    'poster': ?poster,
    'fit': fit.name,
    'backdrop': backdrop.name,
    'edge': ?edge,
    if (zoom != 1) 'zoom': zoom,
    if (alignX != 0) 'alignX': alignX,
    if (alignY != 0) 'alignY': alignY,
    'on': on,
    'bytes': ?bytes,
    'durationMs': ?durationMs,
    if (audio) 'audio': true,
    if (!sound) 'sound': false,
  };

  static CustomLaunch? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = LaunchMediaKind.byName(raw['kind']);
    final path = raw['path'];
    final width = raw['width'];
    final height = raw['height'];
    if (kind == null || path is! String || path.isEmpty || width is! int || height is! int) return null;
    if (width <= 0 || height <= 0) return null;
    double unit(Object? v, double fallback, {double lo = 0, double hi = 1}) =>
        v is num && v.isFinite ? v.toDouble().clamp(lo, hi) : fallback;
    final poster = raw['poster'];
    final edge = raw['edge'];
    return CustomLaunch(
      kind: kind,
      path: path,
      width: width,
      height: height,
      poster: poster is String && poster.isNotEmpty ? poster : null,
      fit: raw['fit'] == LaunchFit.center.name ? LaunchFit.center : LaunchFit.fill,
      backdrop: LaunchBackdrop.byName(raw['backdrop']),
      edge: edge is int ? edge : null,
      zoom: unit(raw['zoom'], 1, lo: 1, hi: maxZoom),
      alignX: unit(raw['alignX'], 0, lo: -1, hi: 1),
      alignY: unit(raw['alignY'], 0, lo: -1, hi: 1),
      on: raw['on'] != false,
      bytes: raw['bytes'] is int ? raw['bytes'] as int : null,
      durationMs: raw['durationMs'] is int ? raw['durationMs'] as int : null,
      audio: raw['audio'] == true,
      sound: raw['sound'] != false,
    );
  }

  static Future<CustomLaunch?> load([SharedPreferences? prefs]) async {
    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      final raw = store.getString(prefsKey);
      if (raw == null) return null;
      var json = Map<String, Object?>.from(jsonDecode(raw) as Map);
      final paths = ContainerPaths.enabled ? await ContainerPaths.load() : null;
      if (paths != null) {
        final relocated = await paths.decodeOwned(json, 'launch');
        if (relocated == null) return null;
        json = relocated;
      }
      final custom = fromJson(json);
      if (custom == null || !File(custom.path).existsSync()) return null;
      if (paths != null) {
        final saved = jsonEncode(await paths.encodeOwned(custom.toJson(), 'launch'));
        if (saved != raw) {
          try {
            await store.setString(prefsKey, saved);
          } catch (_) {
          }
        }
      }
      return custom;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> save(CustomLaunch custom) async {
    final prefs = await SharedPreferences.getInstance();
    final json = ContainerPaths.enabled
        ? await (await ContainerPaths.load()).encodeOwned(custom.toJson(), 'launch')
        : custom.toJson();
    return prefs.setString(prefsKey, jsonEncode(json));
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefsKey);
  }

  @override
  bool operator ==(Object other) =>
      other is CustomLaunch &&
      other.kind == kind &&
      other.path == path &&
      other.poster == poster &&
      other.width == width &&
      other.height == height &&
      other.fit == fit &&
      other.backdrop == backdrop &&
      other.edge == edge &&
      other.zoom == zoom &&
      other.alignX == alignX &&
      other.alignY == alignY &&
      other.on == on &&
      other.bytes == bytes &&
      other.durationMs == durationMs &&
      other.audio == audio &&
      other.sound == sound;

  @override
  int get hashCode => Object.hash(
    kind,
    path,
    poster,
    width,
    height,
    fit,
    backdrop,
    edge,
    zoom,
    alignX,
    alignY,
    on,
    bytes,
    durationMs,
    audio,
    sound,
  );
}

abstract final class LaunchColors {
  static const mistTop = Color(0xFFEBF1FE);
  static const mistBottom = Color(0xFFF6F7FC);
  static const nightTop = Color(0xFF1D222C);
  static const nightBottom = Color(0xFF1B1C23);

  static const ink = Color(0xFF1E232E);
  static const paper = Color(0xFFE6E9F0);
}
