import 'dart:ui' show ImageFilter;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../theme/theme.dart';
import 'edge_fade.dart';

class SlidingNumber extends StatelessWidget {
  const SlidingNumber(this.value, {super.key, this.style});

  final int value;

  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final style = AppType.tabular(
      DefaultTextStyle.of(context).style.merge(this.style),
    ).copyWith(height: 1, leadingDistribution: TextLeadingDistribution.even);
    final digits = value.abs().toString();
    return Semantics(
      label: '$value',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          if (value < 0) Text('-', style: style),
          for (var i = 0; i < digits.length; i++)
            _Place(
              key: ValueKey(digits.length - 1 - i),
              count: value.abs() ~/ _power(digits.length - 1 - i),
              style: style,
            ),
        ],
      ),
    );
  }

  static int _power(int place) {
    var p = 1;
    for (var i = 0; i < place; i++) {
      p *= 10;
    }
    return p;
  }
}

const _spring = SpringDescription(mass: 0.3, stiffness: 280, damping: 18);

const _blurMax = 0.06;
const _blurAtSpeed = 24.0;

class _Place extends StatefulWidget {
  const _Place({super.key, required this.count, required this.style});

  final int count;
  final TextStyle style;

  @override
  State<_Place> createState() => _PlaceState();
}

class _PlaceState extends State<_Place> with SingleTickerProviderStateMixin {
  late final AnimationController _at = AnimationController.unbounded(vsync: this, value: widget.count.toDouble());

  @override
  void didUpdateWidget(_Place old) {
    super.didUpdateWidget(old);
    final target = widget.count.toDouble();
    if (target == _at.value && !_at.isAnimating) return;
    if (AppMotion.reduced(context)) {
      _at.value = target;
      return;
    }
    var from = _at.value;
    while (target - from > 9.999) {
      from += 10;
    }
    while (from - target > 9.999) {
      from -= 10;
    }
    final velocity = _at.velocity;
    _at
      ..value = from
      ..animateWith(SpringSimulation(_spring, from, target, velocity));
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final em = MediaQuery.textScalerOf(context).scale(widget.style.fontSize ?? 14);
    return AnimatedBuilder(
      animation: _at,
      builder: (context, _) {
        final raw = _at.value;
        final at = (raw - raw.roundToDouble()).abs() < 1e-3 ? raw.roundToDouble() : raw;
        final below = at.floorToDouble();
        final shift = at - below;
        final digit = below.toInt() % 10;
        final blur = em * _blurMax * (_at.velocity.abs() / _blurAtSpeed).clamp(0.0, 1.0);
        return RollFade(
          active: shift > 0,
          child: ImageFiltered(
            enabled: shift > 0 && blur >= 0.25,
            imageFilter: ImageFilter.blur(sigmaY: blur),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Visibility.maintain(visible: false, child: Text('0', style: widget.style)),
                FractionalTranslation(
                  translation: Offset(0, -shift),
                  child: Text('$digit', style: widget.style),
                ),
                if (shift > 0)
                  FractionalTranslation(
                    translation: Offset(0, 1 - shift),
                    child: Text('${(digit + 1) % 10}', style: widget.style),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
