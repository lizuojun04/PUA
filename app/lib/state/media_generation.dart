import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../media/generate_header.dart';
import 'engine_settings_state.dart';
import 'media_catalog.dart';
import 'plugins_state.dart';

export '../media/generate_header.dart' show GenerateHeader, GenerateHeaderCode, GenerateKind, GenerateModelTag;
export 'media_catalog.dart';


bool isMediaPluginName(String name) =>
    name == '@pua/media' || name == '@ccchimneyyy/dsh-media' || name == 'dsh-media' || name.endsWith('/dsh-media');

const mediaSettingsNamespaces = ['dsh-media', 'media'];

enum MediaPluginState {
  absent,

  installable,

  ready,
}

MediaPluginState mediaPluginStateOf(List<PluginBundle>? bundles, {bool offered = false}) {
  if (bundles == null) return MediaPluginState.absent;
  final bundle = bundles.where((b) => isMediaPluginName(b.name)).firstOrNull;
  if (bundle == null) return offered ? MediaPluginState.installable : MediaPluginState.absent;
  if (bundle.installed && bundle.enabled && bundle.error == null) return MediaPluginState.ready;
  return MediaPluginState.installable;
}

final mediaMarketEntryProvider = Provider<MarketEntry?>(
  (ref) => ref.watch(
    officialMarketProvider.select((c) => c.value?.entries.where((e) => isMediaPluginName(e.name)).firstOrNull),
  ),
);

final mediaPluginProvider = Provider.autoDispose<MediaPluginState>((ref) {
  final listed = mediaPluginStateOf(
    ref.watch(installedPluginsProvider.select((s) => s.value)),
    offered: ref.watch(mediaMarketEntryProvider) != null && !(ref.watch(pluginHostProvider)?.installRefused ?? false),
  );
  if (listed == MediaPluginState.ready) return listed;
  final serves = ref.watch(
    engineSettingsProvider.select((s) => s.value == null ? false : mediaNamespacesOf(s.value!.namespaces).isNotEmpty),
  );
  return serves ? MediaPluginState.ready : listed;
});


final mediaCatalogProvider = Provider.autoDispose<MediaCatalog>((ref) {
  final settings = ref.watch(engineSettingsProvider);
  final value = settings.value;
  if (value == null) return settings.isLoading ? MediaCatalog.loading : MediaCatalog.missing;
  return mediaCatalogFrom(value.namespaces, credentials: value.credentials);
});


const Object _keep = Object();

class GenerateParams {
  const GenerateParams({
    this.kind = GenerateKind.image,
    this.model,
    this.aspect,
    this.count = 1,
    this.quality,
    this.seconds,
    this.resolution,
  });

  static const video = GenerateParams(kind: GenerateKind.video);

  factory GenerateParams.fromJson(Object? json) {
    final map = json is Map ? json : const {};
    T? read<T>(String key) => map[key] is T ? map[key] as T : null;
    return GenerateParams(
      kind: read<String>('kind') == 'video' ? GenerateKind.video : GenerateKind.image,
      model: MediaModelRef.fromJson(map['model']),
      aspect: read<String>('aspect'),
      count: read<num>('count')?.round().clamp(1, 4) ?? 1,
      quality: read<String>('quality'),
      seconds: read<num>('seconds')?.round(),
      resolution: read<String>('resolution'),
    );
  }

  final GenerateKind kind;
  final MediaModelRef? model;

  final String? aspect;

  final int count;

  final String? quality;

  final int? seconds;

  final String? resolution;

