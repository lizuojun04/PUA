part of '../artifact_preview.dart';

/// Pages are rasterized only as they approach the viewport.
class _PdfPages extends ConsumerStatefulWidget {
  const _PdfPages({super.key, required this.path});

  final String path;

  @override
  ConsumerState<_PdfPages> createState() => _PdfPagesState();
}

class _PdfPagesState extends ConsumerState<_PdfPages> {
  late final FilesChannel _channel = ref.read(filesChannelProvider);
  late final Future<List<({int width, int height})>> _pages = _channel.pdfInfo(widget.path);

  @override
  void dispose() {
    unawaited(_channel.pdfClose().catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    return FutureBuilder(
      future: _pages,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                snapshot.error is PlatformException && (snapshot.error as PlatformException).code == 'pdf-tools'
                    ? l10n.workspacePdfTools
                    : l10n.viewArtifactPdfFailed,
                textAlign: TextAlign.center,
                style: TextStyle(color: dsh.textTertiary),
              ),
            ),
          );
        }
        final pages = snapshot.data;
        if (pages == null) return const _Spinner();
        Widget pageList(double width, {ScrollController? controller}) {
          // Bucket raster sizes so dragging the split doesn't launch a process per frame.
          final physical = (width * MediaQuery.devicePixelRatioOf(context)).round();
          final pixels = !isDesktop
              ? physical
              : switch (physical) {
                  <= 1024 => 1024,
                  <= 1600 => 1600,
                  <= 2400 => 2400,
                  _ => 3200,
                };
          return ListView.separated(
            controller: controller,
            padding: EdgeInsets.fromLTRB(12, 4, 12, MediaQuery.paddingOf(context).bottom + 24),
            itemCount: pages.length + 1,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, i) {
              if (i == pages.length) {
                return Center(
                  child: Text(
                    l10n.viewArtifactPages(pages.length),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                  ),
                );
              }
              final page = pages[i];
              return AspectRatio(
                aspectRatio: page.width / (page.height == 0 ? 1 : page.height),
                child: _PdfPage(channel: _channel, path: widget.path, index: i, pixels: pixels),
              );
            },
          );
        }

        if (isDesktop) return _DesktopPdfViewport(pages: (width, scroll) => pageList(width, controller: scroll));
        return LayoutBuilder(
          builder: (context, box) => InteractiveViewer(maxScale: 4, child: pageList(box.maxWidth - 24)),
        );
      },
    );
  }
}

// InteractiveViewer consumes wheel signals for scaling even with a scrollable
// child. Desktop documents use independent scroll axes and explicit zoom.
class _DesktopPdfViewport extends StatefulWidget {
  const _DesktopPdfViewport({required this.pages});
  final Widget Function(double, ScrollController) pages;

  @override
  State<_DesktopPdfViewport> createState() => _DesktopPdfViewportState();
}

class _DesktopPdfViewportState extends State<_DesktopPdfViewport> {
  final _vertical = ScrollController();
  final _horizontal = ScrollController();
  int _percent = 100;

  @override
  void dispose() {
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  void _zoom(int percent) {
    if (percent == _percent) return;
    final ratio = percent / _percent;
    // Keep the point under the centre of the viewport in sight.
    double anchor(ScrollController scroll) {
      final half = scroll.position.viewportDimension / 2;
      return (scroll.offset + half) * ratio - half;
    }

    final left = anchor(_horizontal);
    final top = anchor(_vertical);
    setState(() => _percent = percent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _horizontal.jumpTo(left.clamp(0.0, _horizontal.position.maxScrollExtent));
      _vertical.jumpTo(top.clamp(0.0, _vertical.position.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final overflow = _percent > 100;
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: l.workspacePdfZoomOut,
              icon: const Icon(AppIcons.decrement, size: 18),
              onPressed: _percent > 25 ? () => _zoom(_percent - 25) : null,
            ),
            Tooltip(
              message: l.workspacePdfFit,
              child: TextButton(onPressed: () => _zoom(100), child: Text('$_percent%')),
            ),
            IconButton(
              tooltip: l.workspacePdfZoomIn,
              icon: const Icon(AppIcons.increment, size: 18),
              onPressed: _percent < 400 ? () => _zoom(_percent + 25) : null,
            ),
          ],
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              if (box.maxWidth <= 24) return const SizedBox.shrink();
              final pageWidth = (box.maxWidth - 24) * _percent / 100;
              return ScrollConfiguration(
                behavior: const MaterialScrollBehavior().copyWith(scrollbars: false),
                child: Scrollbar(
                  controller: _vertical,
                  interactive: true,
                  notificationPredicate: (n) => n.depth == 1 && n.metrics.axis == Axis.vertical,
                  child: Scrollbar(
                    controller: _horizontal,
                    interactive: true,
                    thickness: 9,
                    thumbVisibility: overflow,
                    trackVisibility: overflow,
                    scrollbarOrientation: ScrollbarOrientation.bottom,
                    child: Padding(
                      padding: EdgeInsets.only(bottom: overflow ? 14 : 0),
                      child: SingleChildScrollView(
                        controller: _horizontal,
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: overflow ? pageWidth + 24 : box.maxWidth,
                          child: Center(
                            child: SizedBox(width: pageWidth + 24, child: widget.pages(pageWidth, _vertical)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _PdfPage extends StatefulWidget {
  const _PdfPage({required this.channel, required this.path, required this.index, required this.pixels});

  final FilesChannel channel;
  final String path;
  final int index;
  final int pixels;

  @override
  State<_PdfPage> createState() => _PdfPageState();
}

class _PdfPageState extends State<_PdfPage> {
  late Future<Uint8List> _png = _render();

  Future<Uint8List> _render() => widget.channel.pdfPage(widget.path, widget.index, widget.pixels);

  @override
  void didUpdateWidget(_PdfPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pixels != oldWidget.pixels) _png = _render();
  }

  MemoryImage? _image;

  void _evict() {
    // Each rasterization produces new bytes and a different cache key.
    if (_image case final image?) PaintingBinding.instance.imageCache.evict(image, includeLive: false);
  }

  @override
  void dispose() {
    _evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = l10n.viewArtifactPage(widget.index + 1);
    Widget notice({bool failed = false}) => Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!failed) const LinearProgressIndicator(),
            const SizedBox(height: 12),
            Text(failed ? l10n.viewArtifactPdfFailed : label),
          ],
        ),
      ),
    );
    return FutureBuilder<Uint8List>(
      future: _png,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null || bytes.isEmpty) {
          return notice(failed: snapshot.connectionState == ConnectionState.done);
        }
        if (_image?.bytes != bytes) {
          _evict();
          _image = MemoryImage(bytes);
        }
        return Image(
          image: _image!,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          semanticLabel: label,
          errorBuilder: (_, _, _) => notice(failed: true),
          frameBuilder: (context, child, frame, _) {
            if (frame == null && isDesktop) return notice();
            return DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 6, offset: const Offset(0, 1)),
                ],
              ),
              child: child,
            );
          },
        );
      },
    );
  }
}
