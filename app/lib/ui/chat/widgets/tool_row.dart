// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/expand_reveal.dart';
import '../../common/fluid_bits.dart';
import '../../common/smooth_size.dart';
import '../../common/text_shimmer.dart';
import '../../common/tool_glyph.dart';
import '../../fx/orbs/thinking_orb.dart';
import '../../plugins/view/plugin_view.dart' show DshUiParsed, PluginToolCard;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../render/code_block.dart';
import '../render/diff_view.dart';
import '../render/long_text.dart';
import '../media/media_card.dart';
import '../tool_view.dart';
import '../turn_summary.dart';
import 'approval_card.dart';
import 'change_card.dart' show DiffCounts;
import 'question_reply_card.dart';
import 'stream_motion.dart';
import 'stream_row.dart';
import 'tool_images.dart';

const _kDetailMaxHeight = 280.0;

typedef SubagentOpener = bool Function(String id);

final _startedSubagent = RegExp(r'started subagent ([\w:.-]+)');

String? subagentIdOf(ToolChatItem item, [ToolView? view]) {
  switch (item.name) {
    case 'subagent' || 'subagent_fork':
      if (item.meta case {'subagentId': final String id} when id.isNotEmpty) {
        return id;
      }
      return _startedSubagent.firstMatch(item.resultText)?.group(1);
    case 'send_message' || 'interrupt_agent':
      final id = ToolView.of(item, view).arg('agent_id');
      return id == null || id.isEmpty ? null : id;
    default:
      return null;
  }
}

class ToolRow extends StatefulWidget {
  const ToolRow({
    super.key,
    required this.item,
    required this.onRespond,
    this.onAllowAll,
    this.onAllowAlways,
    this.onAllowForSession,
    this.autoAnswered = const {},
    this.onOpenSubagent,
    this.loadDetail,
    this.card = ToolCardPlacement.inline,
  });

  final ToolChatItem item;
  final ApprovalResponder onRespond;

  final ToolCardPlacement card;

  final ApprovalAllowAll? onAllowAll;

  final ApprovalAllowAll? onAllowAlways;

  final ApprovalAllowForSession? onAllowForSession;

  final Set<String> autoAnswered;

  final SubagentOpener? onOpenSubagent;
  final Future<ToolChatItem> Function(String, String)? loadDetail;

  @override
  State<ToolRow> createState() => _ToolRowState();
}

class _ToolRowState extends State<ToolRow> {
  ToolView? _view;
  _ToolHeader? _header;
  VoidCallback? _onHeaderTap;

  bool? _toggled;
  ToolChatItem? _detail;
  bool _loading = false;
  Object? _loadError;

