import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../media/gallery.dart' show imageProviderBytes;
import 'markdown_image.dart';

// Compare original bytes, not thumbnails, filenames or URLs. A slow secondary
// source must never hold up the workspace preview.
final pictureCompanionProvider = FutureProvider.autoDispose.family<Uint8List?, (LoadedImage, String)>((
  ref,
  pair,
) async {
  final (image, url) = pair;
  final bytes = await ref.watch(pictureDownloadProvider(url).future);
  final original = switch (image) {
    RasterImage(:final provider) => await imageProviderBytes(provider),
    SvgImageBytes(:final bytes) => bytes,
  };
  return listEquals(original, bytes) ? null : bytes;
}, retry: (_, _) => null);

final pictureDownloadProvider = FutureProvider.autoDispose.family<Uint8List, String>((ref, url) async {
  final client = HttpClient();
  ref.onDispose(() => client.close(force: true));
  Future<Uint8List> download() async {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) throw HttpException('Image download failed');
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