  bool get isVideo => kind == GenerateKind.video;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'model': ?model?.toJson(),
    'aspect': ?aspect,
    'count': count,
    'quality': ?quality,
    'seconds': ?seconds,
    'resolution': ?resolution,
  };

  GenerateParams copyWith({
    GenerateKind? kind,
    Object? model = _keep,
    Object? aspect = _keep,
    int? count,
    Object? quality = _keep,
    Object? seconds = _keep,
    Object? resolution = _keep,
  }) => GenerateParams(
    kind: kind ?? this.kind,
    model: identical(model, _keep) ? this.model : model as MediaModelRef?,
    aspect: identical(aspect, _keep) ? this.aspect : aspect as String?,
    count: count ?? this.count,
    quality: identical(quality, _keep) ? this.quality : quality as String?,
    seconds: identical(seconds, _keep) ? this.seconds : seconds as int?,
    resolution: identical(resolution, _keep) ? this.resolution : resolution as String?,
  );

  GenerateParams fitTo(MediaCatalog catalog) {
    final MediaEntry? entry;
    if (model == null) {
      entry = catalog.defaultFor(kind);
    } else {
      entry = catalog.resolve(model, kind);
      if (entry == null) return this;
    }
    if (entry == null) return this;
    final m = entry.model;
    String? pick(String? value, List<String> allowed, String preferred) {
      if (allowed.isEmpty) return null;
      if (value != null && allowed.contains(value)) return value;
      return allowed.contains(preferred) ? preferred : allowed.first;
    }

    int? nearest(int? value, List<int> allowed) {
      if (allowed.isEmpty) return null;
      if (value == null) return allowed.reduce((a, b) => a < b ? a : b);
      if (allowed.contains(value)) return value;
      return allowed.reduce((a, b) => (a - value).abs() <= (b - value).abs() ? a : b);
    }

    return GenerateParams(
      kind: kind,
      model: entry.ref,
      aspect: pick(aspect, m.ratios, isVideo ? '16:9' : '1:1'),
      count: isVideo ? 1 : count.clamp(1, m.maxN),
      quality: !isVideo && quality != null && m.qualities.contains(quality) ? quality : null,
      seconds: isVideo ? nearest(seconds, m.durations) : null,
      resolution: isVideo ? pick(resolution, m.resolutions, '720p') : null,
    );
  }

  GenerateParams startOn(MediaCatalog catalog) =>
      (catalog.resolve(model, kind) == null ? copyWith(model: null) : this).fitTo(catalog);

  factory GenerateParams.fromHeader(GenerateHeader header, MediaCatalog catalog) => GenerateParams(
    kind: header.kind,
    model: header.model == null ? null : catalog.refOfTag(header.model!, header.kind),
    aspect: header.aspect,
    count: header.count ?? 1,
    quality: header.quality,
    seconds: header.seconds,
    resolution: header.resolution,
  ).fitTo(catalog);

  factory GenerateParams.fromMeta(MediaMeta meta, MediaCatalog catalog) {
    final request = meta.request;
    final video = meta.kind == MediaKind.video;
    final kind = video ? GenerateKind.video : GenerateKind.image;
    return GenerateParams(
      kind: kind,
      model: catalog.refOfRequest(request, kind),
      aspect: request.aspect,
      count: video ? 1 : (request.n ?? (meta.items.isEmpty ? 1 : meta.items.length)),
      quality: video ? null : request.quality,
      seconds: video ? request.seconds?.round() : null,
      resolution: video ? request.resolution : null,
    ).fitTo(catalog);
  }

  GenerateHeader get header => GenerateHeader(
    kind: kind,
    aspect: aspect,
    count: isVideo ? null : count,
    quality: isVideo ? null : quality,
    seconds: isVideo ? seconds : null,
    resolution: isVideo ? resolution : null,
    model: model?.tag,
  );

  ({String? text, String? code}) tryMessage(String description) => header.tryMessage(description);

  @override
  bool operator ==(Object other) => other is GenerateParams && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

class GenerateModes {
  const GenerateModes({this.byKey = const {}, this.lastImage, this.lastVideo, this.lastKind = GenerateKind.image});

  final Map<String, GenerateParams> byKey;
  final GenerateParams? lastImage;
  final GenerateParams? lastVideo;
  final GenerateKind lastKind;

  GenerateParams get start => switch (lastKind) {
    GenerateKind.image => lastImage ?? const GenerateParams(),
    GenerateKind.video => lastVideo ?? GenerateParams.video,
  };

  GenerateParams startOf(GenerateKind kind) => switch (kind) {
    GenerateKind.image => lastImage ?? const GenerateParams(),
    GenerateKind.video => lastVideo ?? GenerateParams.video,
  };
}

class GenerateModeStore extends Notifier<GenerateModes> {
  static const prefsKey = 'media.generate.v1';

  static const keep = 40;

  @override
  GenerateModes build() {
    unawaited(_load());
    return const GenerateModes();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || !ref.mounted) return;
      final json = jsonDecode(raw);
      if (json is! Map) return;
      final modes = json['modes'];
      state = GenerateModes(
        byKey: {
          if (modes is Map)
            for (final MapEntry(:key, :value) in modes.entries)
              if (key is String && key != 'new') key: GenerateParams.fromJson(value),
          ...state.byKey,
        },
        lastImage: json['image'] == null ? state.lastImage : GenerateParams.fromJson(json['image']),
        lastVideo: json['video'] == null ? state.lastVideo : GenerateParams.fromJson(json['video']),
        lastKind: json['kind'] == 'video' ? GenerateKind.video : GenerateKind.image,
      );
    } catch (_) {
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final entries = state.byKey.entries.where((e) => e.key != 'new').toList();
      final kept = entries.length > keep ? entries.sublist(entries.length - keep) : entries;
      await prefs.setString(
        prefsKey,
        jsonEncode({
          'modes': {for (final e in kept) e.key: e.value.toJson()},
          'image': ?state.lastImage?.toJson(),
          'video': ?state.lastVideo?.toJson(),
          'kind': state.lastKind.name,
        }),
      );
    } catch (_) {}
  }

  void set(String key, GenerateParams? params) {
    final byKey = {...state.byKey}..remove(key);
    if (params != null) byKey[key] = params;
    state = GenerateModes(
      byKey: Map.unmodifiable(byKey),
      lastImage: params != null && !params.isVideo ? params : state.lastImage,
      lastVideo: params != null && params.isVideo ? params : state.lastVideo,
      lastKind: params?.kind ?? state.lastKind,
    );
    unawaited(_save());
  }

  void move(String from, String to) {
    final params = state.byKey[from];
    if (params == null) return;
    final byKey = {...state.byKey}
      ..remove(from)
      ..[to] = params;
    state = GenerateModes(
      byKey: Map.unmodifiable(byKey),
      lastImage: state.lastImage,
      lastVideo: state.lastVideo,
      lastKind: state.lastKind,
    );
    unawaited(_save());
  }
}

final generateModeProvider = NotifierProvider<GenerateModeStore, GenerateModes>(GenerateModeStore.new);