  Future<void> _load(String instance) async {
    final item = widget.item;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final detail = await widget.loadDetail!(instance, item.callId);
      if (mounted && widget.item == item) setState(() => _detail = detail);
    } catch (e) {
      if (mounted && widget.item == item) setState(() => _loadError = e);
    } finally {
      if (mounted && widget.item == item) setState(() => _loading = false);
    }
  }

  @override
  void didUpdateWidget(ToolRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.item != oldWidget.item) {
      _detail = null;
      _loadError = null;
      _loading = false;
    }
  }

  ToolView get view => _view = ToolView.of(_detail ?? widget.item, _view);

  bool _expandedFor(ToolView v) =>
      _toggled ?? (widget.card == ToolCardPlacement.inline && (v.pluginView is DshUiParsed || v.media != null));

  void _tapHeader() => _onHeaderTap?.call();

  @override
  Widget build(BuildContext context) {
    final v = view;
    if (widget.card == ToolCardPlacement.cardOnly) {
      if (v.questionReplies.isNotEmpty) return QuestionReplyCard(replies: v.questionReplies);
      if (v.media case final media?) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: MediaCard(meta: media),
        );
      }
      return switch (v.pluginView) {
        final DshUiParsed parse => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: PluginToolCard(parse: parse, fallback: const SizedBox.shrink(), details: false),
        ),
        _ => const SizedBox.shrink(),
      };
    }
    final expanded = _expandedFor(v);
    final request = widget.item.pendingApproval;
    final auto = request != null && widget.autoAnswered.contains(request.eventId);
    final pending = auto ? null : request;
    final opener = widget.onOpenSubagent;
    final child = opener == null ? null : subagentIdOf(widget.item, v);
    _onHeaderTap = () {
      if (child != null && opener!(child)) return;
      setState(() => _toggled = !expanded);
      if (widget.item.meta case {'detailRef': final String instance}
          when !expanded && widget.loadDetail != null && _detail == null && !_loading) {
        unawaited(_load(instance));
      }
    };
    final l10n = context.l10n;
    final blocked = v.sandboxBlocked;
    final title = expanded && widget.card == ToolCardPlacement.inline && v.pluginView is DshUiParsed
        ? null
        : v.pluginTitle;
    final kind = _trailKind(v, auto);
    final phone = v.phoneResult;
    final heading = (
      name: v.name,
      verb: v.verb,
      summary: blocked ? l10n.chatToolNeedsApproval : title ?? v.summary,
      code: v.summaryIsCode && !blocked && title == null,
      blocked: blocked,
      expanded: expanded,
      opens: child != null,
      trail: (
        kind: kind,
        status: v.item.status,
        orb: kind == 'spinner' && !AppMotion.fluid(context) ? _orbFor(toolKindOf(v.item)) : null,
        phone: phone == null ? null : (word: phone.word, fault: phone.isFault),
        counts: kind == ToolStatus.succeeded.name ? v.diffCounts : null,
      ),
    );
    if (_header?.heading != heading) _header = _ToolHeader(heading: heading, onTap: _tapHeader);
    final inlineImages = widget.card == ToolCardPlacement.inline && v.hasInlineImagePreview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _header!,
        ExpandReveal(
          open: expanded,
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: switch (v.pluginView) {
              _ when _loading => const LinearProgressIndicator(),
              _ when _loadError != null => Text('$_loadError'),
              _ when v.media != null && widget.card == ToolCardPlacement.inline => MediaCard(meta: v.media!),
              final parse? when widget.card == ToolCardPlacement.inline => PluginToolCard(
                parse: parse,
                fallback: ToolDetail(view: v, showImages: !inlineImages),
              ),
              _ => ToolDetail(view: v, showImages: !inlineImages),
            },
          ),
        ),
        if (inlineImages)
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: ToolImages(view: v, inline: true),
          ),
        if (widget.card == ToolCardPlacement.inline && v.questionReplies.isNotEmpty)
          QuestionReplyCard(replies: v.questionReplies),
        if (pending != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: StreamFadeIn(
              key: ValueKey(pending.eventId),
              child: ApprovalCard(
                request: pending,
                view: v,
                onRespond: widget.onRespond,
                onAllowAll: widget.onAllowAll,
                onAllowAlways: pending.offersAllowAlways ? widget.onAllowAlways : null,
                onAllowForSession: widget.onAllowForSession,
              ),
            ),
          ),
      ],
    );
  }
}

typedef _TrailData = ({
  String kind,
  ToolStatus status,
  OrbState? orb,
  ({String word, bool fault})? phone,
  ({int added, int removed})? counts,
});

typedef _Heading = ({
  String name,
  String verb,
  String summary,
  bool code,
  bool blocked,
  bool expanded,
  bool opens,
  _TrailData trail,
});

class _ToolHeader extends StatelessWidget {
  const _ToolHeader({required this.heading, required this.onTap});
  final _Heading heading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final (:name, :verb, :summary, :code, :blocked, :expanded, :opens, :trail) = heading;
    final failed = trail.status == ToolStatus.failed && !blocked && (trail.phone?.fault ?? true);
    final summaryColor = failed ? dsh.danger : dsh.textTertiary;
    final summaryStyle = code
        ? AppType.mono(size: 12.5, color: summaryColor, height: 1.3)
        : StreamRow.detail(context)?.copyWith(color: summaryColor);

