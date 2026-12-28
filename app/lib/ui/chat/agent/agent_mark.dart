import 'package:flutter/material.dart';

import '../../theme/theme.dart';
import '../empty_actions.dart' show quietCardRim, quietChipFill;

({String asset, bool mono})? agentMarkOf(String id, {String label = ''}) {
  final name = switch (id) {
    AgentMark.dshId || 'acp:dsh' => 'dsh',
    'claude' => 'claude',
    'codex' => 'codex',
    'acp:agy' => 'antigravity',
    'acp:opencode' => 'opencode',
    'acp:pi' => 'pi',
    'acp:kimi' => 'kimi',
    'acp:zcode' => 'zcode',
    _ when label.trim().toLowerCase() == 'goose' => 'goose',
    _ => null,
  };
  if (name == null) return null;
  return (asset: 'assets/agents/$name.png', mono: const {'opencode', 'pi', 'goose'}.contains(name));
}

class AgentMark extends StatelessWidget {
  const AgentMark({super.key, required String this.id, required String this.label, this.size = 30, this.quiet = false})
    : icon = null;

  const AgentMark.dsh({super.key, this.size = 30, this.quiet = false}) : id = dshId, label = null, icon = null;

  const AgentMark.icon(IconData this.icon, {super.key, this.size = 30, this.quiet = false}) : id = null, label = null;

  static const dshId = 'dsh';

  final String? id;
  final String? label;
  final IconData? icon;
  final double size;

  final bool quiet;

  static String lettersFor(String label) => switch (label.replaceAll(RegExp(r'[^A-Za-z]'), '')) {
    '' => label.trim().isEmpty ? '?' : label.trim().characters.first,
    final latin => latin.padRight(2).substring(0, 2).trim().toUpperCase(),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final themeStyle = DshThemeStyle.of(context);
    final radius = size * 0.3;
    final side = quiet
        ? BorderSide(color: quietCardRim(theme), width: 0.5)
        : BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5), width: 0.5);
    final mark = id == null ? null : agentMarkOf(id!, label: label ?? '');
    final glyph = theme.clientStyle.icons?.agents[id];
    final Widget child;
    if (icon != null) {
      child = Icon(icon, size: size * 0.57, color: scheme.onSurfaceVariant);
    } else if (glyph != null) {
      child = ClientGlyph(glyph, size: size * 0.74, color: scheme.onSurface);
    } else if (mark != null) {
      child = Image.asset(
        mark.asset,
        width: size * 0.74,
        height: size * 0.74,
        filterQuality: FilterQuality.medium,
        color: mark.mono ? scheme.onSurface : null,
        colorBlendMode: mark.mono ? BlendMode.srcIn : null,
        excludeFromSemantics: true,
      );
    } else {
      final letters = lettersFor(label ?? '');
      child = Text(
        letters,
        textScaler: TextScaler.noScaling,
        style: AppType.tabular(
          theme.textTheme.labelMedium!.copyWith(
            fontSize: size * (letters.length > 1 ? 0.4 : 0.46),
            height: 1,
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
        ),
      );
    }
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: quiet ? quietChipFill(theme) : scheme.surfaceContainerHighest,
          shape: themeStyle.pack == null
              ? Squircle.border(radius, side: side)
              : themeStyle.shapeFor(BorderRadius.all(Radius.circular(themeStyle.scaleRadius(radius))), side),
        ),
        child: SizedBox.square(
          dimension: size,
          child: Center(child: child),
        ),
      ),
    );
  }
}

class AgentGlyph extends StatelessWidget {
  const AgentGlyph({super.key, required this.id, required this.label, this.size = 16, this.color});

  final String id;
  final String label;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = color ?? theme.colorScheme.onSurface;
    final glyph = theme.clientStyle.icons?.agents[id];
    if (glyph != null) return ClientGlyph(glyph, size: size, color: ink);
    final mark = agentMarkOf(id, label: label);
    if (mark == null) {
      return Text(
        AgentMark.lettersFor(label),
        textScaler: TextScaler.noScaling,
        style: theme.textTheme.labelMedium?.copyWith(
          fontSize: size * 0.72,
          height: 1,
          color: ink,
          fontWeight: FontWeight.w600,
        ),
      );
    }
    return Image.asset(
      mark.asset,
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      color: mark.mono ? ink : null,
      colorBlendMode: mark.mono ? BlendMode.srcIn : null,
      excludeFromSemantics: true,
    );
  }
}
