import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gpt_markdown/custom_widgets/svg_image.dart' show isSvgUrl, memorySvg;

import '../../../l10n/l10n.dart';
import '../../../state/artifact_files.dart';
import '../../../state/artifacts.dart';
import '../../../state/chat_state.dart';
import '../../../state/emoji_state.dart';
import '../../../state/image_snapshots.dart';
import '../../../state/sessions_state.dart';
import '../../../media/gallery.dart' show imageProviderBytes;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../artifact_preview.dart';
import '../media/media_paths.dart';
import '../widgets/image_actions.dart';
import '../widgets/image_gallery.dart' show ViewerImage;
import 'picture_companion.dart';
import 'motion_preview.dart';

const maxMarkdownImageBytes = 20 * 1024 * 1024;

const maxMarkdownImageHeight = 480.0;

ImageProvider inlineImageProvider(ImageProvider source, double dpr, Size? hint) => ResizeImage(
  source,
  width: (math.min(hint?.width ?? AppSpace.readingWidth, AppSpace.readingWidth) * dpr).round(),
  height: (math.min(hint?.height ?? maxMarkdownImageHeight, maxMarkdownImageHeight) * dpr).round(),
  policy: ResizeImagePolicy.fit,
);

sealed class ImageSource {
  const ImageSource();
}

class WebImageSource extends ImageSource {
  const WebImageSource(this.url);
  final String url;
}

class DataImageSource extends ImageSource {
  const DataImageSource(this.url);
  final String url;
}

class WorkspaceImageSource extends ImageSource {
  const WorkspaceImageSource(this.path);

  final String path;
}

class UnsupportedImageSource extends ImageSource {
  const UnsupportedImageSource();
}

ImageSource imageSourceOf(String url) {
  var target = url.trim();
  if (target.startsWith('<') && target.endsWith('>')) {
    target = target.substring(1, target.length - 1).trim();
  }
  final lower = target.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return WebImageSource(target);
  }
  if (lower.startsWith('data:')) return DataImageSource(target);
  final path = resolveWorkspaceLink(url);
  return path == null ? const UnsupportedImageSource() : WorkspaceImageSource(path);
}

String workspaceImagePath(String path, {String? baseDir, String? cwd, bool local = false}) {
  if (isSandboxLink(path)) return path;
  final base = baseDir ?? cwd ?? (local ? localWorkspaceDir : null);
  return resolveSessionPath(path, cwd: base);
}

String imageDisplayName(String url) {
  final source = imageSourceOf(url);
  final path = switch (source) {
    WorkspaceImageSource(:final path) => path,
    WebImageSource(:final url) => Uri.tryParse(url)?.path ?? url,
    DataImageSource() => '',
    UnsupportedImageSource() => url,
  };
  final name = baseName(path.trim());
  return name.isEmpty ? appL10n.chatImage : name;
}

class MarkdownImageScope extends InheritedWidget {
  const MarkdownImageScope({super.key, required this.sessionId, this.baseDir, this.turn, required super.child});

  final String sessionId;

  final String? baseDir;

  final int? turn;

  static MarkdownImageScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MarkdownImageScope>();

  @override
  bool updateShouldNotify(MarkdownImageScope oldWidget) =>
      sessionId != oldWidget.sessionId || baseDir != oldWidget.baseDir || turn != oldWidget.turn;
}

class MarkdownGalleryScope extends InheritedWidget {
  const MarkdownGalleryScope({super.key, required super.child});

  static List<_MarkdownImageState> _imagesOf(BuildContext context) {
    final root = context.getElementForInheritedWidgetOfExactType<MarkdownGalleryScope>();
    if (root == null) return const [];
    final images = <_MarkdownImageState>[];
    void visit(Element element) {
      if (element.widget is MarkdownGalleryScope) return;
      if (element is StatefulElement && element.state is _MarkdownImageState) {
        final image = element.state as _MarkdownImageState;
        if (image._source is WorkspaceImageSource && image._engineUrl == null
            ? image._workspaceGallery
            : image._galleryImage != null) {
          images.add(image);
        }
        if (image.widget.companion == null) return;
      }
      element.visitChildElements(visit);
    }

    root.visitChildElements(visit);
    return images;
  }