    return Semantics(
      button: true,
      expanded: opens ? null : expanded,
      label: '$verb $summary',
      child: StreamRowFrame(
        onTap: onTap,
        child: Row(
          children: [
            if (blocked) const _LockGlyph() else ToolGlyph(name: name, size: StreamRow.lead),
            const SizedBox(width: StreamRow.gap),
            TextShimmer(verb, style: StreamRow.label(context), active: trail.kind == 'spinner', exclusive: true),
            if (summary.isNotEmpty) ...[
              const StreamDot(),
              Expanded(
                child: Text(
                  summary,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: summaryStyle,
                ),
              ),
            ] else
              const Spacer(),
            const SizedBox(width: 8),
            SmoothSize(
              duration: AppMotion.of(context, AppMotion.quick),
              alignment: Alignment.centerRight,
              child: AppMotion.fluid(context)
                  ? _FluidTrail(trail: trail)
                  : AnimatedSwitcher(
                      duration: AppMotion.of(context, AppMotion.quick),
                      layoutBuilder: (current, previous) =>
                          Stack(alignment: Alignment.centerRight, children: [...previous, ?current]),
                      child: _StatusTrail(key: ValueKey(trail.kind), trail: trail),
                    ),
            ),
            if (opens) ...[const SizedBox(width: 4), Icon(AppIcons.disclosure, size: 16, color: dsh.textTertiary)],
          ],
        ),
      ),
    );
  }
}

class _LockGlyph extends StatelessWidget {
  const _LockGlyph();

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = DshColors.of(context).tool(ToolTone.neutral);
    const size = StreamRow.lead;
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: ShapeDecoration(color: bg, shape: Squircle.border(size * 0.32)),
        child: Icon(AppIcons.lock, size: size * 0.6, color: fg),
      ),
    );
  }
}

class _FluidTrail extends StatefulWidget {
  const _FluidTrail({required this.trail});

  final _TrailData trail;

  @override
  State<_FluidTrail> createState() => _FluidTrailState();
}

class _FluidTrailState extends State<_FluidTrail> {
  static const _checkFor = Duration(milliseconds: 900);

  Timer? _hold;
  bool _justDone = false;

  @override
  void didUpdateWidget(_FluidTrail old) {
    super.didUpdateWidget(old);
    final before = old.trail.kind;
    final now = widget.trail.kind;
    if (before == 'spinner' && now == 'empty' && widget.trail.status == ToolStatus.succeeded) {
      _justDone = true;
      _hold?.cancel();
      _hold = Timer(_checkFor, () {
        if (mounted) setState(() => _justDone = false);
      });
    } else if (now != 'empty') {
      _hold?.cancel();
      _justDone = false;
    }
  }

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final kind = widget.trail.kind;
    final Widget child = switch (kind) {
      'spinner' => QuietArc(key: const ValueKey('spinner'), color: dsh.textTertiary),
      'empty' when _justDone => DrawnCheck(key: const ValueKey('done'), size: 14, color: dsh.textTertiary),
      _ => _StatusTrail(key: ValueKey(kind), trail: widget.trail),
    };
    return AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.standard),
      switchInCurve: AppMotion.std,
      switchOutCurve: AppMotion.std,
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerRight, children: [...previous, ?current]),
      child: child,
    );
  }
}

String _trailKind(ToolView view, bool autoAllowing) => switch (view.item.status) {
  _ when view.phoneResult != null => 'phone',
  ToolStatus.streaming || ToolStatus.running => 'spinner',
  ToolStatus.awaitingApproval when autoAllowing => 'spinner',
  ToolStatus.failed when view.sandboxBlocked => 'empty',
  ToolStatus.succeeded when view.diffCounts == null => 'empty',
  final status => status.name,
};

OrbState _orbFor(ToolKind kind) => switch (kind) {
  ToolKind.command => OrbState.solving,
  ToolKind.edit => OrbState.composing,
  ToolKind.read || ToolKind.search || ToolKind.web => OrbState.searching,
  ToolKind.agent => OrbState.working,
  ToolKind.todo => OrbState.weaving,
  ToolKind.other => OrbState.connecting,
};

