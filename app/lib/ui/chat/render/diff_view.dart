// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/theme.dart';
import 'code_grid.dart';
import 'code_viewport.dart';

enum DiffLineKind { hunk, add, del, context, meta }

class DiffLine {
  const DiffLine(this.kind, this.text);
  final DiffLineKind kind;
  final String text;
}

bool looksLikeUnifiedDiff(String text) {
  if (text.contains(RegExp(r'^@@ -\d', multiLine: true))) return true;
  if (!text.contains(RegExp(r'^(---|\+\+\+) ', multiLine: true))) return false;
  var add = 0;
  var del = 0;
  for (final line in text.split('\n')) {
    if (line.startsWith('+') && !line.startsWith('+++')) add++;
    if (line.startsWith('-') && !line.startsWith('---')) del++;
  }
  return add + del >= 1;
}

List<DiffLine> parseUnifiedDiff(String text) {
  final lines = <DiffLine>[];
  for (final raw in text.split('\n')) {
    final kind = raw.startsWith('@@')
        ? DiffLineKind.hunk
        : raw.startsWith('+++') || raw.startsWith('---') || raw.startsWith('diff ') || raw.startsWith('index ')
        ? DiffLineKind.meta
        : raw.startsWith('+')
        ? DiffLineKind.add
        : raw.startsWith('-')
        ? DiffLineKind.del
        : DiffLineKind.context;
    lines.add(DiffLine(kind, raw));
  }
  while (lines.isNotEmpty && lines.last.kind == DiffLineKind.context && lines.last.text.isEmpty) {
    lines.removeLast();
  }
  return lines;
}

List<DiffLine> computeLineDiff(String oldText, String newText) {
  final a = oldText.isEmpty ? <String>[] : oldText.split('\n');
  final b = newText.isEmpty ? <String>[] : newText.split('\n');
  if (a.length * b.length > 400 * 400) {
    return [
      for (final line in a) DiffLine(DiffLineKind.del, '-$line'),
      for (final line in b) DiffLine(DiffLineKind.add, '+$line'),
    ];
  }
  final dp = List.generate(a.length + 1, (_) => List<int>.filled(b.length + 1, 0));
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      dp[i][j] = a[i] == b[j] ? dp[i + 1][j + 1] + 1 : math.max(dp[i + 1][j], dp[i][j + 1]);
    }
  }
  final lines = <DiffLine>[];
  var i = 0;
  var j = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      lines.add(DiffLine(DiffLineKind.context, ' ${a[i]}'));
      i++;
      j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      lines.add(DiffLine(DiffLineKind.del, '-${a[i]}'));
      i++;
    } else {
      lines.add(DiffLine(DiffLineKind.add, '+${b[j]}'));
      j++;
    }
  }
  while (i < a.length) {
    lines.add(DiffLine(DiffLineKind.del, '-${a[i]}'));
    i++;
  }
  while (j < b.length) {
    lines.add(DiffLine(DiffLineKind.add, '+${b[j]}'));
    j++;
  }
  return lines;
}

({int added, int removed}) diffStats(List<DiffLine> lines) {
  var added = 0;
  var removed = 0;
  for (final line in lines) {
    if (line.kind == DiffLineKind.add) added++;
    if (line.kind == DiffLineKind.del) removed++;
  }
  return (added: added, removed: removed);
}

class DiffView extends StatefulWidget {
  const DiffView({super.key, this.diffText, this.lines, this.maxHeight, this.sectionBuilder})
    : assert(diffText != null || lines != null);

  final String? diffText;
  final List<DiffLine>? lines;
  final double? maxHeight;

  final CodeSectionBuilder? sectionBuilder;

  @override
  State<DiffView> createState() => _DiffViewState();
}

class _DiffViewState extends State<DiffView> {
  bool _wrap = false;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final hasWallpaper = DshSurfaces.maybeOf(context)?.hasWallpaper ?? false;
    final toggle = CodeWrapButton(
      wrap: _wrap,
      compact: widget.sectionBuilder != null,
      onPressed: () => setState(() => _wrap = !_wrap),
    );
    final content = DiffLines(
      lines: widget.lines ?? parseUnifiedDiff(widget.diffText!),
      style: AppType.mono(size: 12, height: 1.5),
      wrap: _wrap,
      embedded: widget.sectionBuilder != null,
      maxHeight: widget.maxHeight,
    );
    if (widget.sectionBuilder case final section?) return section(content, toggle);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Align(alignment: AlignmentDirectional.centerEnd, child: toggle),
        content,
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: hasWallpaper ? dsh.codeWellBg.withValues(alpha: 0.72) : dsh.codeWellBg,
          shape: RoundedSuperellipseBorder(
            borderRadius: AppShape.radiusMd,
            side: BorderSide(
              color: hasWallpaper ? dsh.codeWellBorder.withValues(alpha: 0.55) : dsh.codeWellBorder,
              width: 0.5,
            ),
          ),
        ),
        child: Squircle.clip(radius: AppShape.md, child: body),
      ),
    );
  }
}

class DiffLines extends StatelessWidget {
  const DiffLines({
    super.key,
    required this.lines,
    required this.style,
    required this.wrap,
    this.maxHeight,
    this.embedded = false,
  });

  final List<DiffLine> lines;
  final double? maxHeight;
  final bool embedded;
  final TextStyle style;
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final colors = Theme.of(context).colorScheme;
    final hasWallpaper = DshSurfaces.maybeOf(context)?.hasWallpaper ?? false;
    Widget row(String text, DiffLineKind kind) {
      final (bg, fg) = switch (kind) {
        DiffLineKind.add => (hasWallpaper ? dsh.diffAddBg.withValues(alpha: 0.78) : dsh.diffAddBg, dsh.diffAddFg),
        DiffLineKind.del => (hasWallpaper ? dsh.diffDelBg.withValues(alpha: 0.78) : dsh.diffDelBg, dsh.diffDelFg),
        DiffLineKind.hunk => (
          hasWallpaper ? dsh.codeWellHeader.withValues(alpha: 0.72) : dsh.codeWellHeader,
          dsh.diffHunkFg,
        ),
        DiffLineKind.meta => (null, colors.onSurfaceVariant),
        DiffLineKind.context => (null, dsh.codeWellFg),
      };
      return Container(
        color: bg,
        padding: EdgeInsets.symmetric(horizontal: embedded ? 12 : 16),
        child: Text.rich(
          codeGrid(context, TextSpan(text: text.isEmpty ? ' ' : text), style),
          style: style.copyWith(color: fg),
          softWrap: wrap,
        ),
      );
    }

    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: embedded ? 4 : 12),
        for (final line in lines) row(line.text, line.kind),
        const SizedBox(height: 12),
      ],
    );
    return CodeViewport(wrap: wrap, fillWidth: true, maxHeight: maxHeight, child: column);
  }
}