  @override
  bool updateShouldNotify(MarkdownGalleryScope oldWidget) => false;
}

sealed class LoadedImage {
  const LoadedImage();
}

class RasterImage extends LoadedImage {
  const RasterImage(this.provider);
  final ImageProvider provider;
}

class SvgImageBytes extends LoadedImage {
  const SvgImageBytes(this.bytes);
  final Uint8List bytes;
}

abstract interface class WorkspaceImageReader {
  Future<LoadedImage> read(String sessionId, String path);
}

class ImageTooLarge implements Exception {
  const ImageTooLarge();
}

class ArtifactImageReader implements WorkspaceImageReader {
  const ArtifactImageReader(this.files, {this.turn});

  final ArtifactFiles files;
  final int? turn;

  @override
  Future<LoadedImage> read(String sessionId, String path) async {
    if (files.connection == null) throw const ArtifactError('offline');
    if (!files.canFetchFor(sessionId)) throw const ArtifactError('unsupported');
    final file = await files
        .materialize(
          sessionId,
          Artifact(path: path, origin: ArtifactOrigin.linked, turn: turn ?? 0, snapshotImage: turn != null),
          maxBytes: maxMarkdownImageBytes,
        )
        .onError<ArtifactError>(
          (_, _) => throw const ImageTooLarge(),
          test: (error) => error.code == 'workspace-file/too-large',
        );
    if (isSvgUrl(path)) return SvgImageBytes(await file.readAsBytes());
    return RasterImage(FileImage(file));
  }
}

class CachedImageReader implements WorkspaceImageReader {
  CachedImageReader(this.inner, {this.capacity = 64, this.keeps});

  final WorkspaceImageReader inner;
  final int capacity;

  final bool Function(LoadedImage image)? keeps;
  final _pending = <(String, String), Future<LoadedImage>>{};
  final _done = <(String, String), LoadedImage>{};

  LoadedImage? peek(String sessionId, String path) {
    final key = (sessionId, path);
    final hit = _done.remove(key);
    if (hit != null) _done[key] = hit;
    return hit;
  }

  @override
  Future<LoadedImage> read(String sessionId, String path) {
    final key = (sessionId, path);
    final done = peek(sessionId, path);
    if (done != null) return SynchronousFuture(done);
    final pending = _pending[key];
    if (pending != null) return pending;
    final request = Completer<LoadedImage>();
    _pending[key] = request.future;
    request.complete(
      Future.sync(() => inner.read(sessionId, path)).then(
        (image) {
          if (!identical(_pending[key], request.future)) return image;
          _pending.remove(key);
          if (keeps?.call(image) == false) return image;
          _done[key] = image;
          while (_done.length > capacity) {
            _done.remove(_done.keys.first);
          }
          return image;
        },
        onError: (Object error, StackTrace stack) {
          if (identical(_pending[key], request.future)) _pending.remove(key);
          Error.throwWithStackTrace(error, stack);
        },
      ),
    );
    return request.future;
  }

  void forget(String sessionId, String path) {
    _pending.remove((sessionId, path));
    _done.remove((sessionId, path));
  }
}

class EngineImageReader implements WorkspaceImageReader {
  const EngineImageReader(this.client);

  final DshClient? client;

  @override
  Future<LoadedImage> read(String sessionId, String path) async {
    final client = this.client;
    if (client == null) throw const ArtifactError('offline');
    final bytes = await client.readEngineUrl(path, maxBytes: maxMarkdownImageBytes);
    return isSvgUrl(path) ? SvgImageBytes(bytes) : RasterImage(MemoryImage(bytes));
  }
}

const maxHeldEngineImageBytes = 256 * 1024;

final engineImageReaderProvider = Provider<CachedImageReader>(
  (ref) => CachedImageReader(
    EngineImageReader(ref.watch(artifactFilesProvider).connection?.client),
    capacity: 32,
    keeps: (image) => switch (image) {
      RasterImage(provider: MemoryImage(:final bytes)) ||
      SvgImageBytes(:final bytes) => bytes.length <= maxHeldEngineImageBytes,
      _ => true,
    },
  ),
);

