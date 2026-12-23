// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';

class OverscrollForwarder extends StatelessWidget {
  const OverscrollForwarder({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final outer = Scrollable.maybeOf(context);
    if (outer == null) return child;
    return NotificationListener<OverscrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.axis != Axis.vertical) return false;
        final position = outer.position;
        final target = (position.pixels + notification.overscroll).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        if (target != position.pixels) {
          position.jumpTo(target.toDouble());
        }
        return true;
      },
      child: !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
          ? ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(physics: const ClampingScrollPhysics(parent: RangeMaintainingScrollPhysics())),
              child: child,
            )
          : child,
    );
  }
}
