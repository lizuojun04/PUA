// Portions derived from Libraries.dev Gooey (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

import 'package:flutter/animation.dart';

import 'liquid_engine.dart';
import 'liquid_transition.dart';

abstract final class LiquidMenu {
  static const button = 40.0;

  static const satellites = [Offset(-54, -34), Offset(0, -64), Offset(54, -34)];

  static const open = LiquidTimed(Duration(milliseconds: 550), Cubic(0.34, 1.56, 0.64, 1));
  static const openStagger = Duration(milliseconds: 40);
  static const close = LiquidTimed(Duration(milliseconds: 250), Cubic(0.22, 1, 0.36, 1));
  static const closeStagger = Duration.zero;

  static const iconIn = Duration(milliseconds: 180);
  static const iconOut = Duration(milliseconds: 120);
  static const iconDelay = Duration(milliseconds: 120);
  static const iconBlur = 2.0;

  static const plusTurn = Duration(milliseconds: 250);

  static const anticipation = 5.0;
  static const anticipationDuration = Duration(milliseconds: 700);

  static double anticipationAt(double t) {
    const ease = Cubic(0.22, 1, 0.36, 1);
    if (t <= 0 || t >= 1) return 0;
    return t < 0.3 ? anticipation * ease.transform(t / 0.3) : anticipation * (1 - ease.transform((t - 0.3) / 0.7));
  }
}

abstract final class LiquidTabs {
  static const move = MoveTuning(stretch: 0.6, trail: 0.35);

  static const blur = 3.5;
  static const slide = Duration(milliseconds: 250);
  static const slideCurve = Cubic(0.3, 1.05, 0.4, 1);
  static const height = 30.0;

  static const padding = 3.0;
  static const gap = 3.0;
}
