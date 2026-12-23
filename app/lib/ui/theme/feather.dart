import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'backdrop.dart';

LinearGradient featherFade({
  required Color color,
  required double height,
  required double solidUntil,
  int samples = 8,
}) {
  final solid = (solidUntil / height).clamp(0.0, 1.0);
  final colors = <Color>[color, color];
  final stops = <double>[0, solid];
  for (var i = 1; i <= samples; i++) {
    final t = i / samples;
    final keep = 1 - Curves.easeInOutCubic.transform(t);
    colors.add(color.withValues(alpha: color.a * keep));
    stops.add(solid + (1 - solid) * t);
  }
  return LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors, stops: stops);
}

class TopFade extends StatelessWidget {
  const TopFade({super.key, required this.height, this.feather = 16, this.progressiveBlur = false, this.blurSigma = 8});

  final double height;

  final double feather;

  final bool progressiveBlur;

  final double blurSigma;

  @override
  Widget build(BuildContext context) {
    final effectiveFeather = math.min(feather, height);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: BackdropVeil.top(
        height: math.max(0.0, height - effectiveFeather),
        feather: effectiveFeather,
        progressiveBlur: progressiveBlur,
        blurSigma: blurSigma,
      ),
    );
  }
}