class _StatusTrail extends StatelessWidget {
  const _StatusTrail({super.key, required this.trail});
  final _TrailData trail;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final label = theme.textTheme.labelSmall?.copyWith(fontSize: 12);

    if (trail.phone case final phone?) {
      return Text(phone.word, style: label?.copyWith(color: phone.fault ? dsh.danger : dsh.textTertiary));
    }
    switch (trail.status) {
      case ToolStatus.streaming || ToolStatus.running:
      case ToolStatus.awaitingApproval when trail.kind == 'spinner':
        return ThinkingOrb(state: trail.orb!, size: OrbSize.px20, displaySize: 18);
      case ToolStatus.awaitingApproval:
        return Text(l10n.commonWaitingApproval, style: label?.copyWith(color: dsh.warning));
      case ToolStatus.failed:
        if (trail.kind == 'empty') return const SizedBox.shrink();
        return Icon(AppIcons.failed, size: 16, color: dsh.danger);
      case ToolStatus.denied:
        return Text(l10n.commonDeclined, style: label?.copyWith(color: dsh.warning));
      case ToolStatus.cancelled:
        return Text(l10n.commonCancelled, style: label?.copyWith(color: dsh.textTertiary));
      case ToolStatus.succeeded:
        final counts = trail.counts;
        if (counts == null) return const SizedBox.shrink();
        return DiffCounts(added: counts.added, removed: counts.removed);
    }
  }
}

class ToolDetail extends StatelessWidget {
  const ToolDetail({super.key, required this.view, this.showImages = true});

  final ToolView view;
  final bool showImages;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final hasWallpaper = DshSurfaces.maybeOf(context)?.hasWallpaper ?? false;
    final wellBg = hasWallpaper ? dsh.codeWellBg.withValues(alpha: 0.72) : dsh.codeWellBg;
    final wellBorder = hasWallpaper ? dsh.codeWellBorder.withValues(alpha: 0.55) : dsh.codeWellBorder;
    final item = view.item;
    final monoStyle = AppType.monoSmall(color: dsh.codeWellFg);

    final sections = <Widget>[];
    void append(Widget body) {
      if (sections.isNotEmpty) {
        sections.add(Divider(height: 1, thickness: 0.5, color: wellBorder));
      }
      sections.add(body);
    }

