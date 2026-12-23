import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' show DisplayFeatureType;

import 'package:flutter/widgets.dart';

double sideInsetOf(BuildContext context) => sideInsetFor(MediaQuery.paddingOf(context));

double sideInsetFor(EdgeInsets padding) => math.max(padding.left, padding.right);

MediaQueryData sideTrimmed(MediaQueryData media, double inset) {
  EdgeInsets trim(EdgeInsets e) => EdgeInsets.fromLTRB(0, e.top, 0, e.bottom);
  return media.copyWith(
    size: Size(math.max(0, media.size.width - 2 * inset), media.size.height),
    padding: trim(media.padding),
    viewPadding: trim(media.viewPadding),
    viewInsets: trim(media.viewInsets),
    systemGestureInsets: trim(media.systemGestureInsets),
  );
}

class SideSafeArea extends StatelessWidget {
  const SideSafeArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final inset = sideInsetFor(media.padding);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: MediaQuery(data: sideTrimmed(media, inset), child: child),
    );
  }
}

class MirroredSideInsets extends StatelessWidget {
  const MirroredSideInsets({super.key, required this.child});

  final Widget child;

  static EdgeInsets mirror(EdgeInsets e, [double cutout = 0]) {
    final side = math.max(sideInsetFor(e), cutout);
    return EdgeInsets.fromLTRB(side, e.top, side, e.bottom);
  }

  static double cutoutInset(MediaQueryData media) {
    final width = media.size.width;
    final height = media.size.height;
    if (width <= height) return 0;
    var inset = 0.0;
    for (final feature in media.displayFeatures) {
      if (feature.type != DisplayFeatureType.cutout) continue;
      final bounds = feature.bounds;
      final sideGap = math.min(bounds.left, width - bounds.right);
      if (sideGap > math.min(bounds.top, height - bounds.bottom)) continue;
      inset = math.max(inset, sideGap + bounds.width);
    }
    return inset;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final cutout = Platform.operatingSystem == 'ohos' ? cutoutInset(media) : 0.0;
    return MediaQuery(
      data: media.copyWith(padding: mirror(media.padding, cutout), viewPadding: mirror(media.viewPadding, cutout)),
      child: child,
    );
  }
}
