import 'dart:convert';
import 'dart:typed_data';

import 'api.dart' show TavernModelConfig;

enum TavernAuthoringImageWireForm { openAiChatImageUrl }

final class TavernAuthoringImageCapability {
  TavernAuthoringImageCapability({
    required this.baseUrl,
    required this.model,
    required this.deepseek,
    required this.thinking,
    required this.profile,
    required this.version,
    required Set<String> formats,
    required this.maxImageBytes,
    required this.maxPixelWidth,
    required this.maxPixelHeight,
    this.wireForm = TavernAuthoringImageWireForm.openAiChatImageUrl,
  }) : formats = Set.unmodifiable(formats);

  final String baseUrl, model, profile, version;
  final bool deepseek, thinking;
  final TavernAuthoringImageWireForm wireForm;
  final Set<String> formats;
  final int maxImageBytes, maxPixelWidth, maxPixelHeight;
}

abstract interface class TavernAuthoringAcceptedImage {
  String get requestId;
  String get captureId;
  String get draftId;
  int get draftRevision;
  String get physicalResourceId;
  List<String> get changeIds;
  String get mimeType;
  int get pixelWidth;
  int get pixelHeight;
  Uint8List get bytes;
}

abstract interface class TavernAuthoringImageClient {
  TavernAuthoringImageCapability? imageInputFor(TavernModelConfig config);

  Map<String, Object?> encodeAuthoringImage(
    TavernAuthoringImageCapability capability,
    TavernAuthoringAcceptedImage image,
  );
}

Map<String, Object?> encodeAuthoringOpenAiImage(TavernAuthoringAcceptedImage image, {String? detail}) {
  if (detail != null && detail != 'auto' && detail != 'low' && detail != 'high') {
    throw ArgumentError.value(detail, 'detail', 'Use auto, low or high.');
  }
  return {
    'type': 'image_url',
    'image_url': {'url': 'data:${image.mimeType};base64,${base64Encode(image.bytes)}', 'detail': ?detail},
  };
}
