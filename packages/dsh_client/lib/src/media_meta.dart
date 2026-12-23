library;

import 'json.dart';

const mediaMetaKey = 'pua/media';

enum MediaKind {
  image,
  video;

  static MediaKind? parse(Object? value) => switch (value) {
    'image' => MediaKind.image,
    'video' => MediaKind.video,
    _ => null,
  };
}

enum MediaStatus {
  running,
  done,
  failed;

  static MediaStatus parse(Object? value) => switch (value) {
    'running' => MediaStatus.running,
    'failed' => MediaStatus.failed,
    _ => MediaStatus.done,
  };
}

class MediaItem {
  const MediaItem({
    required this.path,
    this.mime,
    this.width,
    this.height,
    this.bytes,
    this.duration,
    this.poster,
    this.codec,
  });

  static MediaItem? fromJson(Object? json) {
    final map = asMap(json);
    final path = asString(map?['path']);
    if (map == null || path == null || path.isEmpty) return null;
    final width = asInt(map['width']);
    final height = asInt(map['height']);
    return MediaItem(
      path: path,
      mime: asString(map['mime']),
      width: width != null && width > 0 ? width : null,
      height: height != null && height > 0 ? height : null,
      bytes: asInt(map['bytes']),
      duration: asNum(map['duration'])?.toDouble(),
      poster: asString(map['poster']),
      codec: asString(map['codec']),
    );
  }

  final String path;
  final String? mime;
  final int? width;
  final int? height;
  final int? bytes;

  final double? duration;

  final String? poster;

  final String? codec;

  double? get aspect => width != null && height != null ? width! / height! : null;

  bool get isVideo => mime?.startsWith('video/') ?? false;

  String get name {
    final slash = path.lastIndexOf(RegExp(r'[/\\]'));
    return slash < 0 ? path : path.substring(slash + 1);
  }
}

class MediaRequestInfo {
  const MediaRequestInfo({
    this.provider,
    this.model,
    this.label,
    this.aspect,
    this.n,
    this.quality,
    this.seconds,
    this.resolution,
    this.refs,
  });

  static MediaRequestInfo fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return MediaRequestInfo(
      provider: asString(map['provider']),
      model: asString(map['model']),
      label: asString(map['label']),
      aspect: asString(map['aspect']),
      n: asInt(map['n']),
      quality: asString(map['quality']),
      seconds: asNum(map['seconds'])?.toDouble(),
      resolution: asString(map['resolution']) ?? asString(map['res']),
      refs: asInt(map['refs']),
    );
  }

  final String? provider;
  final String? model;

  final String? label;

  final String? aspect;
  final int? n;

  final String? quality;
  final double? seconds;

  final String? resolution;

  final int? refs;

  String? get modelName => label ?? model;

  double? get ratio {
    final value = aspect;
    if (value == null) return null;
    final parts = value.split(':');
    if (parts.length != 2) return null;
    final w = double.tryParse(parts[0].trim());
    final h = double.tryParse(parts[1].trim());
    return w == null || h == null || w <= 0 || h <= 0 ? null : w / h;
  }
}

class MediaCost {
  const MediaCost(this.estimate, this.currency);

  static MediaCost? fromJson(Object? json) {
    final map = asMap(json);
    final estimate = asNum(map?['estimate'])?.toDouble();
    if (estimate == null || estimate < 0) return null;
    return MediaCost(estimate, asString(map?['currency']) ?? 'CNY');
  }

  final double estimate;
  final String currency;
}

class MediaProvenance {
  const MediaProvenance({this.visibleMark, this.c2pa, this.implicitLabel});

  static MediaProvenance? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    return MediaProvenance(
      visibleMark: asBool(map['visibleMark']),
      c2pa: asBool(map['c2pa']),
      implicitLabel: asBool(map['implicitLabel']),
    );
  }

  final bool? visibleMark;
  final bool? c2pa;
  final bool? implicitLabel;
}

class MediaFailure {
  const MediaFailure(this.code, this.text);

  static MediaFailure? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    return MediaFailure(asString(map['code']) ?? 'unknown', asString(map['text']));
  }

  final String code;
  final String? text;
}

class MediaMeta {
  const MediaMeta({
    this.version = 1,
    this.rid,
    required this.kind,
    this.status = MediaStatus.done,
    this.job,
    this.items = const [],
    this.request = const MediaRequestInfo(),
    this.prompt,
    this.revisedPrompt,
    this.cost,
    this.provenance,
    this.error,
  });

  static MediaMeta? fromToolMeta(Object? meta) {
    final map = asMap(meta);
    if (map == null || !map.containsKey(mediaMetaKey)) return null;
    return fromJson(map[mediaMetaKey]);
  }

  static MediaMeta? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    final version = asInt(map['v']) ?? 1;
    if (version < 1) return null;
    final items = [for (final raw in asListOrEmpty(map['items'])) ?MediaItem.fromJson(raw)];
    final status = MediaStatus.parse(map['status']);
    final kind =
        MediaKind.parse(map['kind']) ??
        (items.isNotEmpty ? (items.first.isVideo ? MediaKind.video : MediaKind.image) : null);
    if (kind == null) return null;
    if (items.isEmpty && status == MediaStatus.done) return null;
    return MediaMeta(
      version: version,
      rid: asString(map['rid']),
      kind: kind,
      status: status,
      job: asString(map['job']),
      items: List.unmodifiable(items),
      request: MediaRequestInfo.fromJson(map['request']),
      prompt: asString(map['prompt']),
      revisedPrompt: asString(map['revisedPrompt']),
      cost: MediaCost.fromJson(map['cost']),
      provenance: MediaProvenance.fromJson(map['provenance']),
      error: MediaFailure.fromJson(map['error']),
    );
  }

  final int version;

  final String? rid;
  final MediaKind kind;
  final MediaStatus status;

  final String? job;
  final List<MediaItem> items;
  final MediaRequestInfo request;

  final String? prompt;

  final String? revisedPrompt;

  final MediaCost? cost;
  final MediaProvenance? provenance;
  final MediaFailure? error;

  String? get promptToCopy => revisedPrompt ?? prompt;

  Iterable<String> get paths sync* {
    for (final item in items) {
      yield item.path;
      if (item.poster case final poster?) yield poster;
    }
  }
}
