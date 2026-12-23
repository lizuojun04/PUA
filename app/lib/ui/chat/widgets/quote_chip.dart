import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/composer_quote.dart';
import '../../common/expand_reveal.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../secret_mask.dart';

class QuoteChip extends StatelessWidget {
  const QuoteChip({super.key, required this.quote, required this.onRemove});

  final String quote;
  final VoidCallback onRemove;

  static const minHeight = 32.0;

  static const glyph = 16.0;

  static const glyphInset = (minHeight - glyph) / 2;

  static TextStyle? _style(BuildContext context) =>
      Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.3);

  static double heightOf(BuildContext context) {
    final style = _style(context);
    final line = MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 14) * (style?.height ?? 1.3);
    return math.max(minHeight, line + 12);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = DshColors.of(context).textTertiary;
    final height = heightOf(context);
    final line = quoteLine(maskSecrets(quote, mark: '•'));
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: l10n.chatQuoteSemantics(line),
      child: DecoratedBox(
        decoration: ShapeDecoration(color: colors.onSurface.withValues(alpha: 0.05), shape: const StadiumBorder()),
        child: SizedBox(
          height: height,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: height,
                child: Center(
                  child: ExcludeSemantics(
                    child: Icon(AppIcons.quote, size: glyph, color: muted),
                  ),
                ),
              ),
              Flexible(
                child: ExcludeSemantics(
                  child: Text(
                    line,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: _style(context),
                  ),
                ),
              ),
              Semantics(
                container: true,
                button: true,
                label: l10n.chatRemoveQuote,
                child: GestureDetector(
                  onTap: onRemove,
                  behavior: HitTestBehavior.opaque,
                  child: SizedBox.square(
                    dimension: height,
                    child: Center(
                      child: Icon(AppIcons.close, size: glyph, color: colors.onSurfaceVariant),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ComposerTrayStack extends StatelessWidget {
  const ComposerTrayStack({super.key, this.quote, this.attachments});

  final Widget? quote;
  final Widget? attachments;

  static const quoteTop = 4.0;

  static const quoteGap = 4.0;

  static Widget? maybe({Widget? quote, Widget? attachments}) =>
      quote == null && attachments == null ? null : ComposerTrayStack(quote: quote, attachments: attachments);

  @override
  Widget build(BuildContext context) {
    final both = quote != null && attachments != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExpandReveal(
          open: quote != null,
          child: Padding(
            padding: const EdgeInsets.only(top: ComposerTrayStack.quoteTop),
            child: Align(alignment: Alignment.centerLeft, child: ClosingTrayChild(quote)),
          ),
        ),
        AnimatedPadding(
          duration: AppMotion.of(context, AppMotion.collapse),
          curve: AppMotion.collapseCurve,
          padding: EdgeInsets.only(top: both ? ComposerTrayStack.quoteGap : 0),
          child: ExpandReveal(open: attachments != null, child: ClosingTrayChild(attachments)),
        ),
      ],
    );
  }
}

class ClosingTrayChild extends StatefulWidget {
  const ClosingTrayChild(this.child, {super.key});

  final Widget? child;

  @override
  State<ClosingTrayChild> createState() => _ClosingTrayChildState();
}

class _ClosingTrayChildState extends State<ClosingTrayChild> {
  Widget _last = const SizedBox.shrink();

  @override
  Widget build(BuildContext context) => _last = widget.child ?? _last;
}

class BubbleQuote extends StatelessWidget {
  const BubbleQuote(this.quote, {super.key, this.color});

  final String quote;

  final Color? color;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final surfaces = DshSurfaces.of(context);
    final ink = color;
    final style = AppType.chatBody(
      context,
      scale: 14 / 16,
      color: ink == null ? theme.colorScheme.onSurfaceVariant : ink.withValues(alpha: 0.85),
    );
    return Semantics(
      label: l10n.chatQuoteSemantics(quoteLine(quote)),
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: (ink ?? surfaces.onUserBubble).withValues(alpha: ink == null ? 0.25 : 0.45),
              width: 2,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Text(quoteLine(quote), maxLines: 2, overflow: TextOverflow.ellipsis, style: style),
        ),
      ),
    );
  }
}
