import 'dart:async';

import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../theme/theme.dart';

class HoldToConfirmButton extends StatefulWidget {
  const HoldToConfirmButton({
    super.key,
    required this.label,
    required this.hint,
    required this.onConfirmed,
    this.enabled = true,
  });

  final String label;

  final String hint;
  final VoidCallback onConfirmed;
  final bool enabled;

  static const hold = Duration(milliseconds: 1500);
  static const height = 52.0;

  @override
  State<HoldToConfirmButton> createState() => _HoldToConfirmButtonState();
}

class _HoldToConfirmButtonState extends State<HoldToConfirmButton> with SingleTickerProviderStateMixin {
  late final AnimationController _fill = AnimationController(
    vsync: this,
    duration: HoldToConfirmButton.hold,
    animationBehavior: AnimationBehavior.preserve,
  )..addStatusListener(_onStatus);

  int? _pointer;
  bool _done = false;

  @override
  void didUpdateWidget(HoldToConfirmButton old) {
    super.didUpdateWidget(old);
    if (!widget.enabled) {
      _release();
    } else if (!old.enabled && _done) {
      _done = false;
      _fill.value = 0;
    }
  }

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || _done || _pointer == null) return;
    _done = true;
    Feel.thud();
    widget.onConfirmed();
  }

  void _down(PointerDownEvent e) {
    if (!widget.enabled || _pointer != null || _done) return;
    _pointer = e.pointer;
    Feel.tick();
    unawaited(_fill.forward());
  }

  void _up(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _release();
  }

  void _release() {
    _pointer = null;
    if (_done) return;
    unawaited(_fill.animateBack(0, duration: AppMotion.of(context, AppMotion.standard)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final enabled = widget.enabled;
    final style = theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600, height: 1.2);
    Widget face(Color fill, Color ink) => DecoratedBox(
      decoration: BoxDecoration(color: fill),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: style?.copyWith(color: ink),
          ),
        ),
      ),
    );
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: widget.label,
      hint: widget.hint,
      child: ExcludeSemantics(
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _down,
          onPointerUp: _up,
          onPointerCancel: _up,
          child: AnimatedOpacity(
            opacity: enabled ? 1 : 0.45,
            duration: AppMotion.of(context, AppMotion.quick),
            child: SizedBox(
              key: const ValueKey('hold-to-confirm'),
              height: HoldToConfirmButton.height,
              width: double.infinity,
              child: ClipPath(
                clipper: const ShapeBorderClipper(shape: StadiumBorder()),
                child: AnimatedBuilder(
                  animation: _fill,
                  builder: (context, _) => Stack(
                    fit: StackFit.expand,
                    children: [
                      face(colors.danger.withValues(alpha: 0.12), colors.danger),
                      ClipRect(
                        clipper: _LeftPart(_fill.value),
                        child: face(colors.danger, colors.onDanger),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LeftPart extends CustomClipper<Rect> {
  const _LeftPart(this.fraction);

  final double fraction;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * fraction, size.height);

  @override
  bool shouldReclip(_LeftPart old) => old.fraction != fraction;
}
