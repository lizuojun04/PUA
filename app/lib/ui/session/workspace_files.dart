import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../desktop/ui/workspace_panel.dart';
import '../../state/artifacts.dart';
import '../chat/artifact_preview.dart';
import '../files/workspace_browser.dart';
import 'session_artifacts.dart';
import 'workspace_upload.dart';

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

class WorkspaceFilesTab extends ConsumerStatefulWidget {
  const WorkspaceFilesTab({super.key, required this.sessionId, this.agent = false});

  final bool agent;

  final String sessionId;

  @override
  ConsumerState<WorkspaceFilesTab> createState() => _WorkspaceFilesTabState();
}

class _WorkspaceFilesTabState extends ConsumerState<WorkspaceFilesTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.agent) {
      final dock = WorkspaceSlot.of(context);
      if (dock != null) return dock.view;
    }
    return WorkspaceBrowser(
      sessionId: widget.sessionId,
      header: (rel) => [
        if (rel.isEmpty) SliverToBoxAdapter(child: SessionArtifactsSection(sessionId: widget.sessionId)),
        if (!widget.agent && rel.isEmpty) SliverToBoxAdapter(child: WorkspaceUploadRow(sessionId: widget.sessionId)),
      ],
      builder: (context, slivers, refresh) => RefreshIndicator(
        onRefresh: feelRefresh(refresh),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            const SliverToBoxAdapter(child: SizedBox(height: 4)),
            ...slivers,
            const WorkspaceFillRest(),
            SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 24)),
          ],
        ),
      ),
    );
  }
}

class FilePreviewPage extends StatelessWidget {
  const FilePreviewPage({super.key, required this.sessionId, required this.path, this.bytes});

  final String sessionId;
  final String path;
  final int? bytes;

  static Route<void> route({required String sessionId, required String path, int? bytes}) => MaterialPageRoute<void>(
    builder: (_) => FilePreviewPage(sessionId: sessionId, path: path, bytes: bytes),
  );

  @override
  Widget build(BuildContext context) => ArtifactPreviewPage(
    sessionId: sessionId,
    artifact: Artifact(path: path, origin: ArtifactOrigin.linked, turn: 0, bytes: bytes),
  );
}