    Widget heading(String title, [Widget? toggle]) => Padding(
      padding: EdgeInsets.fromLTRB(12, toggle == null ? 8 : 0, 12, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: AppType.eyebrow(color: dsh.textTertiary).copyWith(fontSize: 11, letterSpacing: 0.4),
            ),
          ),
          ?toggle,
        ],
      ),
    );

    void section(String title, Widget body) {
      append(heading(title));
      sections.add(body);
    }

    Widget Function(Widget, Widget) source(String title) =>
        (body, toggle) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [heading(title, toggle), body],
        );

    Widget textWell(String title, String text, {bool ansi = false, TextStyle? style, InlineSpan? prompt}) =>
        LongTextWell(
          title: title,
          text: text,
          style: style ?? monoStyle,
          maxHeight: _kDetailMaxHeight,
          ansi: ansi,
          prompt: prompt,
        );

    if (view.command case final command?) {
      section(
        l10n.chatCommand,
        textWell(
          l10n.chatCommand,
          command,
          prompt: TextSpan(
            text: r'$ ',
            style: monoStyle.copyWith(color: dsh.lineNumberFg),
          ),
        ),
      );
    } else if (view.isFileTool && view.path != null) {
      final window = view.readWindow;
      final last = window == null ? 0 : window.firstLine + '\n'.allMatches(window.code).length;
      final lines = window == null ? '' : l10n.chatToolLineRange(window.firstLine, last);
      section(
        l10n.chatFile,
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: SelectableText.rich(
            TextSpan(
              style: monoStyle,
              children: [
                TextSpan(text: displayPath(view.path!)),
                TextSpan(
                  text: lines,
                  style: TextStyle(color: dsh.textTertiary),
                ),
              ],
            ),
          ),
        ),
      );
    } else if (item.arguments.trim().isNotEmpty && item.arguments.trim() != '{}') {
      section(l10n.chatParameters, textWell(l10n.chatParameters, view.prettyArguments));
    }

    var imagesShown = false;
    final resultTitle = view.isTerminal ? l10n.chatOutput : l10n.chatResult;
    if (view.sandboxBlocked) {
    } else if (view.phoneResult case final phone?) {
      section(
        resultTitle,
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Text(
            phone.sentence,
            style: theme.textTheme.bodySmall?.copyWith(color: phone.isFault ? dsh.danger : dsh.textTertiary),
          ),
        ),
      );
    } else if (view.failureText case final failure?) {
      section(
        l10n.chatError,
        textWell(l10n.chatError, failure, ansi: true, style: monoStyle.copyWith(color: dsh.danger)),
      );
    } else if (item.status == ToolStatus.succeeded) {
      if (view.diff case final lines? when lines.isNotEmpty) {
        append(DiffView(lines: lines, maxHeight: _kDetailMaxHeight, sectionBuilder: source(l10n.chatChanges)));
      } else if (view.readWindow case final window?) {
        append(
          CodeBlock(
            sectionBuilder: source(resultTitle),
            code: window.code,
            language: window.language,
            showLineNumbers: true,
            firstLineNumber: window.firstLine,
            maxHeight: _kDetailMaxHeight,
            dense: true,
          ),
        );
      } else if (view.writtenContent case final content? when content.isNotEmpty) {
        final p = view.path;
        append(
          CodeBlock(
            sectionBuilder: source(l10n.chatContent),
            code: content,
            language: p == null ? null : languageForPath(p),
            maxHeight: _kDetailMaxHeight,
            dense: true,
          ),
        );
      } else {
        final text = view.shownResultText.trimRight();
        final images = showImages && view.hasImages
            ? Padding(
                padding: EdgeInsets.fromLTRB(12, text.isEmpty ? 4 : 0, 12, 12),
                child: ToolImages(view: view),
              )
            : null;
        imagesShown = images != null || !showImages;
        if (text.isNotEmpty || images != null || !view.hasImages) {
          section(
            resultTitle,
            text.isEmpty
                ? images ??
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                        child: Text(
                          l10n.chatNoOutput,
                          style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                        ),
                      )
                : images == null
                ? textWell(resultTitle, text, ansi: true)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [textWell(resultTitle, text, ansi: true), images],
                  ),
          );
        }
      }
    } else if (item.status == ToolStatus.denied) {
      section(
        resultTitle,
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Text(l10n.chatToolDeclined, style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary)),
        ),
      );
    }

    if (view.searchIncomplete) {
      sections.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: dsh.warningContainer.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(AppIcons.warning, size: 14, color: dsh.warning),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      l10n.chatSearchIncomplete,
                      style: theme.textTheme.bodySmall?.copyWith(color: dsh.warning, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (view.hasImages && !imagesShown) {
      sections.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: ToolImages(view: view),
        ),
      );
    }

    if (sections.isEmpty) {
      section(
        l10n.commonStatus,
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Text(
            view.isActive ? l10n.chatToolRunning : l10n.chatNoDetails,
            style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: wellBg,
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusMd,
          side: BorderSide(color: wellBorder, width: 0.5),
        ),
      ),
      child: Squircle.clip(
        radius: AppShape.md,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: sections,
        ),
      ),
    );
  }
}

class ToolGroup extends StatefulWidget {
  const ToolGroup({
    super.key,
    required this.tools,
    required this.onRespond,
    this.onAllowAll,
    this.onAllowAlways,
    this.onAllowForSession,
    this.autoAnswered = const {},
    this.onOpenSubagent,
    this.loadDetail,
    this.live = false,
  });

  final List<ToolChatItem> tools;
  final bool live;
  final ApprovalResponder onRespond;
  final ApprovalAllowAll? onAllowAll;
  final ApprovalAllowAll? onAllowAlways;
  final ApprovalAllowForSession? onAllowForSession;
  final Set<String> autoAnswered;
  final SubagentOpener? onOpenSubagent;
  final Future<ToolChatItem> Function(String, String)? loadDetail;

