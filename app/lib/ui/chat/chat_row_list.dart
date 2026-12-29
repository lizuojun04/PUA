// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

part of 'chat_list.dart';

class ChatRowList extends ConsumerStatefulWidget {
  const ChatRowList({
    super.key,
    required this.rows,
    required this.buildRow,
    this.turns = const [],
    this.waiting = 0,
    this.topInset = 0,
    this.earlier,
    this.bottomInset = 0,
    this.scrolledUnder,
    this.scrollable = true,
    this.toTop,
  });

  final List<ChatRow> rows;
  final Widget Function(ChatRow row) buildRow;

  final List<TurnTrace> turns;

  final int waiting;

  final double topInset;
  final Widget? earlier;

  final double bottomInset;

  final ValueNotifier<double>? scrolledUnder;

  final bool scrollable;

  final StatusBarTop? toTop;

  @override
  ConsumerState<ChatRowList> createState() => _ChatRowListState();
}

class _ChatRowListState extends ConsumerState<ChatRowList> with TickerProviderStateMixin, _Following<ChatRowList> {
  @override
  late final _scroll = _TopBoundedScrollController(_leadingBoundary, () => 0);
  @override
  final _centerKey = GlobalKey();
  final _beforeKey = GlobalKey();
  @override
  double _anchorPixels = 0;
  double? _lastViewport;

  List<ChatRow>? _taken;
  List<ChatRow> _rows = const [];
  Map<String, int> _index = const {};
  List<TurnTrace> _turns = const [];

  String? _splitKey;
  bool _splitChosen = false;
  int _lastPendingCount = 0;

  final Set<String> _settling = {};
  final Map<String, int> _fresh = {};

  @override
  double get _topInset => widget.topInset;

  @override
  ValueNotifier<double>? get _scrolledUnder => widget.scrolledUnder;

  double? _leadingBoundary() {
    final before = _beforeKey.currentContext?.findRenderObject();
    if (before is! RenderSliver) return null;
    final rows = before.geometry?.scrollExtent;
    if (rows == null) return null;
    return _anchorPixels -
        rows -
        widget.topInset -
        AppSpace.sm -
        (widget.earlier == null ? 0 : kMinInteractiveDimension);
  }

  void _goToTop() => unawaited(_runToTop());

  @override
  void initState() {
    super.initState();
    widget.toTop?.onTap = _goToTop;
  }