final workspaceImageReaderProvider = Provider<CachedImageReader>(
  (ref) => CachedImageReader(ArtifactImageReader(ref.watch(artifactFilesProvider))),
);

final turnWorkspaceImageReaderProvider = Provider.autoDispose.family<CachedImageReader, int>(
  (ref, turn) => CachedImageReader(ArtifactImageReader(ref.watch(artifactFilesProvider), turn: turn)),
);

String imageErrorText(Object error) {
  final code = switch (error) {
    ImageTooLarge() || ImageSnapshotTooLarge() => 'too-large',
    ImageSnapshotMissing() || PathNotFoundException() => 'missing',
    NetworkImageLoadException(statusCode: 404 || 410) => 'missing',
    NetworkImageLoadException(statusCode: 401 || 403) || PathAccessException() => 'denied',
    TimeoutException() || SocketException(osError: OSError(errorCode: 110)) => 'timeout',
    SocketException() || HttpException() || NetworkImageLoadException() => 'network',
    ArtifactError(:final code) => code,
    PlatformException(:final code) => code,
    DshRemoteException(:final code) => code,
    DshTransportException() || DshCarrierLostException() => 'offline',
    _ => '',
  };
  return switch (code) {
    'missing' || 'workspace-file/not-found' => appL10n.chatImageNotFound,
    'offline' => appL10n.chatImageOffline,
    'too-large' || 'workspace-file/too-large' => appL10n.chatImageTooLarge,
    'denied' || 'workspace-file/not-allowed' || 'workspace-file/outside-workspace' => appL10n.chatImageAccessDenied,
    'timeout' => appL10n.chatImageTimeout,
    'network' => appL10n.chatImageDownloadFailed,
    'unsupported' || 'workspace-file/unsupported' || 'workspace-file/read-failed' => appL10n.chatImageReadFailed,
    _ => appL10n.chatImageDisplayFailed,
  };
}

final _knownSizes = <String, Size>{};

void _rememberSize(String key, Size size) {
  _knownSizes.remove(key);
  _knownSizes[key] = size;
  while (_knownSizes.length > 256) {
    _knownSizes.remove(_knownSizes.keys.first);
  }
}

final _dataImages = <String, Uint8List?>{};

Uint8List? _dataBytes(String url) {
  final hit = _dataImages.remove(url);
  if (hit != null || _dataImages.containsKey(url)) {
    _dataImages[url] = hit;
    return hit;
  }
  Uint8List? bytes;
  try {
    bytes = UriData.parse(url).contentAsBytes();
  } on FormatException {
    bytes = null;
  }
  _dataImages[url] = bytes;
  while (_dataImages.length > 32) {
    _dataImages.remove(_dataImages.keys.first);
  }
  return bytes;
}

Widget markdownImageBuilder(BuildContext context, String url, double? width, double? height) =>
    MarkdownImage(url: url, width: width, height: height);

class MarkdownImageFont extends InheritedWidget {
  const MarkdownImageFont({super.key, required this.size, required super.child});

  final double size;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MarkdownImageFont>()?.size ?? AppType.chatBody(context).fontSize!;

  @override
  bool updateShouldNotify(MarkdownImageFont oldWidget) => size != oldWidget.size;
}

bool _inlineEmoji(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.fragment == 'dsh-emoji-block') return false;
  final parts = uri.pathSegments;
  return (parts.length == 5 || parts.length == 6) &&
      parts[0] == 'api' &&
      parts[1] == 'dsh-emoji' &&
      parts[2] == 'assets' &&
      parts.skip(3).every((part) => part.isNotEmpty);
}

class MarkdownImage extends ConsumerStatefulWidget {
  const MarkdownImage({super.key, required this.url, this.width, this.height, this.companion});

  final String? companion;

  final String url;
  final double? width;
  final double? height;

  @override
  ConsumerState<MarkdownImage> createState() => _MarkdownImageState();
}

class _MarkdownImageState extends ConsumerState<MarkdownImage> {
  late ImageSource _source = imageSourceOf(widget.url);

