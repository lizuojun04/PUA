import 'dart:ui' as ui;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../media/clip_source.dart';
import '../../../media/gallery.dart' show imageProviderBytes;
import '../../../media/video.dart';
import '../../../state/agent_workspace.dart';
import '../../../state/artifact_files.dart';
import '../../../state/artifacts.dart';
import '../../../state/viewer_network.dart';
import '../../theme/app_icons.dart';
import '../artifact_preview.dart';
import '../media/media_video_viewer.dart';
import 'markdown_image.dart';
import 'picture_companion.dart';

typedef Clip = ({String session, String path, bool gif, bool web});

final _poster = FutureProvider.autoDispose.family<ClipPoster, Clip>((ref, clip) async {
  final files = ref.watch(artifactFilesProvider);
  final video = ref.watch(mediaVideoChannelProvider);
  if (!clip.web && clip.session.startsWith(agentWorkspacePrefix) && !files.isLocal) {
    return workspacePoster(files, clip.session, clip.path);
  }
  if (clip.gif) {
    final bytes = clip.web
        ? await ref.watch(pictureDownloadProvider(clip.path).future)
        : await imageProviderBytes(
            (await ref.watch(workspaceImageReaderProvider).read(clip.session, clip.path) as RasterImage).provider,
          );
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 480, allowUpscaling: false);
    try {
      final frame = await codec.getNextFrame();
      try {
        final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
        return (bytes: data!.buffer.asUint8List(), durationMs: null);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }
  if (clip.web || clip.session.startsWith(agentWorkspacePrefix)) {
    final source = clip.web
        ? await ClipSource.web(await ref.watch(viewerNetworkProvider.future), Uri.parse(clip.path))
        : await ClipSource.workspace(files, clip.session, clip.path);
    try {
      if (!ref.mounted) throw const ArtifactError('offline');
      ref.onDispose(source.close);
      return await video.streamPoster(source);
    } finally {
      source.close();
    }
  }
  if (!files.isLocal) throw const ArtifactError('unsupported');
  final file = await files.materialize(clip.session, Artifact(path: clip.path, origin: ArtifactOrigin.linked, turn: 0));
  final data = await video.poster(file.path);
  if (data == null) throw const ArtifactError('unsupported');
  return (bytes: data, durationMs: null);
}, retry: (_, _) => null);

class MotionPreview extends ConsumerWidget {
  const MotionPreview({super.key, required this.clip, this.width, this.height, this.companion});
  final Clip clip;
  final double? width, height;
  final String? companion;

  void _open(BuildContext context, WidgetRef ref) {
    if (clip.gif) {
      Navigator.of(context)
          .push<void>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => _GifViewer(clip: clip)));
    } else {
      openMediaVideoViewer(context, ref, clip.session, MediaItem(path: clip.path, mime: 'video/*'));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final poster = ref.watch(_poster(clip));
    if (poster.hasError && companion != null) return MarkdownImage(url: companion!, width: width, height: height);
    final data = poster.value;
    final duration = data?.durationMs;
    final badge = clip.gif
        ? 'GIF'
        : duration == null
        ? 'Video'
        : mediaVideoTime(duration);
    final cover = data == null
        ? SizedBox(
            width: width ?? 300,
            height: height ?? 148,
            child: Center(
              child: poster.isLoading
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(imageErrorText(poster.error!), textAlign: TextAlign.center),
                    ),
            ),
          )
        : Image.memory(data.bytes, width: width, height: height, fit: BoxFit.contain);
    return Semantics(
      button: true,
      label: '$badge · ${imageDisplayName(clip.path)}',
      child: GestureDetector(
        onTap: () => _open(context, ref),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: maxMarkdownImageHeight),
            child: Stack(
              alignment: Alignment.center,
              children: [
                cover,
                if (!clip.gif && data != null)
                  const DecoratedBox(
                    decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black54),
                    child: Padding(
                      padding: EdgeInsets.all(10),
                      child: Icon(AppIcons.play, size: 28, color: Colors.white),
                    ),
                  ),
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(5)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Text(badge, style: const TextStyle(color: Colors.white, fontSize: 12)),
                    ),
                  ),
                ),
                if (poster.hasError)
                  Positioned(
                    left: 0,
                    top: 0,
                    child: IconButton(
                      icon: const Icon(AppIcons.refresh),
                      tooltip: context.l10n.commonRetry,
                      onPressed: () {
                        if (clip.web && clip.gif) retryPictureDownload(ref, clip.path);
                        ref.invalidate(_poster(clip));
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GifViewer extends ConsumerWidget {
  const _GifViewer({required this.clip});
  final Clip clip;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final image = clip.web
        ? ref.watch(pictureDownloadProvider(clip.path)).whenData<ImageProvider>((data) => MemoryImage(data))
        : ref.watch(_gif(clip));
    return image.when(
      data: (image) => ImageViewerPage(title: imageDisplayName(clip.path), image: image),
      loading: () => Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(imageErrorText(e))),
      ),
    );
  }
}

final _gif = FutureProvider.autoDispose.family<ImageProvider, Clip>((ref, clip) async {
  final image = await ref.watch(workspaceImageReaderProvider).read(clip.session, clip.path);
  return (image as RasterImage).provider;
}, retry: (_, _) => null);
