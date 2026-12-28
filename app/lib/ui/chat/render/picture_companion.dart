import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart' show DshFilesApi;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show NetworkImageLoadException;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../media/gallery.dart' show imageProviderBytes;
import '../../../state/artifact_files.dart' show artifactFilesProvider;
import '../../../state/viewer_network.dart';
import 'markdown_image.dart';

// Compare original bytes, not thumbnails, filenames or URLs. A slow secondary
// source must never hold up the workspace preview.
final pictureCompanionProvider = FutureProvider.autoDispose.family<Uint8List?, (LoadedImage, String)>((
  ref,
  pair,
) async {
  final (image, url) = pair;
  final engine = ref.watch(artifactFilesProvider.select((files) => files.connection?.client.isEngineUrl(url) == true));
  final bytes = engine
      ? await _bytes(await ref.watch(engineImageReaderProvider).read('', url))
      : await ref.watch(pictureDownloadProvider(url).future);
  return listEquals(await _bytes(image), bytes) ? null : bytes;
}, retry: (_, _) => null);

Future<Uint8List> _bytes(LoadedImage image) async => switch (image) {
  RasterImage(:final provider) => await imageProviderBytes(provider),
  SvgImageBytes(:final bytes) => bytes,
};

void retryPictureDownload(WidgetRef ref, String url) {
  if (ref.read(viewerNetworkProvider).hasError) ref.invalidate(viewerNetworkProvider);
  ref.invalidate(pictureDownloadProvider(url));
}

final pictureDownloadProvider = FutureProvider.autoDispose.family<Uint8List, String>((ref, url) async {
  final route = await ref.watch(viewerNetworkProvider.future);
  if (!ref.mounted) throw const HttpException('Download cancelled');
  final client = route.client();
  ref.onDispose(() => client.close(force: true));
  Future<Uint8List> download() async {
    final uri = Uri.parse(url);
    if (!['http', 'https'].contains(uri.scheme) || uri.userInfo.isNotEmpty) {
      throw NetworkImageLoadException(statusCode: 403, uri: uri);
    }
    final request = await client.getUrl(uri);
    request.headers.set(HttpHeaders.acceptHeader, 'image/*');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw NetworkImageLoadException(statusCode: response.statusCode, uri: uri);
    }
    if (response.contentLength > maxMarkdownImageBytes) throw const ImageTooLarge();
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (chunk.length + bytes.length > maxMarkdownImageBytes) throw const ImageTooLarge();
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  try {
    return await download().timeout(const Duration(seconds: 15));
  } finally {
    client.close(force: true);
  }
}, retry: (_, _) => null);
