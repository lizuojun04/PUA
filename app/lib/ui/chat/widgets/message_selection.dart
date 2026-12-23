// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show kLongPressTimeout, kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../../desktop/platform.dart';
import '../../../desktop/ui/right_click.dart';
import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../speech/speech_ui.dart';
import '../../theme/theme.dart';
import '../secret_mask.dart';
import 'message_menu.dart';

class MessageSelection extends StatefulWidget {
  const MessageSelection({
    super.key,
    required this.text,
    required this.child,
    this.onQuote,
    this.onEdit,
    this.onMore,
    this.onTap,
    this.live = false,
    this.extraActions,
  });

  final String text;

  final Widget child;
  final ValueChanged<String>? onQuote;
  final VoidCallback? onEdit;
  final VoidCallback? onMore;

  final VoidCallback? onTap;

  final bool live;

  final List<ContextMenuButtonItem> Function(String selected, VoidCallback clearSelection)? extraActions;

  @override
  State<MessageSelection> createState() => _MessageSelectionState();
}

class _MessageSelectionState extends State<MessageSelection> with AutomaticKeepAliveClientMixin {
  late final _edgeSelection = _MessageEdgeSelection();

  String _selected = '';

  ValueListenable<SelectableRegionSelectionStatus>? _status;
  PointerDownEvent? _down;
  bool _hadSelection = false;

  bool _tapUp = false;

  void _watch(ValueListenable<SelectableRegionSelectionStatus>? status) {
    if (identical(status, _status)) return;
    _status?.removeListener(_onStatus);
    _status = status?..addListener(_onStatus);
  }

  void _onStatus() {
    if (!_tapUp || _status?.value != SelectableRegionSelectionStatus.finalized) return;
    _tapUp = false;
    if (!_hadSelection && _selected.isEmpty) widget.onTap?.call();
  }

  void _onPointerUp(PointerUpEvent event) {
    final down = _down;
    _down = null;
    if (down == null || down.pointer != event.pointer) return;
    if ((event.position - down.position).distance > kTouchSlop) return;
    if (event.timeStamp - down.timeStamp >= kLongPressTimeout) return;
    _tapUp = true;
    scheduleMicrotask(() => _tapUp = false);
  }

  @override
  bool get wantKeepAlive => _selected.isNotEmpty;

