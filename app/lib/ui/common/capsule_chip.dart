import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import 'pressable.dart';

class CapsuleChoiceChip extends StatelessWidget {
  const CapsuleChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return Pressable(
      behavior: HitTestBehavior.translucent,
      child: Theme(
        data: dark ? theme.copyWith(canvasColor: Colors.transparent) : theme,
        child: ChoiceChip(
          label: Text(label),
          avatar: icon == null ? null : Icon(icon, size: 14, color: selected ? scheme.surface : scheme.primary),
          selected: selected,
          showCheckmark: false,
          onSelected: (_) => Feel.unlessFelt(onSelected, Haptic.tick),
          shape: const StadiumBorder(),
          side: BorderSide.none,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          backgroundColor: dark ? Colors.white.withValues(alpha: 0.07) : scheme.onSurface.withValues(alpha: 0.05),
          selectedColor: scheme.onSurface,
          labelStyle: theme.textTheme.labelLarge?.copyWith(
            fontSize: 13,
            color: selected ? scheme.surface : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