  @override
  void dispose() {
    if (widget.toTop?.onTap == _goToTop) widget.toTop?.onTap = null;
    _glide.dispose();
    _scroll.dispose();
    _showJump.dispose();
    _hasNew.dispose();
    _newCount.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ChatRowList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.toTop != widget.toTop) {
      if (oldWidget.toTop?.onTap == _goToTop) oldWidget.toTop?.onTap = null;
      widget.toTop?.onTap = _goToTop;
    }
    if (oldWidget.bottomInset != widget.bottomInset && _pinned) _follow();
  }

  int get _split {
    final key = _splitKey;
    if (key == null) return 0;
    final i = _index[key];
    return i == null ? 0 : i + 1;
  }

  void _take(List<ChatRow> rows, List<TurnTrace> turns) {
    if (identical(rows, _taken)) return;
    _taken = rows;
    _held = false;
    final previousRows = _rows;
    final previousKeys = _index;
    final previousTurns = _turns;
    final hadSplit = _splitChosen;
    final hadPending = previousRows.any((row) => row is PendingRow);
    _rows = rows;
    _turns = turns;
    _index = {for (var i = 0; i < rows.length; i++) rows[i].key: i};

    if (previousRows.isNotEmpty && rows.isNotEmpty && !previousRows.any((row) => _index.containsKey(row.key))) {
      _splitChosen = false;
      _splitKey = null;
      _fresh.clear();
      _settling.clear();
      _lastPendingCount = rows.whereType<PendingRow>().length;
      _stopGlide();
      _pinned = true;
      _goingUp = false;
      _followNow = true;
      _afterFrame(() {
        _showJump.value = false;
        _hasNew.value = false;
        _newCount.value = 0;
      });
    } else if (_pinned && hadSplit) {
      _settling.addAll(_ChatListState._turnsSettling(previousTurns, turns));
    }
    if (_settling.isNotEmpty) _ChatListState._settlePieces(_settling, _rows, _index, _afterFrame);

    _fresh.removeWhere((key, _) => !_index.containsKey(key));
    if (_splitChosen) _ChatListState._markFreshRows(_fresh, _rows, _split, previousKeys, hadPending: hadPending);

    final pending = rows.whereType<PendingRow>().length;
    if (pending > _lastPendingCount) {
      _pinned = true;
      _goingUp = false;
      _followNow = true;
      _afterFrame(() {
        _hasNew.value = false;
        _newCount.value = 0;
      });
    }
    _lastPendingCount = pending;

    final last = turns.lastOrNull;
    final running = last != null && last.running ? last.startSeq : null;
    if (!_splitChosen) {
      _splitChosen = true;
      _splitKey = _ChatListState._lastStableKeyIn(_rows, beforeSeq: running);
      _snapNext = true;
    } else if (_splitKey != null && !_index.containsKey(_splitKey)) {
      final folded = _rows.whereType<TurnProcessRow>().where((row) => row.rows.any((child) => child.key == _splitKey));
      _splitKey = folded.isEmpty ? _ChatListState._lastStableKeyIn(_rows, beforeSeq: running) : folded.first.key;
    }

    if (!widget.scrollable) return;
    if (_pinned) {
      _follow();
    } else {
      final added = hadSplit
          ? _ChatListState._addedRows(_rows, _split, previousKeys, previousRows: previousRows, hadPending: hadPending)
          : 0;
      if (added > 0 || _rows.length != previousRows.length || running != null) {
        _afterFrame(() {
          if (_pinned) return;
          _hasNew.value = true;
          if (added > 0) _newCount.value += added;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _take(widget.rows, widget.turns);
    _fluid = AppMotion.fluid(context);
    final style = DshThemeStyle.of(context);
    final shapes = style.shapes;
    final divider = style.components.turnDivider;
    final dividerColor = divider == ThemeTurnDivider.none ? null : Theme.of(context).colorScheme.outlineVariant;
    Widget frameAt(int index) {
      final row = _rows[index];
      final previous = index > 0 ? _rows[index - 1] : null;
      final divided =
          divider != ThemeTurnDivider.none &&
          previous != null &&
          _ChatListState._isUser(row) &&
          !_ChatListState._isUser(previous);
      return _chatRowFrame(
        context,
        row,
        gap: _ChatListState._gapBefore(row, previous, shapes),
        fresh: _fresh.remove(row.key),
        shapes: shapes,
        divider: divided ? divider : ThemeTurnDivider.none,
        dividerColor: dividerColor,
        child: _content(row, shapes),
      );
    }

    if (!widget.scrollable) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (var i = 0; i < _rows.length; i++) frameAt(i)],
      );
    }

    final headroom = ref.watch(petHeadroomProvider);
    ref.listen(petHeadroomProvider, (_, _) {
      if (_pinned) _follow();
    });
    final rows = _rows;
    final split = _split;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.maxHeight;
        if (_lastViewport != null && _lastViewport != viewport && _pinned) _follow();
        final bottomPad = widget.bottomInset + AppSpace.sm + headroom;
        final anchor = viewport <= 0 ? 1.0 : ((viewport - bottomPad) / viewport).clamp(0.0, 1.0);
        final anchorPixels = viewport * anchor;
        if (_lastViewport != null && !_pinned && _scroll.hasClients) {
          final shift = anchorPixels - _anchorPixels;
          if (shift != 0) _scroll.position.correctBy(shift);
        }
        _lastViewport = viewport;
        _anchorPixels = anchorPixels;

        return Stack(
          children: [
            Listener(
              onPointerDown: (_) {
                _fingers++;
                if (_gliding) {
                  _stopGlide();
                  _followWaiting = true;
                }
                _held = true;
              },
              onPointerUp: (_) => _onFingerUp(),
              onPointerCancel: (_) => _onFingerUp(),
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: _onMetrics,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: CustomScrollView(
                    controller: _scroll,
                    physics: _physics,
                    scrollBehavior: ScrollConfiguration.of(context).copyWith(overscroll: false),
                    center: _centerKey,
                    anchor: anchor,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
                    slivers: [
                      SliverToBoxAdapter(child: SizedBox(height: widget.topInset + AppSpace.sm)),
                      if (widget.earlier != null)
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height: kMinInteractiveDimension,
                            child: Center(child: widget.earlier),
                          ),
                        ),
                      SliverList(
                        key: _beforeKey,
                        delegate: SliverChildBuilderDelegate(
                          (context, i) => frameAt(split - 1 - i),
                          childCount: split,
                          findChildIndexCallback: (key) {
                            final i = key is ValueKey<String> ? _index[key.value] : null;
                            return i == null || i >= split ? null : split - 1 - i;
                          },
                        ),
                      ),
                      SliverList(
                        key: _centerKey,
                        delegate: SliverChildBuilderDelegate(
                          (context, i) => frameAt(split + i),
                          childCount: rows.length - split,
                          findChildIndexCallback: (key) {
                            final i = key is ValueKey<String> ? _index[key.value] : null;
                            return i == null || i < split ? null : i - split;
                          },
                        ),
                      ),
                      SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              right: math.max(0.0, (constraints.maxWidth - AppSpace.chatWidth) / 2) + AppSpace.chatInset,
              bottom: widget.bottomInset + 12,
              child: _jumpButtonFor(widget.waiting),
            ),
          ],
        );
      },
    );
  }

  Widget _content(ChatRow row, ThemeShapeSpec shapes) => switch (row) {
    final TurnProcessRow row => TurnProcess(
      row: row,
      settle: _settling.remove(row.key),
      buildRow: widget.buildRow,
      gapBefore: (r, previous) => _ChatListState._gapBefore(r, previous, shapes),
    ),
    QuestionRow() => _InlineEditorReveal(onShow: _revealInlineEditor, child: widget.buildRow(row)),
    _ => widget.buildRow(row),
  };
}
