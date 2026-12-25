import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart' as html;

import '../../../l10n/l10n.dart';
import '../../plugins/native/native_taps.dart' show openConfirmedLink;
import '../../../state/artifact_files.dart';
import '../../../state/artifacts.dart';
import '../../../state/workspace_state.dart';
import '../../theme/app_icons.dart';
import '../artifact_preview.dart';
import '../render/markdown_image.dart';
import '../widgets/image_gallery.dart';
import 'desktop_html.dart';

class DesktopDocument extends ConsumerStatefulWidget {
  const DesktopDocument({super.key, required this.sessionId, required this.artifact, required this.svg});
  final String sessionId;
  final Artifact artifact;
  final bool svg;

  @override
  ConsumerState<DesktopDocument> createState() => _DesktopDocumentState();
}

class _DesktopDocumentState extends ConsumerState<DesktopDocument> {
  late Future<Uint8List> _document = _load();
  String? _html;

  Future<Uint8List> _load() async {
    final source = ref.read(workspaceSourceProvider(widget.sessionId));
    if (source == null) throw const ArtifactError('offline');
    final bytes = BytesBuilder(copy: false);
    const maxBytes = 32 * 1024 * 1024;
    String? version;
    while (mounted) {
      final part = await source.readWindow(widget.artifact.path, offset: bytes.length, length: 256 * 1024);
      version ??= part.version;
      if (version != part.version || (!part.eof && part.data.isEmpty)) throw const ArtifactError('changed');
      bytes.add(part.data);
      if ((part.bytes ?? bytes.length) > maxBytes) throw const ArtifactError('workspace-file/too-large');
      if (part.eof) break;
    }
    return bytes.takeBytes();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _document,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return PreviewNotice(
          icon: AppIcons.files,
          title: artifactErrorText(snapshot.error!),
          actionLabel: context.l10n.commonRetry,
          onAction: () => setState(() => _document = _load()),
        );
      }
      final data = snapshot.data;
      if (data == null) return const Center(child: CircularProgressIndicator());
      if (widget.svg) {
        return ZoomableImage(
          controls: true,
          child: SvgPicture.memory(data, errorBuilder: (_, _, _) => const Center(child: Icon(AppIcons.imageBroken))),
        );
      }
      final path = widget.artifact.path;
      final slash = path.lastIndexOf('/');
      final parent = slash < 0
          ? null
          : slash == 0
          ? '/'
          : path.substring(0, slash);
      return MarkdownImageScope(
        sessionId: widget.sessionId,
        baseDir: parent,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: SelectionArea(
            child: html.HtmlWidget(
              _html ??= desktopHtml(utf8.decode(data, allowMalformed: true)),
              factoryBuilder: DesktopHtmlFactory.new,
              onTapUrl: (url) => _open(url, parent),
            ),
          ),
        ),
      );
    },
  );

  Future<bool> _open(String url, String? parent) async {
    final uri = Uri.tryParse(url);
    if (uri != null && const {'http', 'https'}.contains(uri.scheme)) {
      await openConfirmedLink(context, uri);
      return true;
    }
    final target = resolveWorkspaceLink(url, baseDir: parent);
    if (target == null) return false;
    final artifact = Artifact(path: target, origin: ArtifactOrigin.linked, turn: 0);
    final page = ArtifactPreviewPage(
      sessionId: widget.sessionId,
      artifact: artifact,
      embedded: artifact.kind == ArtifactKind.video,
    );
    if (artifact.kind == ArtifactKind.video) {
      await showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 800),
            child: Column(
              children: [
                ListTile(
                  title: Text(baseName(target), maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: const CloseButton(),
                ),
                Expanded(child: page),
              ],
            ),
          ),
        ),
      );
    } else {
      await openPreview(context, page);
    }
    return true;
  }
}
