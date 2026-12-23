import 'package:flutter/foundation.dart';

import '../media/generate_header.dart' show GenerateKind;
import 'media_catalog.dart';

@immutable
class MediaServiceConfig {
  const MediaServiceConfig({
    required this.id,
    this.label = '',
    this.enabled = false,
    required this.provider,
    required this.baseUrl,
    required this.profile,
    this.responseFormat = '',
    this.models = const [],
    required this.keyRef,
  });

  static MediaServiceConfig? tryFrom(Object? json) {
    if (json is! Map) return null;
    String? string(String key) => json[key] is String ? json[key] as String : null;
    final id = string('id');
    final provider = string('provider');
    final baseUrl = string('baseUrl');
    final profile = string('profile');
    final keyRef = string('keyRef');
    if (id == null || id.isEmpty || provider == null || baseUrl == null || profile == null || keyRef == null) {
      return null;
    }
    final models = switch (json['models']) {
      final String value => [
        for (final part in value.split(','))
          if (part.trim().isNotEmpty) part.trim(),
      ],
      final List<Object?> value => [
        for (final part in value)
          if (part is String && part.trim().isNotEmpty) part.trim(),
      ],
      _ => const <String>[],
    };
    return MediaServiceConfig(
      id: id,
      label: string('label') ?? '',
      enabled: json['enabled'] == true,
      provider: provider,
      baseUrl: baseUrl,
      profile: profile,
      responseFormat: string('responseFormat') ?? '',
      models: List.unmodifiable(models),
      keyRef: keyRef,
    );
  }

  final String id;
  final String label;
  final bool enabled;
  final String provider;
  final String baseUrl;
  final String profile;

  final String responseFormat;
  final List<String> models;
  final String keyRef;

  String get title => label.isNotEmpty
      ? label
      : provider.isNotEmpty
      ? provider
      : id;

  String get modelsValue => models.join(', ');

  MediaServiceConfig copyWith({
    String? id,
    String? label,
    bool? enabled,
    String? provider,
    String? baseUrl,
    String? profile,
    String? responseFormat,
    List<String>? models,
    String? keyRef,
  }) => MediaServiceConfig(
    id: id ?? this.id,
    label: label ?? this.label,
    enabled: enabled ?? this.enabled,
    provider: provider ?? this.provider,
    baseUrl: baseUrl ?? this.baseUrl,
    profile: profile ?? this.profile,
    responseFormat: responseFormat ?? this.responseFormat,
    models: models ?? this.models,
    keyRef: keyRef ?? this.keyRef,
  );

  MediaServiceConfig withModel(String modelId, {required bool on}) {
    final next = [...models]..removeWhere((id) => id == modelId);
    if (on) next.add(modelId);
    return copyWith(models: List.unmodifiable(next));
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'enabled': enabled,
    'provider': provider,
    'baseUrl': baseUrl,
    'profile': profile,
    'responseFormat': responseFormat,
    'models': modelsValue,
    'keyRef': keyRef,
  };
}

List<MediaServiceConfig> mediaServicesOf(Object? value) => [
  if (value is List)
    for (final row in value) ?MediaServiceConfig.tryFrom(row),
];

List<MediaServiceConfig> withMediaService(List<MediaServiceConfig> services, MediaServiceConfig service) {
  final index = services.indexWhere((row) => row.id == service.id);
  if (index < 0) return List.unmodifiable([...services, service]);
  return List.unmodifiable([...services]..[index] = service);
}

List<MediaServiceConfig> withoutMediaService(List<MediaServiceConfig> services, String id) => List.unmodifiable([
  for (final row in services)
    if (row.id != id) row,
]);

MediaServiceConfig? mediaServiceById(Iterable<MediaServiceConfig> services, String id) =>
    services.where((row) => row.id == id).firstOrNull;

MediaPreset? mediaPresetForService(Iterable<MediaPreset> presets, MediaServiceConfig service) {
  for (final preset in presets) {
    if (preset.profile == service.profile && preset.models.any(service.models.contains)) return preset;
  }
  for (final preset in presets) {
    if (preset.profile == service.profile) return preset;
  }
  return null;
}

String mediaServiceTitle(MediaServiceConfig service, Iterable<MediaPreset> presets, {required bool english}) {
  final preset = mediaPresetForService(presets, service);
  if (preset != null && preset.label.isNotEmpty) {
    if (service.label.isEmpty || service.label == preset.label) return preset.title(english);
  }
  return service.title;
}

MediaServiceConfig? mediaServiceFromPreset({
  required MediaPreset preset,
  required MediaCatalog catalog,
  required Iterable<MediaServiceConfig> existing,
  bool reuseKey = true,
}) {
  final models = preset.catalogModels(catalog);
  if (models.isEmpty) return null;
  final donor = reuseKey ? mediaKeyDonor(existing, preset) : null;
  final id = nextMediaServiceId(preset, existing.map((service) => service.id));
  return MediaServiceConfig(
    id: id,
    label: preset.label,
    enabled: true,
    provider: preset.provider,
    baseUrl: preset.baseUrl,
    profile: preset.profile,
    responseFormat: preset.responseFormat,
    models: List.unmodifiable([for (final model in models.take(16)) model.id]),
    keyRef: donor?.keyRef ?? nextMediaCredentialRef(preset, existing.map((service) => service.keyRef)),
  );
}

