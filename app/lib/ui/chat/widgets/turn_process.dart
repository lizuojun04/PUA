import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../chat_rows.dart';
import 'stream_row.dart';
import 'tool_images.dart';

class TurnProcess extends StatefulWidget {
  const TurnProcess({
    super.key,
    required this.row,
    required this.buildRow,
    required this.gapBefore,
    this.settle = false,
  });

  final TurnProcessRow row;

  final bool settle;

  final Widget Function(ChatRow row) buildRow;

  final double Function(ChatRow row, ChatRow? previous) gapBefore;

  @override
  State<TurnProcess> createState() => _TurnProcessState();
}

String turnProcessLabel(TurnProcessRow row) {
  late final thoughts = row.rows.whereType<AssistantRow>().where((r) => r.item.reasoning.trim().isNotEmpty).length;
  return [
    appL10n.commonCompleted,
    if (row.toolCalls > 0) appL10n.chatTurnToolCalls(row.toolCalls),
    if (row.messages > 0) appL10n.chatTurnMessages(row.messages),
    if (row.toolCalls == 0 && row.messages == 0 && thoughts > 0) appL10n.chatTurnThoughts(thoughts),
  ].join(' · ');
}

Iterable<ToolChatItem> _toolsInRows(List<ChatRow> rows) sync* {
  for (final row in rows) {
    switch (row) {
      case ToolCallRow(:final item):
        yield item;
      case ToolGroupRow(:final tools):
        yield* tools;
      default:
        break;
    }
  }
}

class _TurnProcessState extends State<TurnProcess> with SingleTickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(vsync: this, duration: AppMotion.collapse)
    ..addListener(_holdHeader)
    ..addStatusListener((status) {
      if (status == AnimationStatus.dismissed && mounted) setState(() {});
    });
  late final CurvedAnimation _factor = CurvedAnimation(parent: _reveal, curve: AppMotion.collapseCurve);
  late final Animation<double> _summaryFactor = ReverseAnimation(_factor);

  late final CurvedAnimation _fade = CurvedAnimation(
    parent: _reveal,
    curve: const Interval(0.3, 1, curve: Curves.easeOut),
  );
  final _body = GlobalKey();

  double _held = 0;

  late bool _settling = widget.settle;

  bool get _open => _reveal.status == AnimationStatus.forward || _reveal.status == AnimationStatus.completed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reveal.duration = AppMotion.of(context, _settling ? AppMotion.standard : AppMotion.collapse);
    if (!_settling || !_reveal.isDismissed) return;
    if (_reveal.duration == Duration.zero) {
      _settling = false;
      return;
    }
    _factor.reverseCurve = AppMotion.std.flipped;
    _reveal.value = 1;
    _reveal.reverse().whenCompleteOrCancel(() {
      if (!mounted) return;
      _settling = false;
      _factor.reverseCurve = null;
      _reveal.duration = AppMotion.of(context, AppMotion.collapse);
    });
  }

  @override
  void dispose() {
    _fade.dispose();
    _factor.dispose();
    _reveal.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_open) {
      _reveal.reverse();
    } else {
      _reveal.forward();
    }
    setState(() {});
  }

  void _holdHeader() {
    if (!mounted || _settling) return;
    final box = _body.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      if (_factor.value > 0) {
        SchedulerBinding.instance.addPostFrameCallback((_) => _holdHeader());
      }
      return;
    }
    final shown = _factor.value * box.size.height;
    final delta = shown - _held;
    if (delta.abs() < 0.01) return;
    _held = shown;
    final sliver = context.findAncestorRenderObjectOfType<RenderSliver>();
    if (sliver == null || sliver.constraints.growthDirection != GrowthDirection.reverse) {
      return;
    }
    final position = Scrollable.maybeOf(context)?.position;
    if (position == null || !position.hasPixels) return;
    position.jumpTo(position.pixels - delta);
  }

  @override
  Widget build(BuildContext context) {
    final label = turnProcessLabel(widget.row);
    final rows = widget.row.rows;
    final open = _open;
    final stripImages = open ? const <ToolImageRef>[] : collectToolImageRefs(_toolsInRows(rows));

    final header = StreamRowFrame(
      onTap: _toggle,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              expanded: open,
              label: label,
              excludeSemantics: true,
              onTap: _toggle,
              child: Row(
                children: [
                  StreamLead(child: Icon(AppIcons.completed, size: 18, color: DshColors.of(context).textTertiary)),
                  const SizedBox(width: StreamRow.gap),
                  Expanded(
                    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: StreamRow.label(context)),
                  ),
                ],
              ),
            ),
          ),
          if (stripImages.isNotEmpty) ...[
            const SizedBox(width: 8),
            ToolImageStrip(images: stripImages),
          ],
          const SizedBox(width: 4),
          ExcludeSemantics(child: StreamChevron(open: open)),
        ],
      ),
    );

    Widget body() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < rows.length; i++)
          Padding(
            key: ValueKey(rows[i].key),
            padding: EdgeInsets.only(top: i == 0 ? 0 : widget.gapBefore(rows[i], rows[i - 1])),
            child: widget.buildRow(rows[i]),
          ),
      ],
    );
    if (_settling) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizeTransition(
            sizeFactor: _summaryFactor,
            alignment: AlignmentDirectional.topCenter,
            child: FadeTransition(
              opacity: _summaryFactor,
              child: IgnorePointer(child: header),
            ),
          ),
          SizeTransition(
            sizeFactor: _factor,
            alignment: AlignmentDirectional.topCenter,
            child: FadeTransition(
              opacity: _fade,
              child: KeyedSubtree(key: _body, child: body()),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        header,
        if (_reveal.status != AnimationStatus.dismissed)
          SizeTransition(
            sizeFactor: _factor,
            alignment: AlignmentDirectional.topCenter,
            child: FadeTransition(
              opacity: _fade,
              child: Padding(
                key: _body,
                padding: const EdgeInsets.only(top: 4, bottom: 4),
                child: StreamThread(child: body()),
              ),
            ),
          ),
      ],
    );
  }
}
