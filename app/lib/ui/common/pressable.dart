import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../feel/feel.dart';
import '../theme/motion.dart';

class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = AppMotion.pressScale,
    this.haptic = true,
    this.enabled = true,
    this.semanticLabel,
    this.behavior = HitTestBehavior.deferToChild,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  final double scale;

  final bool haptic;

  final bool enabled;

  final String? semanticLabel;

  final HitTestBehavior behavior;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController.unbounded(vsync: this);

  Offset? _downAt;

  Timer? _delay;

  Timer? _hold;
  bool _lifted = false;

  bool get _ownsTap => widget.onTap != null || widget.onLongPress != null;

  @override
  void didUpdateWidget(Pressable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) _cancel();
  }

  @override
  void dispose() {
    _delay?.cancel();
    _hold?.cancel();
    _press.dispose();
    super.dispose();
  }

  void _down([Offset? at]) {
    if (!widget.enabled || AppMotion.reduced(context)) return;
    _downAt = at;
    _lifted = false;
    _delay?.cancel();
    if (at != null && Scrollable.maybeOf(context) != null) {
      _delay = Timer(AppMotion.press, _show);
    } else {
      _show();
    }
  }

  void _show() {
    _delay = null;
    _hold?.cancel();
    _hold = Timer(AppMotion.press, () {
      _hold = null;
      if (_lifted) _settle(0);
    });
    _settle(1);
  }

  void _up() {
    _downAt = null;
    if (_delay case final delay?) {
      delay.cancel();
      _show();
    }
    _lifted = true;
    if (_hold == null) _settle(0);
  }

  void _cancel() {
    _downAt = null;
    _delay?.cancel();
    _delay = null;
    _hold?.cancel();
    _hold = null;
    _settle(0);
  }

  void _settle(double target) {
    if (_press.value == target && !_press.isAnimating) return;
    if (target == 0 && AppMotion.fluid(context)) {
      _press.animateWith(
        SpringSimulation(
          AppMotion.releaseSpring,
          _press.value,
          0,
          _press.velocity,
          snapToEnd: true,
          tolerance: const Tolerance(distance: 0.002, velocity: 0.02),
        ),
      );
      return;
    }
    _press.animateWith(AppMotion.settle(AppMotion.pressSpring, _press.value, target, _press.velocity));
  }

  void _move(PointerMoveEvent event) {
    final at = _downAt;
    if (at == null) return;
    final slop = MediaQuery.maybeGestureSettingsOf(context)?.touchSlop ?? kTouchSlop;
    if ((event.position - at).distance > slop) _cancel();
  }

  void _tap() {
    final onTap = widget.onTap;
    if (onTap == null) return;
    widget.haptic ? Feel.unlessFelt(onTap) : onTap();
  }

  void _longPress() {
    final onLongPress = widget.onLongPress;
    if (onLongPress == null) return;
    widget.haptic ? Feel.unlessFelt(onLongPress, Haptic.press) : onLongPress();
  }

  @override
  Widget build(BuildContext context) {
    final child = ScaleTransition(
      scale: Tween(begin: 1.0, end: widget.scale).animate(_press),
      child: widget.child,
    );
    if (!_ownsTap) {
      return Listener(
        behavior: widget.behavior,
        onPointerDown: (e) => _down(e.position),
        onPointerMove: _move,
        onPointerUp: (_) => _up(),
        onPointerCancel: (_) => _cancel(),
        child: child,
      );
    }
    final enabled = widget.enabled;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      excludeSemantics: widget.semanticLabel != null,
      onTap: enabled && widget.onTap != null ? _tap : null,
      onLongPress: enabled && widget.onLongPress != null ? _longPress : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapDown: enabled ? (d) => _down() : null,
        onTapUp: enabled ? (_) => _up() : null,
        onTapCancel: enabled ? _cancel : null,
        onTap: enabled && widget.onTap != null ? _tap : null,
        onLongPress: enabled && widget.onLongPress != null
            ? () {
                _up();
                _longPress();
              }
            : null,
        child: MouseRegion(
          cursor: enabled && widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
          child: child,
        ),
      ),
    );
  }
}