  @override
  State<ToolGroup> createState() => _ToolGroupState();
}

class _ToolGroupState extends State<ToolGroup> {
  bool _expanded = false;

  late List<String> _liveKeys = [
    for (final tool in widget.tools)
      if (_active(tool)) tool.key,
  ];

  @override
  void initState() {
    super.initState();
    if (_liveKeys.isEmpty && widget.live) _liveKeys = [widget.tools.last.key];
  }

  @override
  void didUpdateWidget(ToolGroup oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = {for (final tool in oldWidget.tools) tool.key};
    final added = widget.tools.where((tool) => !previous.contains(tool.key));
    if (added.isNotEmpty) {
      _liveKeys = [
        for (final tool in widget.tools)
          if (!previous.contains(tool.key) || _active(tool)) tool.key,
      ];
    }
  }

  static bool _active(ToolChatItem t) => switch (t.status) {
    ToolStatus.streaming || ToolStatus.running || ToolStatus.awaitingApproval => true,
    _ => t.pendingApproval != null,
  };

  ToolRow _row(ToolChatItem tool) => ToolRow(
    key: ValueKey(tool.key),
    item: tool,
    onRespond: widget.onRespond,
    onAllowAll: widget.onAllowAll,
    onAllowAlways: tool.pendingApproval?.offersAllowAlways == true ? widget.onAllowAlways : null,
    onAllowForSession: widget.onAllowForSession,
    autoAnswered: widget.autoAnswered,
    onOpenSubagent: widget.onOpenSubagent,
    loadDetail: widget.loadDetail,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final tools = widget.tools;
    final active = tools.where(_active).toList();
    final shown = tools.where((tool) => _liveKeys.contains(tool.key) || _active(tool)).toList();
    final summary = summarizeTools(tools);
    final failed = summary.failed;
    final stripImages = _expanded ? const <ToolImageRef>[] : collectToolImageRefs(tools);

    void toggle() {
      Feel.tick();
      setState(() => _expanded = !_expanded);
    }

    final header = StreamRowFrame(
      onTap: toggle,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              expanded: _expanded,
              label: failed > 0 ? l10n.chatToolFailures(summary.label, failed) : summary.label,
              excludeSemantics: true,
              onTap: toggle,
              child: Row(
                children: [
                  ToolGlyph(name: _leadingTool(tools), size: StreamRow.lead),
                  const SizedBox(width: StreamRow.gap),
                  Expanded(
                    child: Text(
                      summary.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: StreamRow.label(context),
                    ),
                  ),
                  if (failed > 0) ...[
                    const SizedBox(width: 8),
                    Icon(AppIcons.failed, size: 14, color: dsh.danger),
                    Text('$failed', style: AppType.tabular(AppType.monoLabel(color: dsh.danger))),
                  ],
                ],
              ),
            ),
          ),
          if (stripImages.isNotEmpty) ...[const SizedBox(width: 8), ToolImageStrip(images: stripImages)],
          const SizedBox(width: 4),
          ExcludeSemantics(child: StreamChevron(open: _expanded)),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        header,
        ExpandReveal(
          open: _expanded,
          child: StreamThread(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [for (final tool in tools) _row(tool)],
            ),
          ),
        ),
        ExpandReveal(
          open: !_expanded && (active.isNotEmpty || (widget.live && shown.isNotEmpty)),
          child: SmoothSize(
            duration: AppMotion.of(context, AppMotion.collapse),
            curve: AppMotion.collapseCurve,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.quick),
              layoutBuilder: (current, previous) =>
                  Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
              child: Column(
                key: ValueKey(_liveKeys.join('|')),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [for (final tool in shown) _row(tool)],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

String _leadingTool(List<ToolChatItem> tools) {
  const order = [
    ToolKind.command,
    ToolKind.edit,
    ToolKind.read,
    ToolKind.search,
    ToolKind.web,
    ToolKind.agent,
    ToolKind.todo,
    ToolKind.other,
  ];
  for (final kind in order) {
    for (final tool in tools) {
      if (toolKindOf(tool) == kind) return tool.name;
    }
  }
  return tools.first.name;
}
