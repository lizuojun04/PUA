// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../l10n/l10n.dart';
import '../../state/agents_state.dart' show headerAgentsProvider;
import '../../state/header_schedule_state.dart';
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../agents/header_agents.dart';
import '../common/fluid_bits.dart';
import '../common/progressive_blur.dart';
import '../common/smooth_size.dart';
import '../common/status_dot.dart';
import '../common/text_scramble.dart';
import '../shell/adaptive/adaptive_scaffold.dart' show AdaptiveChrome;
import '../shell/adaptive/detail_panel_keys.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'header_schedule.dart';
import 'model_sheet.dart' show ModelChip;

class HeaderStatus {
  const HeaderStatus(this.tone, this.label, {this.spoken});
  final StatusTone tone;
  final String label;

  final String? spoken;
}

class ChatHeader extends ConsumerStatefulWidget {
  const ChatHeader({
    super.key,
    required this.title,
    required this.status,
    this.sessionStatus,
    this.detail,
    this.trailing,
    this.onOpenDrawer,
    this.back,
    this.onTitleTap,
    this.onNewChat,
    this.onCall,
    this.scrolledUnder,
    this.dshSession = true,
  });

  final String title;
  final HeaderStatus status;

  final HeaderStatus? sessionStatus;

  final String? detail;

  final Widget? trailing;
  final VoidCallback? onOpenDrawer;

  final HeaderBack? back;
  final VoidCallback? onTitleTap;
  final VoidCallback? onNewChat;

  final VoidCallback? onCall;

  final ValueListenable<double>? scrolledUnder;

  final bool dshSession;

  static const barHeight = 56.0;

  static double pillHeightOf(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return math.max(44.0, scaler.scale(15) * 1.3 + scaler.scale(11) * 1.25 + 8);
  }

  static double barHeightOf(BuildContext context) => math.max(barHeight, pillHeightOf(context) + 12);

  static double heightOf(BuildContext context) => MediaQuery.paddingOf(context).top + barHeightOf(context) + 8;

  @override
  ConsumerState<ChatHeader> createState() => _ChatHeaderState();
}

class _ChatHeaderState extends ConsumerState<ChatHeader> {
  final _statusPainter = TextPainter(maxLines: 1);

