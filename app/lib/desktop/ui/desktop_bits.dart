import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/theme/theme.dart';
import 'right_click.dart';

Color desktopHoverFill(BuildContext context, {bool pressed = false}) =>
    Theme.of(context).colorScheme.onSurface.withValues(alpha: pressed ? 0.08 : 0.045);

Color desktopWell(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return scheme.onSurface.withValues(alpha: scheme.brightness == Brightness.dark ? 0.06 : 0.045);
}

Color desktopFocusRing(BuildContext context) => Theme.of(context).colorScheme.primary.withValues(alpha: 0.55);

class DesktopHover extends StatefulWidget {
  const DesktopHover({
    super.key,
    required this.child,
    this.onTap,
    this.onSecondary,
    this.semanticLabel,
    this.selected = false,
    this.borderRadius = AppShape.radiusSm,
    this.rest,
    this.border,
    this.hoverBorder,
    this.cursor,
  });

  final Widget child;
  final VoidCallback? onTap;

  final void Function(Offset global)? onSecondary;
  final String? semanticLabel;
  final bool selected;
  final BorderRadius borderRadius;

  final Color? rest;

  final BorderSide? border;

  final BorderSide? hoverBorder;

  final MouseCursor? cursor;

  @override
  State<DesktopHover> createState() => _DesktopHoverState();
}

class _DesktopHoverState extends State<DesktopHover> {
  bool _hover = false;
  bool _down = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final rest = widget.rest ?? Colors.transparent;
    final fill = !enabled || widget.selected
        ? rest
        : _down
        ? Color.alphaBlend(desktopHoverFill(context, pressed: true), rest)
        : _hover
        ? Color.alphaBlend(desktopHoverFill(context), rest)
        : rest;
    final side = _focus
        ? BorderSide(color: desktopFocusRing(context), width: 1.5, strokeAlign: BorderSide.strokeAlignOutside)
        : (enabled && !widget.selected && (_hover || _down) ? widget.hoverBorder : null) ?? widget.border;
    final surface = Semantics(
      button: enabled,
      selected: widget.selected,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: widget.cursor ?? (enabled ? SystemMouseCursors.click : MouseCursor.defer),
        onShowHoverHighlight: (value) => setState(() => _hover = value),
        onShowFocusHighlight: (value) => setState(() => _focus = value),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap?.call())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => setState(() => _down = true) : null,
          onTapCancel: () => setState(() => _down = false),
          onTap: enabled
              ? () {
                  setState(() => _down = false);
                  widget.onTap!();
                }
              : null,
          onSecondaryTapUp: widget.onSecondary == null ? null : (d) => widget.onSecondary!(d.globalPosition),
          child: RepaintBoundary(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: fill,
                borderRadius: widget.borderRadius,
                border: side == null ? null : Border.fromBorderSide(side),
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
    return widget.onSecondary == null ? surface : TakesRightClick(child: surface);
  }
}

class DesktopKey extends StatelessWidget {
  const DesktopKey({super.key, required this.icon, required this.tooltip, required this.onPressed, this.size = 28});

  static const double defaultSize = 28;

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    waitDuration: const Duration(milliseconds: 500),
    child: DesktopHover(
      onTap: onPressed,
      semanticLabel: tooltip,
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(
        dimension: size,
        child: Icon(icon, size: 17, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}

class KeyCaps extends StatelessWidget {
  const KeyCaps(this.keys, {super.key});

  final String keys;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final hairline = DshSurfaces.maybeOf(context)?.card.hairline ?? colors.textTertiary.withValues(alpha: 0.28);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
      decoration: BoxDecoration(
        color: dark ? Colors.white.withValues(alpha: 0.055) : Colors.white.withValues(alpha: 0.58),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: hairline, width: 0.5),
      ),
      child: Text(
        keys,
        style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: colors.textTertiary, fontSize: 10.5)),
      ),
    );
  }
}

KeyEventResult desktopNewLine(FocusNode node, KeyEvent event) {
  if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
  final key = event.logicalKey;
  if (key != LogicalKeyboardKey.enter && key != LogicalKeyboardKey.numpadEnter) return KeyEventResult.ignored;
  if (!HardwareKeyboard.instance.isShiftPressed) return KeyEventResult.ignored;
  final editable = FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>();
  if (editable == null || editable.widget.maxLines == 1 || editable.widget.readOnly) return KeyEventResult.ignored;
  final value = editable.textEditingValue;
  if (value.composing.isValid && !value.composing.isCollapsed) return KeyEventResult.ignored;
  final selection = value.selection.isValid ? value.selection : TextSelection.collapsed(offset: value.text.length);
  editable.userUpdateTextEditingValue(
    value
        .replaced(selection, '\n')
        .copyWith(
          selection: TextSelection.collapsed(offset: selection.start + 1),
          composing: TextRange.empty,
        ),
    SelectionChangedCause.keyboard,
  );
  return KeyEventResult.handled;
}

bool desktopImeComposing() {
  final editable = FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>();
  final composing = editable?.textEditingValue.composing;
  return composing != null && composing.isValid && !composing.isCollapsed;
}
