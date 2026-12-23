import 'package:flutter/material.dart';

import '../fx/orbs/thinking_orb.dart';

class TypingIndicator extends StatelessWidget {
  const TypingIndicator({super.key, this.color, this.state = OrbState.breathing});

  final Color? color;

  final OrbState state;

  @override
  Widget build(BuildContext context) {
    final color = this.color;
    return ThinkingOrb(
      state: state,
      size: OrbSize.px20,
      ink: color == null ? const OrbInk.theme() : OrbInk.tint(color),
    );
  }
}
