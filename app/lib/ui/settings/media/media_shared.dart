import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/engine_settings_state.dart';
import '../../../state/media_catalog.dart';
import '../../../state/media_generation.dart' show GenerateKind;
import '../../../state/media_settings.dart';
import '../../theme/theme.dart';

const mediaServiceLimit = 8;

List<Map<String, Object?>> mediaServiceRows(Iterable<MediaServiceConfig> services) => [
  for (final service in services) service.toJson(),
];

Future<bool> mediaWriteService(
  SettingsEditor editor,
  FieldRef field,
  List<MediaServiceConfig> services,
  MediaServiceConfig service,
) {
  final current = mediaServiceById(services, service.id);
  if (current != null && jsonEquals(current.toJson(), service.toJson())) return Future.value(true);
  return editor.set(field, mediaServiceRows(withMediaService(services, service)));
}

(String, String)? mediaDefaultPair(Object? defaults, GenerateKind kind) {
  if (defaults is! Map) return null;
  final prefix = kind == GenerateKind.image ? 'image' : 'video';
  final service = defaults['${prefix}ServiceId'];
  final model = defaults['${prefix}ModelId'];
  if (service is String && service.isNotEmpty && model is String && model.isNotEmpty) return (service, model);
  return null;
}

(String, String)? mediaDefaultPairLegacy(Object? defaults) {
  if (defaults is! Map) return null;
  final service = defaults['serviceId'];
  final model = defaults['modelId'];
  if (service is String && service.isNotEmpty && model is String && model.isNotEmpty) return (service, model);
  return null;
}

Map<String, Object?>? mediaDefaultsClearedFor(Object? defaults, String serviceId) {
  if (defaults is! Map) return null;
  Map<String, Object?>? next;
  for (final kind in const <GenerateKind?>[GenerateKind.image, GenerateKind.video, null]) {
    final prefix = switch (kind) {
      GenerateKind.image => 'image',
      GenerateKind.video => 'video',
      null => null,
    };
    final service = defaults[prefix == null ? 'serviceId' : '${prefix}ServiceId'];
    if (service == serviceId) next = mediaDefaultsWith(next ?? defaults, kind: kind);
  }
  return next;
}

bool mediaCatalogReady(MediaCatalog catalog) => catalog.status == MediaCatalogStatus.ready && catalog.models.isNotEmpty;

String? mediaCatalogNote(MediaCatalog catalog, L10n l10n) => switch (catalog.status) {
  MediaCatalogStatus.loading => null,
  MediaCatalogStatus.ready => catalog.models.isEmpty ? l10n.mediaSettingsCatalogEmpty : null,
  MediaCatalogStatus.missing => l10n.mediaSettingsCatalogMissing,
  MediaCatalogStatus.unsupported || MediaCatalogStatus.broken => l10n.mediaSettingsCatalogBroken,
};

class MediaInlineError extends StatelessWidget {
  const MediaInlineError(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
    child: Text(
      message,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).danger, height: 1.5),
    ),
  );
}