  String? _sessionId;
  String? _path;
  int? _turn;

  CachedImageReader get _workspaceReader =>
      ref.read(_turn == null ? workspaceImageReaderProvider : turnWorkspaceImageReaderProvider(_turn!));

  String? _engineUrl;
  Future<LoadedImage>? _future;
  LoadedImage? _loaded;
  Object? _error;
  double? _emojiSide;

  int _attempt = 0;

  String get _sizeKey => '${_sessionId ?? ''}\n${_turn ?? ''}\n${_path ?? widget.url}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(MarkdownImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _source = imageSourceOf(widget.url);
      _resolve();
    }
  }

  bool get _motion =>
      RegExp(r'\.(gif|mp4|m4v|mov|webm|mkv|avi|3gp)$', caseSensitive: false).hasMatch(imageDisplayName(widget.url));

  void _resolve() {
    final source = _source;
    final url = source is WebImageSource ? source.url : widget.url.trim();
    final engine =
        (source is WebImageSource || source is WorkspaceImageSource) &&
        (ref.read(artifactFilesProvider).connection?.client.isEngineUrl(url) ?? false);
    if (source is WebImageSource || engine) {
      final next = engine ? url : null;
      if (next == _engineUrl && (next == null || _future != null || _loaded != null)) return;
      _engineUrl = next;
      _sessionId = null;
      _path = null;
      _future = null;
      _loaded = null;
      _error = null;
      if (next != null) _load();
      return;
    }
    _engineUrl = null;
    if (source is! WorkspaceImageSource) return;
    final scope = MarkdownImageScope.maybeOf(context);
    final sessionId = scope?.sessionId ?? ref.read(currentSessionProvider);
    if (sessionId == null) {
      _sessionId = null;
      _path = null;
      _future = null;
      _loaded = null;
      _error = const ArtifactError('offline');
      return;
    }
    final local = ref.read(artifactFilesProvider).isLocal;
    final baseDir = scope?.baseDir;
    final path = workspaceImagePath(
      source.path,
      baseDir: baseDir,
      cwd: baseDir == null && !source.path.startsWith('/') ? _cwdOf(sessionId) : null,
      local: local,
    );
    final turn = scope?.turn;
    if (sessionId == _sessionId && path == _path && turn == _turn && (_future != null || _loaded != null)) return;
    _sessionId = sessionId;
    _path = path;
    _turn = turn;
    if (!_motion) _load();
  }

  String? _cwdOf(String sessionId) {
    final chat = chatProvider(sessionId);
    final header = ref.exists(chat) ? ref.read(chat.notifier).header : null;
    return header?.cwd ?? ref.read(sessionsProvider).value?.where((s) => s.sessionId == sessionId).firstOrNull?.cwd;
  }

  void _load() {
    final engineUrl = _engineUrl;
    final reader = engineUrl != null ? ref.read(engineImageReaderProvider) : _workspaceReader;
    final sessionId = engineUrl != null ? '' : _sessionId!;
    final path = engineUrl ?? _path!;
    _error = null;
    _loaded = reader.peek(sessionId, path);
    if (_loaded != null) {
      _future = null;
      return;
    }
    final future = _future = reader.read(sessionId, path);
    future.then(
      (image) {
        if (!mounted || _future != future) return;
        setState(() => _loaded = image);
      },
      onError: (Object error) {
        if (!mounted || _future != future) return;
        setState(() => _error = error);
      },
    );
  }

  ImageProvider? _inlineProvider;

  ImageProvider? _galleryImage;

  bool _workspaceGallery = false;

  void _retry() {
    _inlineProvider?.evict();
    setState(() {
      _attempt += 1;
      final source = _source;
      if (_engineUrl != null) {
        ref.read(engineImageReaderProvider).forget('', _engineUrl!);
        _load();
      } else if (source is WorkspaceImageSource && _sessionId != null && _path != null) {
        _workspaceReader.forget(_sessionId!, _path!);
        _load();
      } else if (source is WebImageSource) {
        retryPictureDownload(ref, source.url);
      }
    });
  }

  void _open(ImageProvider? image) {
    final source = _source;
    final sessionId = _sessionId;
    final path = _path;
    if (source is WorkspaceImageSource && sessionId != null && path != null) {
      final group = image == null
          ? <_MarkdownImageState>[]
          : MarkdownGalleryScope._imagesOf(context)
                .where((state) => state._source is WorkspaceImageSource && state._sessionId == sessionId)
                .toList();
      final initial = group.indexOf(this);
      final artifacts = initial < 0
          ? null
          : [
              for (final state in group)
                Artifact(
                  path: state._path!,
                  origin: ArtifactOrigin.linked,
                  turn: state._turn ?? 0,
                  snapshotImage: state._turn != null,
                ),
            ];
      unawaited(
        openPreview(
          context,
          ArtifactPreviewPage(
            sessionId: sessionId,
            artifact: Artifact(
              path: path,
              origin: ArtifactOrigin.linked,
              turn: _turn ?? 0,
              snapshotImage: _turn != null,
            ),
            gallery: artifacts,
            initial: initial < 0 ? 0 : initial,
          ),
        ),
      );
      return;
    }
    if (image != null) {
      final group = MarkdownGalleryScope._imagesOf(context)
          .where((state) => state._source is! WorkspaceImageSource || state._engineUrl != null)
          .toList();
      final initial = group.indexOf(this);
      unawaited(
        openPreview(
          context,
          ImageViewerPage.gallery(
            images: initial < 0
                ? [ViewerImage(name: imageDisplayName(widget.url), image: image)]
                : [
                    for (final state in group)
                      ViewerImage(name: imageDisplayName(state.widget.url), image: state._galleryImage!),
                  ],
            initial: initial < 0 ? 0 : initial,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_turn case final turn?) ref.watch(turnWorkspaceImageReaderProvider(turn));
    ref.listen(artifactFilesProvider.select((files) => files.connection?.client), (_, _) {
      if (_source is! WebImageSource && _source is! WorkspaceImageSource) return;
      setState(() {
        _engineUrl = null;
        _future = null;
        _loaded = null;
        _error = null;
        _resolve();
      });
    });
    final l10n = context.l10n;
    final client = ref.watch(artifactFilesProvider.select((files) => files.connection?.client));
    _emojiSide =
        _engineUrl != null &&
            client != null &&
            widget.width == null &&
            widget.height == null &&
            _inlineEmoji(_engineUrl!)
        ? MarkdownImageFont.of(context) * ref.watch(emojiSizeProvider(client))
        : null;
    _galleryImage = null;
    _workspaceGallery = false;
    if (_source is WorkspaceImageSource &&
        _sessionId != null &&
        _path != null &&
        ref.exists(chatProvider(_sessionId!))) {
      final shown = ref.watch(sessionMediaPathsProvider(_sessionId!));
      if (shownInMediaCard(shown, _path!)) return const SizedBox.shrink();
    }
    final name = imageDisplayName(widget.url);
    if (_motion &&
        _engineUrl == null &&
        (_source is WebImageSource || (_source is WorkspaceImageSource && _path != null))) {
      final web = _source is WebImageSource;
      return MotionPreview(
        clip: (
          session: web ? '' : _sessionId!,
          path: web ? (_source as WebImageSource).url : _path!,
          gif: name.toLowerCase().endsWith('.gif'),
          web: web,
        ),
        width: widget.width,
        height: widget.height,
        companion: widget.companion,
      );
    }
    Widget placeholder() => _emojiSide == null
        ? _ImagePlaceholder(size: _knownSizes[_sizeKey], hint: _hint)
        : SizedBox.square(
            dimension: _emojiSide,
            child: _ImagePlaceholder(hint: _hint),
          );
    Widget failed(Object? error) {
      if (widget.companion case final url? when _loaded == null) {
        if (client?.isEngineUrl(url) == true) {
          return MarkdownImage(url: url, width: widget.width, height: widget.height);
        }
        return Consumer(
          builder: (context, ref, _) {
            final download = ref.watch(pictureDownloadProvider(url));
            if (download.hasError) {
              final message = error == null ? l10n.chatImageDecodeFailed : imageErrorText(error);
              return _ImageError(
                name: name,
                message: message,
                action: l10n.chatImageTapToRetry,
                onTap: () {
                  retryPictureDownload(ref, url);
                  _retry();
                },
              );
            }
            final bytes = download.value;
            return bytes == null ? placeholder() : MarkdownImage(url: url, width: widget.width, height: widget.height);
          },
        );
      }
      final message = error == null ? l10n.chatImageDecodeFailed : imageErrorText(error);
      if (error is ImageTooLarge && _source is WorkspaceImageSource) {
        return _ImageError(name: name, message: message, action: l10n.chatImageTapToView, onTap: () => _open(null));
      }
      return _ImageError(name: name, message: message, action: l10n.chatImageTapToRetry, onTap: _retry);
    }

    Widget read() {
      final loaded = _loaded;
      if (_error != null) return failed(_error);
      if (loaded == null) return placeholder();
      return switch (loaded) {
        RasterImage(:final provider) => _raster(provider, placeholder: placeholder, failed: failed),
        SvgImageBytes(:final bytes) => _framed(
          memorySvg(bytes, fit: BoxFit.contain, error: (_) => failed(null)),
          onTap: null,
        ),
      };
    }

    final source = _source;
    final Widget child;
    switch (source) {
      case UnsupportedImageSource():
        child = _ImageError(name: name, message: l10n.chatImageUnsupportedAddress);
      case WebImageSource() when _engineUrl != null:
        child = read();
      case WebImageSource(:final url):
        final download = ref.watch(pictureDownloadProvider(url));
        child = switch (download) {
          AsyncError(:final error) => failed(error),
          AsyncData(:final value) when isSvgUrl(url) => _framed(
            memorySvg(value, fit: BoxFit.contain, error: (_) => failed(null)),
            onTap: null,
          ),
          AsyncData(:final value) => _raster(MemoryImage(value), placeholder: placeholder, failed: failed),
          _ => placeholder(),
        };
      case DataImageSource(:final url):
        final bytes = _dataBytes(url);
        if (bytes == null) {
          child = failed(null);
        } else if (isSvgUrl(url)) {
          child = _framed(memorySvg(bytes, fit: BoxFit.contain, error: (_) => failed(null)), onTap: null);
        } else {
          child = _raster(MemoryImage(bytes), placeholder: placeholder, failed: failed);
        }
      case WorkspaceImageSource():
        _workspaceGallery =
            _sessionId != null &&
            _path != null &&
            previewModeOf(_path!) == PreviewMode.image &&
            _error == null &&
            _loaded is! SvgImageBytes;
        child = read();
    }
    final primary = Semantics(image: true, label: name, child: child);
    if (widget.companion case final url? when _loaded != null && _engineUrl == null) {
      final bytes = ref.watch(pictureCompanionProvider((_loaded!, url))).value;
      if (bytes != null) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            primary,
            MarkdownImage(url: url, width: widget.width, height: widget.height),
          ],
        );
      }
    }
    return primary;
  }

  Size? get _hint {
    final emojiSide = _emojiSide;
    if (emojiSide != null) return Size.square(emojiSide);
    final w = widget.width;
    final h = widget.height;
    return w != null && h != null && w > 0 && h > 0 ? Size(w, h) : null;
  }

  Widget _raster(
    ImageProvider provider, {
    required Widget Function() placeholder,
    required Widget Function(Object? error) failed,
  }) {
    _galleryImage = provider;
    final resized = _emojiSide != null
        ? provider
        : inlineImageProvider(provider, MediaQuery.devicePixelRatioOf(context), _hint);
    _inlineProvider = resized;
    return _SizeProbe(
      provider: resized,
      sizeKey: _sizeKey,
      child: Image(
        key: ValueKey((resized, _attempt)),
        image: resized,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        frameBuilder: (context, image, frame, synchronous) {
          if (frame == null) return placeholder();
          return _framed(image, onTap: () => _open(provider), onLongPress: () => _actions(provider));
        },
        errorBuilder: (context, error, _) {
          _galleryImage = null;
          _workspaceGallery = false;
          return failed(
            error is IOException || error is NetworkImageLoadException || error is TimeoutException ? error : null,
          );
        },
      ),
    );
  }

  Widget _framed(Widget image, {required VoidCallback? onTap, VoidCallback? onLongPress}) {
    if (_emojiSide case final side?) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox.square(dimension: side, child: image),
      );
    }
    final colors = Theme.of(context).colorScheme;
    final hint = _hint;
    Widget framed = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: hint?.width ?? double.infinity,
        maxHeight: hint?.height ?? maxMarkdownImageHeight,
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(
          shape: RoundedSuperellipseBorder(
            borderRadius: AppShape.radiusMd,
            side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.6), width: 0.5),
          ),
        ),
        child: Squircle.clip(radius: AppShape.md, child: image),
      ),
    );
    if (onTap != null || onLongPress != null) {
      framed = GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, onLongPress: onLongPress, child: framed);
    }
    return framed;
  }

  void _actions(ImageProvider provider) => showImageActions(
    context,
    image: provider,
    load: () => imageProviderBytes(provider),
    name: imageDisplayName(widget.url),
  );
}