  @override
  void initState() {
    super.initState();
    ProgressiveBlur.warmUp();
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  void _fontsChanged() => setState(_statusPainter.markNeedsLayout);

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    _statusPainter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final themeStyle = DshThemeStyle.of(context);
    final headerButtonStyle = themeStyle.headerGlass(colors);
    final top = MediaQuery.paddingOf(context).top;
    final barHeight = ChatHeader.barHeightOf(context);
    final pillHeight = ChatHeader.pillHeightOf(context);
    final baseTitleStyle = theme.textTheme.titleSmall?.copyWith(fontSize: 15, height: 1.3);
    final titleStyle = baseTitleStyle == null ? null : themeStyle.headerTitleTextStyle(baseTitleStyle);
    final statusStyle = theme.textTheme.labelSmall?.copyWith(fontSize: 11, height: 1.25);
    final titleFloor = _titleFloor(context, statusStyle);
    final scheduled = widget.dshSession && ref.watch(headerSchedulesProvider.select((s) => s.shown));
    final clockExtra = scheduled ? HeaderScheduleCap.extraFor(pillHeight) : 0.0;
    final chrome = AdaptiveChrome.maybeOf(context);
    final openPanel = chrome?.onOpenQuickPanel;
    final cornerAction = chrome == null ? widget.onNewChat : openPanel;
    final cornerLabel = openPanel == null ? l10n.commonNewChat : l10n.chatViewChatDetails;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: widget.scrolledUnder == null
              ? const SizedBox.shrink()
              : ValueListenableBuilder<double>(
                  valueListenable: widget.scrolledUnder!,
                  builder: (context, t, child) {
                    if (t <= 0) return const SizedBox.shrink();
                    final feather = isDesktop ? 18.0 : math.min(top + barHeight + 24, 56.0);
                    final fadeHeight = top + barHeight + (isDesktop ? feather : 24.0);
                    final blurOverlap = math.min(math.max(0.0, fadeHeight - feather), 6.0);
                    final blurHeight = math.min(fadeHeight, feather + blurOverlap);
                    final blurTop = fadeHeight - blurHeight;
                    final occluded = t >= 0.999 ? math.max(0.0, blurOverlap - 1.0) : 0.0;
                    return SizedBox(
                      height: fadeHeight,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Positioned(
                            top: blurTop,
                            left: 0,
                            right: 0,
                            height: blurHeight,
                            child: ProgressiveBlur(
                              key: const ValueKey('chat-top-progressive-blur'),
                              direction: AxisDirection.up,
                              height: blurHeight,
                              maxSigma: 8,
                              intensity: t,
                              occludedEdge: occluded,
                            ),
                          ),
                          Opacity(opacity: t, child: child),
                        ],
                      ),
                    );
                  },
                  child: TopFade(
                    height: top + barHeight + (isDesktop ? 18.0 : 24.0),
                    feather: isDesktop ? 18.0 : math.min(top + barHeight + 24, 56.0),
                  ),
                ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(AppSpace.chatInset, top, AppSpace.chatInset, 0),
          child: BackdropGroup(
            child: SizedBox(
              key: const ValueKey('chat-header-bar'),
              height: barHeight,
              child: _HeaderRow(
                titleFloor: titleFloor,
                clockExtra: clockExtra,
                children: [
                  HeaderLeadSlot(
                    back: widget.back,
                    menu: !(chrome?.showsMenuKey ?? true)
                        ? const SizedBox.shrink()
                        : SizedBox.square(
                            key: const ValueKey('chat-menu'),
                            dimension: 44,
                            child: GlassSurface(
                              tier: GlassTier.chrome,
                              style: headerButtonStyle,
                              circle: true,
                              grouped: true,
                              onTap: widget.onOpenDrawer,
                              child: Tooltip(
                                message: chrome?.menuTooltip ?? l10n.chatChats,
                                child: Center(child: Icon(AppIcons.menu, size: 22, color: colors.onSurface)),
                              ),
                            ),
                          ),
                  ),
                  Semantics(
                    button: widget.onTitleTap != null,
                    hint: widget.onTitleTap == null ? null : l10n.chatViewChatDetails,
                    child: GlassSurface(
                      tier: GlassTier.chrome,
                      style: headerButtonStyle,
                      stadium: true,
                      grouped: true,
                      onTap: widget.onTitleTap,
                      child: ConstrainedBox(
                        key: const ValueKey('chat-title-pill'),
                        constraints: BoxConstraints(minHeight: pillHeight),
                        child: Padding(
                          padding: const EdgeInsets.only(left: _pillPadding),
                          child: SmoothSize(
                            duration: AppMotion.of(context, AppMotion.standard),
                            curve: AppMotion.std,
                            alignment: Alignment.centerLeft,
                            child: _PillContent(
                              textFloor: titleFloor - _pillPadding * 2,
                              text: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _ChatHeaderTitle(widget.title, style: titleStyle, parent: widget.dshSession),
                                    _StatusLine(
                                      status: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          StatusDot(tone: widget.status.tone, size: _dot),
                                          const SizedBox(width: _dotGap),
                                          Flexible(
                                            child: _StatusLabel(
                                              status: widget.status,
                                              style: statusStyle?.copyWith(
                                                color: widget.status.tone == StatusTone.warn
                                                    ? dsh.warning
                                                    : dsh.textTertiary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      detail: switch ((widget.sessionStatus, widget.detail)) {
                                        (final session?, _) => _StatusLabel(
                                          status: session,
                                          prefix: ' · ',
                                          style: statusStyle?.copyWith(
                                            color: session.tone == StatusTone.warn ? dsh.warning : dsh.textTertiary,
                                          ),
                                        ),
                                        (_, final detail?) => FluidTextSwap(
                                          value: detail,
                                          child: Text(
                                            ' · $detail',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: statusStyle?.copyWith(color: dsh.textTertiary),
                                          ),
                                        ),
                                        _ => const SizedBox.shrink(),
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              end: widget.dshSession
                                  ? HeaderScheduleCap(pillHeight: pillHeight)
                                  : const SizedBox(width: HeaderScheduleCap.padding),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  HeaderTrailingSlot(
                    trailing: switch (widget.trailing) {
                      final trailing? => Flexible(child: _ChipSlot(child: trailing)),
                      null => null,
                    },
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SmoothSize(
                        duration: AppMotion.of(context, AppMotion.quick),
                        child: widget.onCall == null
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(left: HeaderTrailingSlot.gap),
                                child: SizedBox.square(
                                  key: const ValueKey('chat-call'),
                                  dimension: 44,
                                  child: GlassSurface(
                                    tier: GlassTier.chrome,
                                    style: headerButtonStyle,
                                    circle: true,
                                    grouped: true,
                                    onTap: widget.onCall,
                                    child: Tooltip(
                                      message: l10n.speechCallTile,
                                      child: Center(child: Icon(AppIcons.call, size: 21, color: colors.onSurface)),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                      SmoothSize(
                        duration: AppMotion.of(context, AppMotion.quick),
                        child: cornerAction == null
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(left: HeaderTrailingSlot.gap),
                                child: SizedBox.square(
                                  key: ValueKey(openPanel == null ? 'chat-new-chat' : 'chat-quick-panel'),
                                  dimension: 44,
                                  child: GlassSurface(
                                    tier: GlassTier.chrome,
                                    style: headerButtonStyle,
                                    circle: true,
                                    grouped: true,
                                    onTap: cornerAction,
                                    child: Tooltip(
                                      message: cornerLabel,
                                      child: Center(
                                        child: Icon(
                                          openPanel == null ? AppIcons.newChat : detailPanelIcon,
                                          size: 22,
                                          color: colors.onSurface,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                      const DetailPanelKey(),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  static const _pillPadding = HeaderScheduleCap.padding;
  static const _dot = 6.0;
  static const _dotGap = 5.0;

  double _titleFloor(BuildContext context, TextStyle? statusStyle) {
    final scaler = MediaQuery.textScalerOf(context);
    _statusPainter
      ..text = TextSpan(text: widget.status.label, style: DefaultTextStyle.of(context).style.merge(statusStyle))
      ..textDirection = Directionality.of(context)
      ..textScaler = scaler
      ..layout();
    final statusLine = _dot + _dotGap + _statusPainter.width;
    final title = scaler.scale(15);
    return _pillPadding * 2 + math.max(title * 5, math.min(statusLine, title * 8));
  }
}

class _ChipSlot extends SingleChildRenderObjectWidget {
  const _ChipSlot({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderChipSlot();
}

class _RenderChipSlot extends RenderProxyBox {}

class _HeaderRow extends MultiChildRenderObjectWidget {
  const _HeaderRow({required this.titleFloor, required this.clockExtra, required super.children})
    : assert(children.length == 4);

  final double titleFloor;

  final double clockExtra;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHeaderRow(titleFloor, clockExtra);

  @override
  void updateRenderObject(BuildContext context, _RenderHeaderRow renderObject) {
    renderObject
      ..titleFloor = titleFloor
      ..clockExtra = clockExtra;
  }
}

class _HeaderRowParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderHeaderRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HeaderRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _HeaderRowParentData> {
  _RenderHeaderRow(this._titleFloor, this._clockExtra);

  static const _gap = HeaderTrailingSlot.gap;

  double _titleFloor;
  set titleFloor(double value) {
    if (value == _titleFloor) return;
    _titleFloor = value;
    markNeedsLayout();
  }

  double _clockExtra;
  set clockExtra(double value) {
    if (value == _clockExtra) return;
    _clockExtra = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HeaderRowParentData) {
      child.parentData = _HeaderRowParentData();
    }
  }

  static RenderBox? _chipIn(RenderObject trailing) {
    RenderBox? found;
    void visit(RenderObject node) {
      if (found != null) return;
      if (node is _RenderChipSlot) {
        found = node;
      } else {
        node.visitChildren(visit);
      }
    }

    trailing.visitChildren(visit);
    return found;
  }

  List<RenderBox> get _pieces => getChildrenAsList();

  @override
  double computeMinIntrinsicWidth(double height) =>
      _pieces.fold(_gap, (sum, child) => sum + child.getMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _pieces.fold(_gap, (sum, child) => sum + child.getMaxIntrinsicWidth(height));

  @override
  double computeMinIntrinsicHeight(double width) =>
      _pieces.fold(0, (top, child) => math.max(top, child.getMinIntrinsicHeight(width)));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _pieces.fold(0, (top, child) => math.max(top, child.getMaxIntrinsicHeight(width)));

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    assert(constraints.hasBoundedWidth && constraints.hasBoundedHeight);
    final [lead, title, trailing, fresh] = _pieces;
    final width = constraints.maxWidth;
    final height = constraints.maxHeight;
    final loose = BoxConstraints(maxWidth: width, maxHeight: height);
    lead.layout(loose, parentUsesSize: true);
    fresh.layout(loose, parentUsesSize: true);
    final leadEnd = lead.size.width == 0 ? 0.0 : lead.size.width + _gap;
    final room = math.max(0.0, width - leadEnd - fresh.size.width);
    final titleWhole = title.getMaxIntrinsicWidth(height);
    var trailingMax = room;
    if (_chipIn(trailing) case final chip?) {
      final chipWhole = chip.getMaxIntrinsicWidth(height);
      final others = trailing.getMaxIntrinsicWidth(height) - chipWhole;
      final named = others + chip.getMinIntrinsicWidth(height);
      final compact = others + ModelChip.compactWidth;
      final plainWhole = titleWhole - _clockExtra;
      final plainFloor = math.min(_titleFloor, plainWhole);
      final clock = _clockExtra > 0 && plainFloor + _clockExtra <= room - compact;
      final whole = clock ? titleWhole : plainWhole;
      final floor = clock ? plainFloor + _clockExtra : plainFloor;
      final share = math.min(math.max(floor, math.min(whole, room - named)), math.max(0.0, room - compact));
      trailingMax = room - share;
    }
    trailing.layout(BoxConstraints(maxWidth: math.max(0.0, trailingMax), maxHeight: height), parentUsesSize: true);
    title.layout(
      BoxConstraints(maxWidth: math.max(0.0, room - trailing.size.width), maxHeight: height),
      parentUsesSize: true,
    );
    void place(RenderBox child, double x) =>
        (child.parentData! as _HeaderRowParentData).offset = Offset(x, (height - child.size.height) / 2);
    place(lead, 0);
    place(title, leadEnd);
    place(fresh, width - fresh.size.width);
    place(trailing, width - fresh.size.width - trailing.size.width);
    size = constraints.constrain(Size(width, height));
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

class _PillContent extends MultiChildRenderObjectWidget {
  _PillContent({required this.textFloor, required Widget text, required Widget end}) : super(children: [text, end]);

  final double textFloor;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPillContent(textFloor);

  @override
  void updateRenderObject(BuildContext context, _RenderPillContent renderObject) {
    renderObject.textFloor = textFloor;
  }
}

class _PillContentParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderPillContent extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _PillContentParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _PillContentParentData> {
  _RenderPillContent(this._textFloor);

  static const _slack = 0.5;

  double _textFloor;
  set textFloor(double value) {
    if (value == _textFloor) return;
    _textFloor = value;
    markNeedsLayout();
  }

  bool _showsEnd = true;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _PillContentParentData) {
      child.parentData = _PillContentParentData();
    }
  }

  RenderBox get _text => firstChild!;
  RenderBox get _end => lastChild!;

  @override
  double computeMinIntrinsicWidth(double height) => _text.getMinIntrinsicWidth(height) + _ChatHeaderState._pillPadding;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _text.getMaxIntrinsicWidth(height) + _end.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      math.max(_text.getMinIntrinsicHeight(width), _end.getMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      math.max(_text.getMaxIntrinsicHeight(width), _end.getMaxIntrinsicHeight(width));

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) => constraints.constrain(
    Size(computeMaxIntrinsicWidth(constraints.maxHeight), computeMaxIntrinsicHeight(double.infinity)),
  );

  @override
  void performLayout() {
    final text = _text;
    final end = _end;
    final height = constraints.maxHeight;
    final endWhole = end.getMaxIntrinsicWidth(height);
    final clock = endWhole > _ChatHeaderState._pillPadding + _slack;
    final textFloor = math.min(_textFloor, text.getMaxIntrinsicWidth(height));
    _showsEnd = !clock || textFloor + endWhole <= constraints.maxWidth + _slack;
    end.layout(BoxConstraints(maxHeight: height), parentUsesSize: true);
    final endWidth = _showsEnd ? end.size.width : _ChatHeaderState._pillPadding;
    text.layout(
      BoxConstraints(maxWidth: math.max(0.0, constraints.maxWidth - endWidth), maxHeight: height),
      parentUsesSize: true,
    );
    size = constraints.constrain(
      Size(text.size.width + endWidth, math.max(text.size.height, _showsEnd ? end.size.height : 0)),
    );
    (text.parentData! as _PillContentParentData).offset = Offset(0, (size.height - text.size.height) / 2);
    (end.parentData! as _PillContentParentData).offset = Offset(text.size.width, (size.height - end.size.height) / 2);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    context.paintChild(_text, (_text.parentData! as _PillContentParentData).offset + offset);
    if (_showsEnd) {
      context.paintChild(_end, (_end.parentData! as _PillContentParentData).offset + offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [if (_showsEnd) _end, _text]) {
      final offset = (child.parentData! as _PillContentParentData).offset;
      final hit = result.addWithPaintOffset(
        offset: offset,
        position: position,
        hitTest: (result, transformed) => child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    visitor(_text);
    if (_showsEnd) visitor(_end);
  }
}

class _StatusLine extends MultiChildRenderObjectWidget {
  _StatusLine({required Widget status, required Widget detail}) : super(children: [status, detail]);

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderStatusLine();
}

class _StatusLineParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderStatusLine extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _StatusLineParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _StatusLineParentData> {
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _StatusLineParentData) child.parentData = _StatusLineParentData();
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      getChildrenAsList().fold(0.0, (sum, child) => sum + child.getMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      getChildrenAsList().fold(0.0, (sum, child) => sum + child.getMaxIntrinsicWidth(height));

  @override
  double computeMinIntrinsicHeight(double width) =>
      getChildrenAsList().fold(0.0, (most, child) => math.max(most, child.getMinIntrinsicHeight(width)));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      getChildrenAsList().fold(0.0, (most, child) => math.max(most, child.getMaxIntrinsicHeight(width)));

  (Size, Size) _measure(BoxConstraints constraints, ChildLayouter layoutChild) {
    final width = constraints.maxWidth;
    final status = layoutChild(firstChild!, BoxConstraints(maxWidth: width));
    final detail = layoutChild(lastChild!, BoxConstraints(maxWidth: math.max(0.0, width - status.width)));
    return (status, detail);
  }

  Size _sizeOf(BoxConstraints constraints, Size status, Size detail) =>
      constraints.constrain(Size(status.width + detail.width, math.max(status.height, detail.height)));

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final (status, detail) = _measure(constraints, ChildLayoutHelper.dryLayoutChild);
    return _sizeOf(constraints, status, detail);
  }

  @override
  void performLayout() {
    final (status, detail) = _measure(constraints, ChildLayoutHelper.layoutChild);
    size = _sizeOf(constraints, status, detail);
    (firstChild!.parentData! as _StatusLineParentData).offset = Offset(0, (size.height - status.height) / 2);
    (lastChild!.parentData! as _StatusLineParentData).offset = Offset(status.width, (size.height - detail.height) / 2);
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

class _ChatHeaderTitle extends ConsumerWidget {
  const _ChatHeaderTitle(this.title, {this.style, this.parent = true});

  final String title;
  final TextStyle? style;

  final bool parent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!AppMotion.textScramble(context)) {
      return HeaderTitleText(title, style: style);
    }
    final sessionId = this.parent ? ref.watch(currentSessionProvider) : null;
    final parent = sessionId == null ? null : ref.watch(headerAgentsProvider(sessionId)).parent;
    final shown = parent?.label ?? title;
    return TextScramble(shown, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
  }
}

class _StatusLabel extends StatelessWidget {
  const _StatusLabel({required this.status, required this.style, this.prefix = ''});

  final HeaderStatus status;
  final TextStyle? style;
  final String prefix;

  @override
  Widget build(BuildContext context) {
    final full = '$prefix${status.label}';
    final child = AppMotion.textScramble(context)
        ? TextScramble(full, style: style, maxLines: 1, overflow: TextOverflow.ellipsis)
        : FluidTextSwap(
            value: status.label,
            child: Text(full, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          );
    return Semantics(
      container: true,
      liveRegion: true,
      label: status.spoken ?? status.label,
      excludeSemantics: true,
      child: child,
    );
  }
}
