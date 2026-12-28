import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:val_latex_flutter/val_latex_flutter.dart';

import '../../theme/theme.dart';
import 'formula_preview.dart';
import 'table_syntax.dart';

const mathScale = 1.2;

abstract final class MarkdownMath {
  static InlineSpan inline(InlineLatexBuildDetails details) =>
      details.asWidgetSpan(MathFormula(tex: tableFormulaSource(details.tex), style: details.style));

  static Widget block(BlockLatexBuildDetails details) =>
      MathFormula(tex: tableFormulaSource(details.tex), style: details.style, display: true);
}

class MathFormula extends StatelessWidget {
  const MathFormula({super.key, required this.tex, required this.style, this.display = false, this.source});

  final String tex;
  final String? source;

  final TextStyle style;
  final bool display;

  @override
  Widget build(BuildContext context) {
    final fontSize = style.fontSize ?? 16;
    final color = style.color ?? Theme.of(context).colorScheme.onSurface;
    final bold = (style.fontWeight?.value ?? 400) >= 600;
    Widget math = Math.tex(
      bold ? '\\boldsymbol{$tex}' : tex,
      displayMode: display,
      block: false,
      wrap: false,
      overflow: MathOverflow.visible,
      textStyle: TextStyle(fontSize: fontSize * mathScale, color: color),
      parseOptions: const ParseOptions(strict: Strict.ignore, streaming: false),
      onError: (context, _) => MathSource(source: tex, style: style, display: display),
    );
    final inTable = context.findAncestorWidgetOfExactType<Table>() != null;
    if (inTable) {
      math = FittedBox(fit: BoxFit.scaleDown, child: math);
    }
    if (display) {
      math = _BottomBaseline(
        child: Center(
          child: inTable ? math : SingleChildScrollView(scrollDirection: Axis.horizontal, child: math),
        ),
      );
      math = Padding(
        padding: EdgeInsets.symmetric(vertical: fontSize * 0.25),
        child: math,
      );
    }
    return MouseRegion(
      cursor: SystemMouseCursors.zoomIn,
      child: GestureDetector(
        onTap: () => showFormulaPreview(context, tex, source: source),
        child: math,
      ),
    );
  }
}

class MathSource extends StatelessWidget {
  const MathSource({super.key, required this.source, required this.style, this.display = true, this.trailing});

  final String source;
  final TextStyle style;
  final bool display;

  final InlineSpan? trailing;

  @override
  Widget build(BuildContext context) {
    final muted = DshColors.of(context).textTertiary;
    final mono = AppType.mono(size: (style.fontSize ?? 16) * 0.875, color: muted, height: display ? 1.55 : 1.3);
    final text = Text.rich(
      TextSpan(text: source.trim(), children: [?trailing]),
      style: mono,
    );
    if (!display) return text;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: (style.fontSize ?? 16) * 0.25),
      child: text,
    );
  }
}

class _BottomBaseline extends SingleChildRenderObjectWidget {
  const _BottomBaseline({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBottomBaseline();
}

class _RenderBottomBaseline extends RenderProxyBox {
  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline baseline) => getDryLayout(constraints).height;

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => size.height;
}