MediaServiceConfig? mediaKeyDonor(Iterable<MediaServiceConfig> services, MediaPreset preset) {
  for (final service in services) {
    if (service.provider == preset.provider &&
        service.keyRef.isNotEmpty &&
        !mediaTargetOriginChanged(service.baseUrl, preset.baseUrl)) {
      return service;
    }
  }
  return null;
}

enum MediaUrlIssue { invalid, endpoint, rootRequired }

MediaUrlIssue? mediaBaseUrlIssue(String value, String profile) {
  final text = value.trim();
  final uri = Uri.tryParse(text);
  if (text.isEmpty ||
      text.length > 2048 ||
      RegExp(r'[\s\\\x00-\x1f\x7f]').hasMatch(text) ||
      uri == null ||
      uri.scheme != 'https' ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
    return MediaUrlIssue.invalid;
  }
  final path = uri.path.replaceAll(RegExp(r'/+$'), '').toLowerCase();
  if (RegExp(
    r'/(images/(generations|edits)|chat/completions|responses|contents/generations/tasks|video/(submit|status)|video-synthesis|multimodal-generation/generation)(/|$)',
  ).hasMatch(path)) {
    return MediaUrlIssue.endpoint;
  }
  if (const {
        'ark-image',
        'ark-video',
        'ali-wan-image',
        'ali-video',
        'silicon-image',
        'silicon-video',
      }.contains(profile) &&
      path.isNotEmpty) {
    return MediaUrlIssue.rootRequired;
  }
  return null;
}

bool mediaTargetOriginChanged(String before, String after) {
  final a = Uri.tryParse(before.trim());
  final b = Uri.tryParse(after.trim());
  return a == null ||
      b == null ||
      !a.hasAuthority ||
      !b.hasAuthority ||
      !const {'http', 'https'}.contains(a.scheme) ||
      !const {'http', 'https'}.contains(b.scheme) ||
      a.origin != b.origin;
}

String? mediaRequestPreview(String baseUrl, String profile, Object? catalog) {
  if (mediaBaseUrlIssue(baseUrl, profile) != null) return null;
  final profiles = catalog is Map ? catalog['profiles'] : null;
  final spec = profiles is Map ? profiles[profile] : null;
  if (spec is Map) {
    final path = spec['path'];
    if (path is! String || !path.startsWith('/') || path.startsWith('//') || RegExp(r'[\s?#\\]').hasMatch(path)) {
      return null;
    }
    return '${Uri.parse(baseUrl.trim()).origin}$path';
  }
  if (profile == 'openai-gpt-image' || profile == 'openai-compatible') {
    return '${baseUrl.trim().replaceAll(RegExp(r'/+$'), '')}/images/generations';
  }
  return null;
}

final _serviceId = RegExp(r'^[a-z][a-z0-9_]{0,31}$');
final _credentialRef = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,127}$');

String nextMediaServiceId(MediaPreset preset, Iterable<String> used) {
  final taken = used.toSet();
  final base = preset.id.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
  var candidate = _serviceId.hasMatch(base) ? base : 'media_service';
  if (candidate.length > 24) candidate = candidate.substring(0, 24).replaceAll(RegExp(r'_+$'), '');
  var suffix = 2;
  var id = candidate;
  while (taken.contains(id)) {
    id = '${candidate}_$suffix';
    suffix += 1;
  }
  return id;
}

String nextMediaCredentialRef(MediaPreset preset, Iterable<String> used) {
  final taken = used.toSet();
  final group = preset.keyGroup.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_');
  final stem = 'DSH_MEDIA_${group.isEmpty ? 'SERVICE' : group}';
  var ref = '${stem}_API_KEY';
  var suffix = 2;
  while (taken.contains(ref) || !_credentialRef.hasMatch(ref)) {
    ref = '${stem}_${suffix}_API_KEY';
    suffix += 1;
  }
  return ref;
}

Map<String, Object?> mediaDefaultsWith(Object? current, {GenerateKind? kind, String? serviceId, String? modelId}) {
  final map = <String, Object?>{
    if (current is Map)
      for (final MapEntry(:key, :value) in current.entries)
        if (key is String) key: value,
  };
  final prefix = switch (kind) {
    GenerateKind.image => 'image',
    GenerateKind.video => 'video',
    null => null,
  };
  map[prefix == null ? 'serviceId' : '${prefix}ServiceId'] = serviceId ?? '';
  map[prefix == null ? 'modelId' : '${prefix}ModelId'] = modelId ?? '';
  return map;
}