class _SizeProbe extends StatefulWidget {
  const _SizeProbe({required this.provider, required this.sizeKey, required this.child});

  final ImageProvider provider;
  final String sizeKey;
  final Widget child;

  @override
  State<_SizeProbe> createState() => _SizeProbeState();
}

class _SizeProbeState extends State<_SizeProbe> {
  ImageStream? _stream;
  late final _listener = ImageStreamListener((info, _) {
    _rememberSize(widget.sizeKey, Size(info.image.width / info.scale, info.image.height / info.scale));
    info.dispose();
    _stop();
  }, onError: (_, _) => _stop());

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_knownSizes.containsKey(widget.sizeKey)) return;
    _stop();
    _stream = widget.provider.resolve(createLocalImageConfiguration(context))..addListener(_listener);
  }

  void _stop() {
    _stream?.removeListener(_listener);
    _stream = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder({this.size, this.hint});

  final Size? size;
  final Size? hint;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final hasWallpaper = DshSurfaces.maybeOf(context)?.hasWallpaper ?? false;
    final known = size ?? hint;
    final aspect = known == null || known.height <= 0 ? 4 / 3 : known.width / known.height;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: known?.width ?? double.infinity,
        maxHeight: hint?.height ?? maxMarkdownImageHeight,
      ),
      child: AspectRatio(
        aspectRatio: aspect,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: hasWallpaper ? dsh.codeWellBg.withValues(alpha: 0.72) : dsh.codeWellBg,
            shape: RoundedSuperellipseBorder(
              borderRadius: AppShape.radiusMd,
              side: BorderSide(
                color: hasWallpaper ? dsh.codeWellBorder.withValues(alpha: 0.55) : dsh.codeWellBorder,
                width: 0.5,
              ),
            ),
          ),
          child: Center(
            child: Icon(AppIcons.image, size: 22, color: Theme.of(context).clientStyle.colors['image'] ?? dsh.textTertiary),
          ),
        ),
      ),
    );
  }
}

class _ImageError extends StatelessWidget {
  const _ImageError({required this.name, required this.message, this.action, this.onTap});

  final String name;
  final String message;

  final String? action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final hasWallpaper = DshSurfaces.maybeOf(context)?.hasWallpaper ?? false;
    final text = theme.textTheme.bodyMedium;
    Widget tile = DecoratedBox(
      decoration: ShapeDecoration(
        color: hasWallpaper ? dsh.codeWellBg.withValues(alpha: 0.72) : dsh.codeWellBg,
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusMd,
          side: BorderSide(
            color: hasWallpaper ? dsh.codeWellBorder.withValues(alpha: 0.55) : dsh.codeWellBorder,
            width: 0.5,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.imageBroken, size: 20, color: theme.clientStyle.colors['image'] ?? dsh.textTertiary),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text?.copyWith(color: theme.clientStyle.colors['image'] ?? theme.colorScheme.onSurface, height: 1.35),
                  ),
                  Text(
                    action == null ? message : '$message · $action',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary, height: 1.35),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (onTap != null) {
      tile = GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: tile);
    }
    return tile;
  }
}