  void _onSelectionChanged(SelectedContent? content) {
    final had = _selected.isNotEmpty;
    _selected = content?.plainText ?? '';
    final has = _selected.isNotEmpty;
    if (!had && has) Feel.tick();
    if (had != has) {
      updateKeepAlive();
      if (isDesktop && widget.onMore != null && mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _status?.removeListener(_onStatus);
    _edgeSelection.dispose();
    super.dispose();
  }

  Widget _toolbar(BuildContext context, SelectableRegionState region) {
    final system = region.contextMenuButtonItems;
    ContextMenuButtonItem? item(ContextMenuButtonType type) => system.where((i) => i.type == type).firstOrNull;
    const ours = {ContextMenuButtonType.copy, ContextMenuButtonType.share, ContextMenuButtonType.selectAll};
    final selected = _selected;
    final some = selected.trim().isNotEmpty;
    final onQuote = widget.onQuote;
    final onEdit = widget.onEdit;
    final onMore = widget.onMore;
    final more = onMore == null
        ? null
        : ContextMenuButtonItem(
            label: context.l10n.commonMore,
            onPressed: () {
              region.clearSelection();
              onMore();
            },
          );
    return glassSelectionToolbar(context, region.contextMenuAnchors, [
      if (onEdit != null)
        ContextMenuButtonItem(
          label: MessageAction.edit.label,
          onPressed: () {
            region.hideToolbar();
            region.clearSelection();
            onEdit();
          },
        ),
      ?item(ContextMenuButtonType.copy),
      if (some && onQuote != null)
        ContextMenuButtonItem(
          label: MessageAction.quote.label,
          onPressed: () {
            region.clearSelection();
            onQuote(selected);
          },
        ),
      if (onEdit != null) ?more,
      ?item(ContextMenuButtonType.share),
      if (some && !isDesktop)
        ContextMenuButtonItem(
          label: MessageAction.readAloud.label,
          onPressed: () {
            region.hideToolbar();
            readAloudReply(this.context, 'selection:$selected', speakableSelection(selected, widget.text));
          },
        ),
      if (onEdit == null) ?more,
      if (some) ...?widget.extraActions?.call(selected, region.clearSelection),
      ?item(ContextMenuButtonType.selectAll),
      ...system.where((i) => !ours.contains(i.type)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scrollable = Scrollable.maybeOf(context, axis: Axis.vertical);
    final content = _HeldSelectables(
      live: widget.live,
      child: Builder(
        builder: (inner) {
          _watch(SelectableRegionSelectionStatusScope.maybeOf(inner));
          final onTap = widget.onTap;
          return Semantics(
            onTap: onTap == null ? null : () => _selected.isEmpty ? onTap() : null,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onSecondaryTapDown: isDesktop && widget.onMore != null && _selected.isEmpty ? (_) {} : null,
              onSecondaryTapUp: isDesktop && widget.onMore != null && _selected.isEmpty
                  ? (_) => widget.onMore!()
                  : null,
              child: Listener(
                onPointerDown: (event) {
                  _down = event;
                  _hadSelection = _selected.isNotEmpty;
                  _tapUp = false;
                },
                onPointerUp: _onPointerUp,
                onPointerCancel: (_) => _down = null,
                child: widget.child,
              ),
            ),
          );
        },
      ),
    );
    final area = SelectionArea(
      selectionControls: glassSelectionControls,
      onSelectionChanged: _onSelectionChanged,
      contextMenuBuilder: _toolbar,
      child: scrollable == null
          ? content
          : Builder(
              builder: (context) {
                _edgeSelection
                  ..scrollable = scrollable
                  ..status = SelectableRegionSelectionStatusScope.maybeOf(context)!;
                return SelectionContainer(delegate: _edgeSelection, child: content);
              },
            ),
    );
    return isDesktop ? TakesRightClick(child: area) : area;
  }
}

class _MessageEdgeSelection extends StaticSelectionContainerDelegate {
  late ScrollableState scrollable;
  late ValueListenable<SelectableRegionSelectionStatus> status;
  bool _stepping = false;

  @override
  SelectionResult dispatchSelectionEvent(SelectionEvent event) {
    final result = super.dispatchSelectionEvent(event);
    if (event is! SelectionEdgeUpdateEvent || result == SelectionResult.pending) return result;

    final viewport = scrollable.context.findRenderObject()! as RenderBox;
    final y = viewport.globalToLocal(event.globalPosition).dy;
    final height = viewport.size.height;
    final band = math.min(64.0, height / 3);
    final over = y < band ? y - band : math.max(0.0, y - (height - band));
    if (over == 0) return result;

    final bounds = MatrixUtils.transformRect(getTransformTo(viewport), Offset.zero & containerSize);
    final room = over < 0 ? -bounds.top : bounds.bottom - height;
    final step = math.min(room, over.abs().clamp(4.0, 24.0));
    if (step < 1) return result;
    final position = scrollable.position;
    final direction = scrollable.axisDirection == AxisDirection.up ? -over.sign : over.sign;
    final target = (position.pixels + direction * step)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (target == position.pixels) return result;

    if (status.value == SelectableRegionSelectionStatus.finalized) {
      SchedulerBinding.instance.ensureVisualUpdate();
    } else if (!_stepping) {
      _stepping = true;
      unawaited(
        position.animateTo(target, duration: const Duration(milliseconds: 32), curve: Curves.linear).whenComplete(() {
          _stepping = false;
        }),
      );
    }
    return SelectionResult.pending;
  }
}

class _HeldSelectables extends StatefulWidget {
  const _HeldSelectables({required this.live, required this.child});

  final bool live;
  final Widget child;

  @override
  State<_HeldSelectables> createState() => _HeldSelectablesState();
}

class _HeldSelectablesState extends State<_HeldSelectables> {
  late final _gate = _SelectableGate(!widget.live);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _gate.region = SelectionContainer.maybeOf(context);
    if (Focus.maybeOf(context)?.hasFocus ?? false) _gate.open();
  }

  @override
  void didUpdateWidget(_HeldSelectables oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.live) _gate.open();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (_) => _gate.open(),
    child: SelectionRegistrarScope(registrar: _gate, child: widget.child),
  );
}

class _SelectableGate implements SelectionRegistrar {
  _SelectableGate(this._open);

  final _held = <Selectable>{};
  bool _open;

  SelectionRegistrar? get region => _region;
  SelectionRegistrar? _region;
  set region(SelectionRegistrar? value) {
    if (identical(value, _region)) return;
    if (_open) {
      for (final selectable in _held) {
        _region?.remove(selectable);
        value?.add(selectable);
      }
    }
    _region = value;
  }

  void open() {
    if (_open) return;
    _open = true;
    final region = _region;
    if (region == null || _held.isEmpty) return;
    for (final selectable in _held) {
      region.add(selectable);
    }
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  @override
  void add(Selectable selectable) {
    _held.add(selectable);
    if (_open) _region?.add(selectable);
  }

  @override
  void remove(Selectable selectable) {
    if (!_held.remove(selectable)) return;
    if (_open) _region?.remove(selectable);
  }
}

@visibleForTesting
String speakableSelection(String selected, String message) {
  final cut = List.filled(selected.length, false);
  for (final secret in findSecrets(message)) {
    final value = message.substring(secret.start, secret.end);
    final words = selected.trim();
    if (words.length >= _least && value.contains(words)) return '';
    for (var at = selected.indexOf(value); at >= 0; at = selected.indexOf(value, at + 1)) {
      cut.fillRange(at, at + value.length, true);
    }
    for (var n = math.min(value.length, selected.length); n >= _least; n--) {
      if (selected.startsWith(value.substring(value.length - n))) {
        cut.fillRange(0, n, true);
        break;
      }
    }
    for (var n = math.min(value.length, selected.length); n >= _least; n--) {
      if (selected.endsWith(value.substring(0, n))) {
        cut.fillRange(selected.length - n, selected.length, true);
        break;
      }
    }
  }
  return String.fromCharCodes([
    for (var i = 0; i < selected.length; i++)
      if (!cut[i]) selected.codeUnitAt(i),
  ]);
}

const _least = 4;
