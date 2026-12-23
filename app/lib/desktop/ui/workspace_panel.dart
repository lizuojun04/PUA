import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/adaptive_layout_state.dart';
import '../../state/agent_backend_state.dart';
import '../../state/artifacts.dart';
import '../../state/composer_quote.dart';
import '../../state/hosts_state.dart';
import '../../state/session_hub.dart';
import '../../state/workspace_state.dart';
import '../../ui/chat/artifact_preview.dart';
import '../../ui/chat/widgets/artifact_card.dart';
import '../../ui/files/file_glyph.dart';
import '../../ui/session/agent_conversation_panel.dart';
import '../../ui/theme/app_icons.dart';
import '../../ui/theme/theme.dart';
import 'workspace_tree.dart';

class WorkspaceSlot extends InheritedWidget {
  const WorkspaceSlot({super.key, required this.view, required super.child});
  final Widget view;
  static WorkspaceSlot? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<WorkspaceSlot>();
  @override
  bool updateShouldNotify(WorkspaceSlot oldWidget) => view != oldWidget.view;
}

class DesktopWorkspaceHost extends ConsumerStatefulWidget {
  const DesktopWorkspaceHost({super.key, required this.child, required this.available});
  final Widget child;
  final bool available;

  @override
  ConsumerState<DesktopWorkspaceHost> createState() => _DesktopWorkspaceHostState();
}

class _DesktopWorkspaceHostState extends ConsumerState<DesktopWorkspaceHost> {
  GlobalKey _panel = GlobalKey();
  final _tabs = <String, Artifact>{};
  String? _active;
  String? _previewTab;
  bool _full = false;
  bool? _tree;
  bool _fullTree = false;
  double _width = 240;
  final _expanded = <String>{};
  final _previewFocus = FocusNode(debugLabel: 'Workspace preview');

  @override
  void dispose() {
    _previewFocus.dispose();
    super.dispose();
  }

