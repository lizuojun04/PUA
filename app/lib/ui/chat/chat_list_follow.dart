// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

part of 'chat_list.dart';

mixin _Following<T extends StatefulWidget> on State<T>, TickerProvider {
  _TopBoundedScrollController get _scroll;
  GlobalKey get _centerKey;
  double get _anchorPixels;

  double get _topInset;

  Object? get _shownList => null;

  ValueNotifier<double>? get _scrolledUnder => null;

  void _userTookOver() {}

  void _maybeLoadOlder(ScrollMetrics metrics) {}

  bool _pinned = true;

  bool _held = false;

  late final _physics = _FollowPhysics(() => _pinned && !_held && _fingers == 0, glides: () => _glidable);

  int _fingers = 0;

  bool get _userHasList => _fingers > 0 || (_scroll.hasClients && _scroll.position.isScrollingNotifier.value);

  bool _goingUp = false;

  bool _followWaiting = false;

  bool _followNow = false;

  bool _fluid = false;

  bool _gliding = false;
  bool _snapNext = false;
  late final Ticker _glide = createTicker(_onGlide);
  Duration _glideLast = Duration.zero;

  static const _glideSeconds = 0.07;

  static const _glideReach = 240.0;

  bool get _glidable => _fluid && !_snapNext;

  void _startGlide() {
    _gliding = true;
    if (_glide.isActive) return;
    _glideLast = Duration.zero;
    _glide.start();
  }

  void _stopGlide() {
    _gliding = false;
    if (_glide.isActive) _glide.stop();
  }

  Future<void> _runToTop() async {
    if (!_scroll.hasClients) return;
    _stopGlide();
    _pinned = false;
    final position = _scroll.position;
    final duration = AppMotion.of(context, const Duration(milliseconds: 600));
    void stopAtTop() {
      if (position.pixels < position.minScrollExtent) position.jumpTo(position.minScrollExtent);
    }

    _scroll.addListener(stopAtTop);
    for (
      var tries = 0;
      tries < 3 && mounted && _fingers == 0 && position.pixels > position.minScrollExtent + 1;
      tries++
    ) {
      if (duration == Duration.zero) {
        position.jumpTo(position.minScrollExtent);
      } else {
        await position.animateTo(position.minScrollExtent, duration: duration, curve: AppMotion.glide);
      }
    }
    if (mounted) _scroll.removeListener(stopAtTop);
  }

  void _onGlide(Duration elapsed) {
    if (!mounted || !_scroll.hasClients || !_pinned || _held) return _stopGlide();
    if (_userHasList) {
      _followWaiting = true;
      return _stopGlide();
    }
    final seconds = (elapsed - _glideLast).inMicroseconds / Duration.microsecondsPerSecond;
    _glideLast = elapsed;
    final p = _scroll.position;
    final gap = p.maxScrollExtent - p.pixels;
    if (gap <= 0.5 || gap > _glideReach) {
      if (gap != 0) p.jumpTo(p.maxScrollExtent);
      return _stopGlide();
    }
    p.jumpTo(p.pixels + gap * (1 - math.exp(-seconds / _glideSeconds)));
  }

  final _showJump = ValueNotifier<bool>(false);
  final _hasNew = ValueNotifier<bool>(false);
  final _newCount = ValueNotifier<int>(0);

  _JumpToBottom? _jump;

  _JumpToBottom _jumpButtonFor(int waiting) {
    final button = _jump;
    if (button != null && button.waiting == waiting) return button;
    return _jump = _JumpToBottom(
      visible: _showJump,
      hasNew: _hasNew,
      newCount: _newCount,
      waiting: waiting,
      onTap: jumpToBottom,
    );
  }

  bool _followScheduled = false;

  bool _atBottom([double slop = 24]) {
    if (!_scroll.hasClients) return true;
    final p = _scroll.position;
    return p.maxScrollExtent - p.pixels <= slop;
  }

  void _follow() {
    if (_followScheduled) return;
    _followScheduled = true;
    var attempts = 0;
    void step(Duration _) {
      if (!mounted || !_scroll.hasClients || !_pinned) {
        _followScheduled = false;
        return;
      }
      final p = _scroll.position;
      if (_followNow) {
        _followNow = false;
        p.jumpTo(p.pixels);
      } else if (_userHasList) {
        _followScheduled = false;
        _followWaiting = true;
        return;
      }
      if (uiTraceEnabled && p.pixels != p.maxScrollExtent) {
        uiTrace('chat-list', 'follow', {'from': p.pixels, 'to': p.maxScrollExtent, 'held': _held, 'attempt': attempts});
      }
      final gap = p.maxScrollExtent - p.pixels;
      if (_glidable && gap > 0 && gap <= _glideReach) {
        _followScheduled = false;
        _startGlide();
        return;
      }
      _snapNext = false;
      if (p.pixels != p.maxScrollExtent) p.jumpTo(p.maxScrollExtent);
      attempts++;
      if (attempts < 4 && _scroll.position.pixels < p.maxScrollExtent - 0.5) {
        WidgetsBinding.instance.addPostFrameCallback(step);
      } else {
        _followScheduled = false;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback(step);
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _resumeFollow() {
    if (!_followWaiting || _userHasList) return;
    _followWaiting = false;
    if (!_pinned) return;
    _held = false;
    _follow();
  }

  void _onFingerUp() {
    if (_fingers > 0) _fingers--;
    _resumeFollow();
  }

  void jumpToBottom() {
    _userTookOver();
    _pinned = true;
    _goingUp = false;
    _followNow = true;
    _snapNext = true;
    _stopGlide();
    _hasNew.value = false;
    _newCount.value = 0;
    _showJump.value = false;
    _follow();
  }

  void _reportScrolledUnder(ScrollMetrics m) {
    final target = _scrolledUnder;
    if (target == null) return;
    target.value = (m.extentBefore / 24).clamp(0.0, 1.0);
  }

  void _consumeScrollMetrics(ScrollMetrics metrics, void Function(ScrollMetrics) consume) {
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      final shown = _shownList;
      final position = _scroll.hasClients ? _scroll.position : null;
      _afterFrame(() {
        if (_scroll.hasClients && _shownList == shown && identical(_scroll.position, position)) {
          consume(_scroll.position);
        }
      });
    } else {
      consume(metrics);
    }
  }

  bool _onMetrics(ScrollMetricsNotification n) {
    if (n.depth != 0) return false;
    _consumeScrollMetrics(n.metrics, _applyMetrics);
    return false;
  }

  void _applyMetrics(ScrollMetrics metrics) {
    _reportScrolledUnder(metrics);
    if (_glidable && _pinned && !_held && _scroll.hasClients && !_atBottom(0.5) && _atBottom(_glideReach)) {
      if (_userHasList) {
        _followWaiting = true;
      } else {
        _startGlide();
      }
    } else if (_glidable && _pinned && !_held && _scroll.hasClients && !_atBottom(_glideReach)) {
      if (_userHasList) {
        _followWaiting = true;
      } else {
        _follow();
      }
    }
    if (_held && _pinned && !_atBottom()) {
      _pinned = false;
      if (!_showJump.value && !_atBottom(160)) _showJump.value = true;
    }
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is UserScrollNotification && n.direction != ScrollDirection.idle) _userTookOver();
    if (n is ScrollUpdateNotification && n.dragDetails != null && FocusScope.of(context).hasFocus) {
      final focus = FocusManager.instance.primaryFocus;
      final focusContext = focus?.context;
      if (focusContext != null && focusContext.mounted) {
        final editor = focusContext.findAncestorStateOfType<EditableTextState>();
        if (editor != null && !editor.widget.readOnly && identical(editor.widget.focusNode, focus)) {
          editor.widget.focusNode.unfocus();
        }
      }
    }
    _consumeScrollMetrics(n.metrics, (metrics) => _applyScroll(n, metrics));
    return false;
  }

  void _applyScroll(ScrollNotification n, ScrollMetrics metrics) {
    _reportScrolledUnder(metrics);
    if (n is UserScrollNotification) _held = false;
    if (n is UserScrollNotification && n.direction == ScrollDirection.forward) {
      _pinned = false;
      _goingUp = true;
    } else if (n is UserScrollNotification && n.direction == ScrollDirection.reverse) {
      _goingUp = false;
    } else if (_gliding) {
    } else if (n is ScrollEndNotification) {
      _goingUp = false;
      if (!_followWaiting || !_pinned) _pinned = _atBottom();
      scheduleMicrotask(() {
        if (mounted) _resumeFollow();
      });
    } else if (n is ScrollUpdateNotification && !_goingUp && !_followWaiting) {
      _pinned = _atBottom();
    }
    final far = !_atBottom(_showJump.value ? 24 : 160);
    if (_showJump.value != far) _showJump.value = far;
    if (!far) {
      _hasNew.value = false;
      _newCount.value = 0;
    }
    _maybeLoadOlder(metrics);
  }

  bool _revealInlineEditor(RenderObject target, Rect? rect, Duration duration, Curve curve) {
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus == null || !focus.mounted || focus.findAncestorStateOfType<_Following>() != this) return false;
    final editor = focus.findAncestorStateOfType<EditableTextState>();
    if (editor == null || editor.widget.readOnly) return false;
    RenderObject? ancestor = editor.renderEditable;
    while (ancestor != null && ancestor != target) {
      ancestor = ancestor.parent;
    }
    if (ancestor == null || !_scroll.hasClients) return false;
    final viewport = _centerKey.currentContext?.findRenderObject()?.parent;
    if (viewport is! RenderViewport || !viewport.hasSize) return false;
    final position = _scroll.position;
    if (_fingers > 0 || position.userScrollDirection != ScrollDirection.idle || !position.allowImplicitScrolling) {
      return true;
    }
    final revealed = MatrixUtils.transformRect(target.getTransformTo(viewport), rect ?? target.paintBounds);
    final leading = revealed.top - _topInset;
    final trailing = revealed.bottom - _anchorPixels;
    if (leading < 0 && trailing > 0) return true;
    final shift = trailing > 0 ? trailing : math.min(0.0, leading);
    if (shift.abs() > precisionErrorTolerance) {
      unawaited(position.moveTo(position.pixels + shift, duration: duration, curve: curve));
    }
    return true;
  }

  void _afterFrame(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) action();
    });
  }
}
