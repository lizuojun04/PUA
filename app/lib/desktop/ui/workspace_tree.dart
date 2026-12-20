import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/artifacts.dart';
import '../../state/workspace_state.dart';
import '../../ui/files/file_glyph.dart';
import '../../ui/files/workspace_browser.dart';
import '../../ui/session/session_artifacts.dart';
import '../../ui/theme/app_icons.dart';

class WorkspaceTree extends ConsumerStatefulWidget {
  const WorkspaceTree({
    super.key,
    required this.sessionId,
    required this.expanded,
    required this.selected,
    required this.onOpen,
  });
  final String sessionId;
  final Set<String> expanded;
  final String? selected;
  final ValueChanged<Artifact> onOpen;

  @override
  ConsumerState<WorkspaceTree> createState() => _WorkspaceTreeState();
}

class _WorkspaceTreeState extends ConsumerState<WorkspaceTree> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  Timer? _timer;
  String _query = '';

  @override
  void dispose() {
    _timer?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _search(String query) {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 160), () {
      if (_scroll.hasClients) _scroll.jumpTo(0);
      setState(() => _query = query.trim());
    });
  }

  void _clear() {
    _timer?.cancel();
    _input.clear();
    setState(() => _query = '');
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.sessionId;
    final root = ref.watch(workspaceRootProvider(id));
    final l = context.l10n;
    final expanded = widget.expanded;
    final rows = <Widget Function()>[];
    void add(String rel, String name, bool folder, int depth, {int? bytes, bool enabled = true}) {
      final path = workspaceHostPath(root, rel);
      rows.add(() {
        void tap() {
          if (!folder) {
            widget.onOpen(Artifact(path: path, origin: ArtifactOrigin.linked, turn: 0, bytes: bytes));
          } else if (_query.isNotEmpty) {
            for (var dir = rel; dir.isNotEmpty; dir = workspaceParent(dir)) {
              expanded.add(dir);
            }
            _clear();
          } else {
            setState(() {
              if (!expanded.add(rel)) expanded.remove(rel);
            });
          }
        }

        Future<void> menu() async {
          if (!folder) return showWorkspaceFileMenu(context, ref, sessionId: id, path: path, bytes: bytes);
          final open = await showWorkspaceFolderMenu(context, ref, sessionId: id, name: name, path: path);
          if (mounted && open == true && !expanded.contains(rel)) tap();
        }

        final selected = widget.selected == path;
        final color = Theme.of(context).colorScheme;
        return Tooltip(
          message: path,
          child: Material(
            color: selected ? color.primary.withValues(alpha: .14) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: enabled ? tap : null,
              onLongPress: enabled ? menu : null,
              child: Padding(
                padding: EdgeInsets.fromLTRB(4 + 12.0 * depth.clamp(0, 7), 7, 6, 7),
                child: Row(
                  children: [
                    SizedBox(
                      width: 17,
                      child: folder
                          ? Icon(expanded.contains(rel) ? AppIcons.expand : AppIcons.disclosure, size: 14)
                          : null,
                    ),
                    FileGlyph(name: name, directory: folder, size: 23),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _query.isEmpty ? name : rel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: selected ? color.primary : null),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      });
    }

    void status(String text, [VoidCallback? retry]) {
      rows.add(
        () => Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
              if (retry != null)
                IconButton(onPressed: retry, tooltip: l.commonRetry, icon: const Icon(AppIcons.refresh, size: 16)),
            ],
          ),
        ),
      );
    }

    // Flatten only expanded nodes so a long directory stays lazy.
    void visit(String rel, int depth) {
      final provider = workspaceDirProvider((id, rel));
      final dir = ref.watch(provider);
      if (!dir.loaded) {
        if (dir.error != null) {
          status(workspaceErrorText(dir.error!), () => ref.invalidate(provider));
        } else {
          rows.add(() => const LinearProgressIndicator());
        }
        return;
      }
      if (dir.entries.isEmpty) status(l.botsEmptyFolder);
      for (final e in dir.entries) {
        final child = workspaceChild(rel, e.name);
        add(child, e.name, e.isDirectory, depth, bytes: e.size, enabled: e.type != DshWorkspaceEntryType.other);
        if (e.isDirectory && expanded.contains(child)) visit(child, depth + 1);
      }
      if (dir.truncated) status(l.botsTruncatedItems(dir.entries.length));
    }

    if (_query.isEmpty) {
      rows.add(() => SessionArtifactsSection(sessionId: id));
      visit('', 0);
    } else {
      final search = workspaceSearchProvider((id, _query));
      ref
          .watch(search)
          .when(
            data: (list) {
              if (list.isEmpty) status(l.botsNoResults);
              for (final hit in list) {
                add(hit.path, hit.name, hit.isDirectory, 0);
              }
            },
            loading: () => rows.add(() => const LinearProgressIndicator()),
            error: (e, _) => status(workspaceErrorText(e), () => ref.invalidate(search)),
          );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: WorkspaceSearchField(controller: _input, onChanged: _search, onClear: _clear),
              ),
              IconButton(
                icon: const Icon(AppIcons.refresh, size: 16),
                tooltip: l.botsUsageRefresh,
                onPressed: () {
                  if (_query.isNotEmpty) {
                    ref.invalidate(workspaceSearchProvider((id, _query)));
                  } else {
                    for (final rel in ['', ...expanded]) {
                      ref.invalidate(workspaceDirProvider((id, rel)));
                    }
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              itemCount: rows.length,
              itemBuilder: (_, index) => rows[index](),
            ),
          ),
        ],
      ),
    );
  }
}