  void _focusPreview() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _active != null) _previewFocus.requestFocus();
    });
  }

  void _open(String session, Artifact file, {bool browse = false}) {
    final root = ref.read(workspaceRootProvider(session));
    final path = file.path.startsWith('/') ? file.path : workspaceHostPath(root, file.path);
    setState(() {
      if (browse && _previewTab != null) _tabs.remove(_previewTab);
      _previewTab = browse && !_tabs.containsKey(path) ? path : null;
      _tabs[path] = file;
      _active = path;
      if (!widget.available) _full = true;
      if (!_full && _tree == true) {
        _tree = null;
      }
      if (root != null && path.startsWith('$root/')) {
        var parent = workspaceParent(path.substring(root.length + 1));
        while (parent.isNotEmpty) {
          _expanded.add(parent);
          parent = workspaceParent(parent);
        }
      }
    });
    _focusPreview();
    ref.read(agentPaneProvider.notifier).select(AgentConversationPanel.workspace);
    ref.read(layoutPrefsProvider.notifier).setPanelOpen(true);
  }

  void _close(String path) {
    setState(() {
      _tabs.remove(path);
      if (path == _active) _active = _tabs.keys.lastOrNull;
      if (_active == null) {
        _tree = null;
        if (!widget.available) _full = false;
      }
    });
  }

  void _quote(String path) {
    final view = ref.read(agentChatProvider);
    final key = agentDraftKey(ref.read(activeHostProvider), view.backendId, view.conversationKey);
    ref.read(composerQuoteProvider.notifier).set(key, path);
    if (_full) setState(() => _full = false);
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(agentSessionIdProvider);
    ref.listen(agentSessionIdProvider, (_, _) {
      _panel = GlobalKey();
      _tabs.clear();
      _previewTab = null;
      _expanded.clear();
      _active = null;
      _full = false;
      _fullTree = false;
      _tree = null;
    });
    final view = session == null
        ? const SizedBox.shrink()
        : KeyedSubtree(
            key: _panel,
            child: LayoutBuilder(builder: (context, box) => _layout(context, session, box.maxWidth)),
          );
    return PreviewHost(
      show: (page) {
        if (session != null && page is ArtifactPreviewPage && page.sessionId == session) {
          _open(session, page.gallery?[page.initial] ?? page.artifact);
        } else {
          unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)));
        }
      },
      child: WorkspaceSlot(
        view: _full ? const SizedBox.shrink() : view,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: _full,
              child: ExcludeFocus(excluding: _full, child: widget.child),
            ),
            if (_full)
              CallbackShortcuts(
                bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => setState(() => _full = false)},
                child: Focus(
                  autofocus: true,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: AppSpace.chatGutter(AppSpace.gutter)),
                    child: view,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _layout(BuildContext context, String session, double width) {
    final l = context.l10n;
    final current = _active;
    final split = width >= 600;
    final showTree = current == null || (_full ? _fullTree : (_tree ?? split));
    final showPreview = current != null && (split || !showTree);
    final treeWidth = _width.clamp(176.0, math.max(176.0, width - 389)).toDouble();
    final scheme = Theme.of(context).colorScheme;
    Widget action(IconData icon, String label, VoidCallback tap) =>
        IconButton(icon: Icon(icon, size: 18), tooltip: label, onPressed: tap, visualDensity: VisualDensity.compact);
    return Column(
      children: [
        Row(
          children: [
            if (current != null)
              action(
                AppIcons.sidebar,
                showTree ? l.workspaceHideTree : l.workspaceShowTree,
                () => setState(() {
                  if (_full) {
                    _fullTree = !showTree;
                  } else {
                    _tree = !showTree;
                  }
                }),
              ),
            Expanded(
              child: current == null
                  ? Padding(padding: const EdgeInsets.only(left: 16), child: Text(l.botsWorkspace))
                  : SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final entry in _tabs.entries)
                            _FileTab(
                              key: ValueKey(entry.key),
                              file: entry.value,
                              selected: entry.key == current,
                              onSelect: () => setState(() {
                                _focusPreview();
                                _previewTab = null;
                                _active = entry.key;
                                if (!split) {
                                  if (_full) {
                                    _fullTree = false;
                                  } else {
                                    _tree = false;
                                  }
                                }
                              }),
                              onClose: () => _close(entry.key),
                            ),
                        ],
                      ),
                    ),
            ),
            if (current != null) ...[
              action(AppIcons.quote, l.workspaceQuote, () => _quote(current)),
              action(
                AppIcons.openExternal,
                l.commonOpenWith,
                () => unawaited(
                  runArtifactAction(
                    context,
                    ref,
                    sessionId: session,
                    artifact: _tabs[current]!,
                    action: ArtifactAction.open,
                  ),
                ),
              ),
            ],
            action(
              _full ? AppIcons.back : AppIcons.fullscreen,
              _full ? l.workspaceRestore : l.workspaceExpand,
              () => setState(() {
                _full = !_full;
                if (current != null) _focusPreview();
              }),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Expanded(
          child: Row(
            children: [
              Offstage(
                offstage: !showTree,
                child: SizedBox(
                  width: showPreview && split ? treeWidth : width,
                  child: WorkspaceTree(
                    sessionId: session,
                    expanded: _expanded,
                    selected: current,
                    onOpen: (file) {
                      if (_full) _fullTree = split;
                      _open(session, file);
                    },
                  ),
                ),
              ),
              if (showTree && showPreview)
                MouseRegion(
                  cursor: SystemMouseCursors.resizeColumn,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragUpdate: (e) =>
                        setState(() => _width = (treeWidth + e.delta.dx).clamp(176, width - 389)),
                    child: VerticalDivider(width: 9, thickness: 1, color: scheme.outlineVariant),
                  ),
                ),
              if (current != null)
                Expanded(
                  child: Offstage(
                    offstage: !showPreview,
                    child: _PreviewKeys(
                      session: session,
                      path: current,
                      focus: _previewFocus,
                      onOpen: (file) => _open(session, file, browse: true),
                      child: IndexedStack(
                        index: _tabs.keys.toList().indexOf(current),
                        sizing: StackFit.expand,
                        children: [
                          for (final entry in _tabs.entries)
                            if ((entry.value.kind == ArtifactKind.video || entry.value.kind == ArtifactKind.audio) &&
                                (!showPreview || entry.key != current))
                              const SizedBox.shrink()
                            else
                              TickerMode(
                                key: ValueKey(entry.key),
                                enabled: showPreview && entry.key == current,
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: !_full && entry.value.kind == ArtifactKind.markdown
                                        ? AppSpace.chatGutter(AppSpace.gutter)
                                        : 0,
                                  ),
                                  child: ArtifactPreviewPage(sessionId: session, artifact: entry.value, embedded: true),
                                ),
                              ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PreviewKeys extends ConsumerWidget {
  const _PreviewKeys({
    required this.session,
    required this.path,
    required this.focus,
    required this.onOpen,
    required this.child,
  });

  final String session;
  final String path;
  final FocusNode focus;
  final ValueChanged<Artifact> onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final root = ref.watch(workspaceRootProvider(session));
    final base = root == null
        ? ''
        : root == '/'
        ? '/'
        : '$root/';
    final relative = path.startsWith(base) ? path.substring(base.length) : path;
    final dir = workspaceParent(relative);
    final entries = relative.startsWith('/') ? null : ref.watch(workspaceDirProvider((session, dir))).entries;
    return Focus(
      focusNode: focus,
      onKeyEvent: (_, event) {
        final key = event.logicalKey;
        final keyboard = HardwareKeyboard.instance;
        if (entries == null ||
            event is KeyUpEvent ||
            (key != LogicalKeyboardKey.arrowLeft && key != LogicalKeyboardKey.arrowRight) ||
            keyboard.isControlPressed ||
            keyboard.isAltPressed ||
            keyboard.isMetaPressed ||
            keyboard.isShiftPressed ||
            FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
          return KeyEventResult.ignored;
        }
        final files = entries.where((entry) => entry.isFile).toList();
        final index = files.indexWhere((entry) => workspaceChild(dir, entry.name) == relative);
        final next = index + (key == LogicalKeyboardKey.arrowRight ? 1 : -1);
        if (index >= 0 && next >= 0 && next < files.length) {
          final file = files[next];
          onOpen(
            Artifact(
              path: workspaceHostPath(root, workspaceChild(dir, file.name)),
              origin: ArtifactOrigin.linked,
              turn: 0,
              bytes: file.size,
            ),
          );
        }
        return KeyEventResult.handled;
      },
      child: Listener(behavior: HitTestBehavior.translucent, onPointerDown: (_) => focus.requestFocus(), child: child),
    );
  }
}

class _FileTab extends StatefulWidget {
  const _FileTab({
    super.key,
    required this.file,
    required this.selected,
    required this.onSelect,
    required this.onClose,
  });
  final Artifact file;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onClose;

  @override
  State<_FileTab> createState() => _FileTabState();
}

class _FileTabState extends State<_FileTab> {
  @override
  void initState() {
    super.initState();
    if (widget.selected) _reveal();
  }

  @override
  void didUpdateWidget(_FileTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected && !oldWidget.selected) _reveal();
  }

  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) Scrollable.ensureVisible(context, alignment: .5);
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.file.path,
      child: Material(
        color: widget.selected ? scheme.primary.withValues(alpha: .14) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: widget.onSelect,
          borderRadius: BorderRadius.circular(12),
          child: Row(
            children: [
              const SizedBox(width: 8),
              FileGlyph(name: widget.file.name, size: 20),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 148),
                child: Text(widget.file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              IconButton(
                tooltip: context.l10n.commonClose,
                onPressed: widget.onClose,
                icon: const Icon(AppIcons.close, size: 14),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
