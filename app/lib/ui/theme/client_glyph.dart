import 'package:flutter/material.dart';

import 'typography.dart';

class ClientGlyph extends StatelessWidget {
  const ClientGlyph(this.glyph, {super.key, required this.size, required this.color});

  final String glyph;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: size,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          glyph,
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: TextStyle(fontFamily: AppType.symbols, fontSize: size, height: 1, color: color),
        ),
      ),
    ),
  );
}
