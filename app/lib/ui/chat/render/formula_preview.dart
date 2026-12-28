import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:val_latex_flutter/val_latex_flutter.dart';

import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

Future<void> showFormulaPreview(BuildContext context, String tex, {String? source}) =>
    showDialog<void>(context: context, builder: (_) => _FormulaPreview(tex, source ?? tex));

class _FormulaPreview extends StatefulWidget {
  const _FormulaPreview(this.tex, this.source);
  final String tex;
  final String source;

  @override
  State<_FormulaPreview> createState() => _FormulaPreviewState();
}

class _FormulaPreviewState extends State<_FormulaPreview> {
  final transform = TransformationController();
  bool source = false;
  bool copied = false;

  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  void zoom(double step) {
    final current = transform.value.getMaxScaleOnAxis();
    final scale = (current * step).clamp(0.5, 12.0) / current;
    transform.value = transform.value.clone()..scaleByDouble(scale, scale, scale, 1);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final code = SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: SelectableText(widget.source, style: AppType.mono(size: 16, color: colors.onSurface)),
    );
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 650),
        child: Column(
          children: [
            Row(
              children: [
                const SizedBox(width: 18),
                const Expanded(child: Text('LaTeX')),
                IconButton(
                  tooltip: source ? l.viewSharePreview : l.viewShowSource,
                  icon: Icon(source ? AppIcons.image : AppIcons.code),
                  onPressed: () => setState(() => source = !source),
                ),
                IconButton(
                  tooltip: copied ? l.commonCopied : l.commonCopy,
                  icon: Icon(copied ? AppIcons.done : AppIcons.copy),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: widget.source));
                    if (mounted) setState(() => copied = true);
                  },
                ),
                IconButton(
                  tooltip: l.commonClose,
                  icon: const Icon(AppIcons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const Divider(height: 1),
            Expanded(
              child: source
                  ? Center(child: code)
                  : InteractiveViewer(
                      transformationController: transform,
                      minScale: .5,
                      maxScale: 12,
                      alignment: Alignment.center,
                      boundaryMargin: const EdgeInsets.all(double.infinity),
                      child: SizedBox.expand(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Math.tex(
                              widget.tex,
                              displayMode: true,
                              block: false,
                              wrap: false,
                              textStyle: TextStyle(color: colors.onSurface, fontSize: 40),
                              parseOptions: const ParseOptions(strict: Strict.ignore, streaming: false),
                              onError: (_, _) =>
                                  Text(widget.tex, style: AppType.mono(size: 20, color: colors.onSurface)),
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
            if (!source)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: l.workspacePdfZoomOut,
                    onPressed: () => zoom(.8),
                    icon: const Icon(AppIcons.remove),
                  ),
                  IconButton(
                    tooltip: l.workspacePdfFit,
                    onPressed: () => transform.value = Matrix4.identity(),
                    icon: const Icon(AppIcons.fullscreen),
                  ),
                  IconButton(
                    tooltip: l.workspacePdfZoomIn,
                    onPressed: () => zoom(1.25),
                    icon: const Icon(AppIcons.add),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
