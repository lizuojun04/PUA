import 'package:flutter/material.dart';

import '../../theme/theme.dart';
import '../media/media_viewer.dart' show openGalleryPictures;
import 'dsh_ui_blocks.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_plugin_styles.dart';
import 'dsh_ui_style.dart';
import 'dsh_ui_widgets.dart';

class DshUiDialectCard extends StatelessWidget {
  const DshUiDialectCard({super.key, required this.view, this.animate = false});

  final DshUiView view;

  final bool animate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final surface = Color(0xFF000000 | DshUiPluginPalette.surface.at(dark));
    final ink = Color(0xFF000000 | DshUiPluginPalette.ink.at(dark));
    final edge = Color(0xFF000000 | DshUiPluginPalette.muted.at(dark)).withValues(alpha: 0.18);
    return DecoratedBox(
      key: const ValueKey('dsh-ui-dialect-card'),
      decoration: ShapeDecoration(
        color: surface,
        shape: Squircle.border(AppShape.lg, side: BorderSide(color: edge)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(DshUiMetrics.cardPadding),
        child: DshUiPluginScope(
          animate: animate,
          child: DshUiPictureViewer(
            open: openGalleryPictures,
            child: DshUiPluginStyles(
              view: view,
              boundary: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (view.title case final title?) ...[
                    Semantics(
                      header: true,
                      child: Text(title, style: theme.textTheme.titleMedium?.copyWith(color: ink)),
                    ),
                    const SizedBox(height: 12),
                  ],
                  DshUiNodeView(node: view.root),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
