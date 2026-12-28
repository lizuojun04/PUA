// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:re_highlight/languages/bash.dart';
import 'package:re_highlight/languages/c.dart';
import 'package:re_highlight/languages/clojure.dart';
import 'package:re_highlight/languages/cmake.dart';
import 'package:re_highlight/languages/cpp.dart';
import 'package:re_highlight/languages/csharp.dart';
import 'package:re_highlight/languages/css.dart';
import 'package:re_highlight/languages/dart.dart';
import 'package:re_highlight/languages/diff.dart';
import 'package:re_highlight/languages/dockerfile.dart';
import 'package:re_highlight/languages/dos.dart';
import 'package:re_highlight/languages/elixir.dart';
import 'package:re_highlight/languages/erlang.dart';
import 'package:re_highlight/languages/fsharp.dart';
import 'package:re_highlight/languages/go.dart';
import 'package:re_highlight/languages/gradle.dart';
import 'package:re_highlight/languages/graphql.dart';
import 'package:re_highlight/languages/groovy.dart';
import 'package:re_highlight/languages/haskell.dart';
import 'package:re_highlight/languages/http.dart';
import 'package:re_highlight/languages/ini.dart';
import 'package:re_highlight/languages/java.dart';
import 'package:re_highlight/languages/javascript.dart';
import 'package:re_highlight/languages/json.dart';
import 'package:re_highlight/languages/julia.dart';
import 'package:re_highlight/languages/kotlin.dart';
import 'package:re_highlight/languages/latex.dart';
import 'package:re_highlight/languages/less.dart';
import 'package:re_highlight/languages/lua.dart';
import 'package:re_highlight/languages/makefile.dart';
import 'package:re_highlight/languages/markdown.dart';
import 'package:re_highlight/languages/matlab.dart';
import 'package:re_highlight/languages/nginx.dart';
import 'package:re_highlight/languages/nix.dart';
import 'package:re_highlight/languages/objectivec.dart';
import 'package:re_highlight/languages/ocaml.dart';
import 'package:re_highlight/languages/perl.dart';
import 'package:re_highlight/languages/php.dart';
import 'package:re_highlight/languages/powershell.dart';
import 'package:re_highlight/languages/properties.dart';
import 'package:re_highlight/languages/protobuf.dart';
import 'package:re_highlight/languages/python.dart';
import 'package:re_highlight/languages/r.dart';
import 'package:re_highlight/languages/ruby.dart';
import 'package:re_highlight/languages/rust.dart';
import 'package:re_highlight/languages/scala.dart';
import 'package:re_highlight/languages/scss.dart';
import 'package:re_highlight/languages/shell.dart';
import 'package:re_highlight/languages/sql.dart';
import 'package:re_highlight/languages/swift.dart';
import 'package:re_highlight/languages/typescript.dart';
import 'package:re_highlight/languages/verilog.dart';
import 'package:re_highlight/languages/vim.dart';
import 'package:re_highlight/languages/vue.dart';
import 'package:re_highlight/languages/xml.dart';
import 'package:re_highlight/languages/yaml.dart';
import 'package:re_highlight/re_highlight.dart';

import '../../../feel/feel.dart';
import '../../../desktop/platform.dart';
import '../../../l10n/l10n.dart';
import '../../common/fluid_bits.dart';
import '../../common/smooth_size.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'code_grid.dart';
import 'code_language.dart';
import 'code_viewport.dart';
import 'diff_view.dart' show DiffLines, parseUnifiedDiff;
import 'markdown_blocks.dart' show MarkdownReplyScope;
import 'markdown_fence_table.dart';
import 'mermaid_preview.dart';

const _kHighlightMaxChars = 20000;

final Highlight _hl = Highlight()
  ..registerLanguages({
    'bash': langBash,
    'c': langC,
    'clojure': langClojure,
    'cmake': langCmake,
    'cpp': langCpp,
    'csharp': langCsharp,
    'css': langCss,
    'dart': langDart.copyWith(
      Mode(
        contains: <Mode>[
          ...langDart.contains as List<Mode>,
          Mode(scope: 'type', begin: r'\b_?[A-Z]\w*\b'),
          Mode(
            scope: 'title.function',
            begin: r'\b(?!(?:if|for|while|switch|catch|assert|return|await)\b)[a-z_]\w*(?=\()',
          ),
          Mode(scope: 'operator', begin: r'[?.:=+*!<>%&|~-]+|/(?![/*])'),
        ],
      ),
    ),
    'diff': langDiff,
    'dockerfile': langDockerfile,
    'dos': langDos,
    'elixir': langElixir,
    'erlang': langErlang,
    'fsharp': langFsharp,
    'go': langGo,
    'gradle': langGradle,
    'graphql': langGraphql,
    'groovy': langGroovy,
    'haskell': langHaskell,
    'http': langHttp,
    'ini': langIni,
    'java': langJava,
    'javascript': langJavascript,
    'json': langJson,
    'julia': langJulia,
    'kotlin': langKotlin,
    'latex': langLatex,
    'less': langLess,
    'lua': langLua,
    'makefile': langMakefile,
    'markdown': langMarkdown,
    'matlab': langMatlab,
    'nginx': langNginx,
    'nix': langNix,
    'objectivec': langObjectivec,
    'ocaml': langOcaml,
    'perl': langPerl,
    'php': langPhp,
    'powershell': langPowershell,
    'properties': langProperties,
    'protobuf': langProtobuf,
    'python': langPython,
    'r': langR,
    'ruby': langRuby,
    'rust': langRust,
    'scala': langScala,
    'scss': langScss,
    'shell': langShell,
    'sql': langSql,
    'swift': langSwift,
    'typescript': langTypescript,
    'verilog': langVerilog,
    'vim': langVim,
    'vue': langVue,
    'xml': langXml,
    'yaml': langYaml,
  });

const _aliases = <String, String>{
  'js': 'javascript',
  'jsx': 'javascript',
  'mjs': 'javascript',
  'cjs': 'javascript',
  'node': 'javascript',
  'ts': 'typescript',
  'tsx': 'typescript',
  'py': 'python',
  'sh': 'bash',
  'zsh': 'bash',
  'fish': 'bash',
  'console': 'shell',
  'yml': 'yaml',
  'toml': 'ini',
  'html': 'xml',
  'htm': 'xml',
  'svg': 'xml',
  'c++': 'cpp',
  'cc': 'cpp',
  'cxx': 'cpp',
  'h': 'c',
  'hpp': 'cpp',
  'rs': 'rust',
  'kt': 'kotlin',
  'kts': 'kotlin',
  'md': 'markdown',
  'patch': 'diff',
  'rb': 'ruby',
  'docker': 'dockerfile',
  'make': 'makefile',
  'cs': 'csharp',
  'c#': 'csharp',
  'objc': 'objectivec',
  'objective-c': 'objectivec',
  'mm': 'objectivec',
  'pl': 'perl',
  'ps1': 'powershell',
  'pwsh': 'powershell',
  'ps': 'powershell',
  'bat': 'dos',
  'cmd': 'dos',
  'batch': 'dos',
  'tex': 'latex',
  'proto': 'protobuf',
  'gql': 'graphql',
  'hs': 'haskell',
  'ex': 'elixir',
  'exs': 'elixir',
  'erl': 'erlang',
  'fs': 'fsharp',
  'f#': 'fsharp',
  'ml': 'ocaml',
  'jl': 'julia',
  'sass': 'scss',
  'jsonc': 'json',
  'json5': 'json',
  'conf': 'ini',
  'cfg': 'ini',
  'env': 'properties',
  'sv': 'verilog',
  'vimscript': 'vim',
  'jsonl': 'json',
  'psql': 'sql',
  'mysql': 'sql',
  'postgresql': 'sql',
  'sqlite': 'sql',
};

final Set<String> _registeredLanguages = _hl.listLanguages().toSet();
final _topLevel = RegExp(r'^[A-Za-z0-9_]');

String? normalizedLanguage(String? language) => _normalizeLanguage(language);

String? _normalizeLanguage(String? language) {
  if (language == null) return null;
  final lower = language.trim().toLowerCase();
  if (lower.isEmpty) return null;
  final resolved = _aliases[lower] ?? lower;
  return _registeredLanguages.contains(resolved) ? resolved : null;
}

String? languageForPath(String path) {
  final name = path.split('/').last;
  if (name == 'Dockerfile') return 'dockerfile';
  if (name == 'Makefile') return 'makefile';
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return null;
  return _normalizeLanguage(name.substring(dot + 1));
}

TextSpan highlightCode(
  String code,
  String? language,
  Brightness brightness, {
  TextStyle? style,
  AppAccent accent = AppAccent.mist,
  ThemeSyntaxColors? syntax,
}) {
  final base = style ?? AppType.mono();
  final lang = _normalizeLanguage(language);
  if (lang == null) return TextSpan(text: code, style: base);
  final chunks = codeChunks(code);
  if (chunks.length == 1) return _highlightChunk(code, lang, brightness, base, accent, syntax);
  return TextSpan(
    style: base,
    children: [for (final chunk in chunks) _highlightChunk(chunk, lang, brightness, base, accent, syntax)],
  );
}

final _chunkSpans = <(String, String, Brightness, TextStyle, AppAccent, ThemeSyntaxColors?), TextSpan>{};

TextSpan _highlightChunk(
  String code,
  String language,
  Brightness brightness,
  TextStyle base,
  AppAccent accent,
  ThemeSyntaxColors? syntax,
) {
  if (code.length > _kHighlightMaxChars) return TextSpan(text: code, style: base);
  final key = (code, language, brightness, base, accent, syntax);
  final cached = _chunkSpans.remove(key);
  if (cached != null) return _chunkSpans[key] = cached;
  var span = TextSpan(text: code, style: base);
  try {
    final result = _hl.highlight(code: code, language: language);
    final tokens = syntax == tokyoSyntax(brightness)
        ? tokyoHighlightTheme(brightness)
        : dshHighlightTheme(brightness, accent, syntax);
    final renderer = TextSpanRenderer(base, tokens);
    result.render(renderer);
    span = renderer.span ?? span;
  } catch (_) {}
  _chunkSpans[key] = span;
  if (_chunkSpans.length > 64) _chunkSpans.remove(_chunkSpans.keys.first);
  return span;
}

@visibleForTesting
List<String> codeChunks(String code) {
  var startOfLine = 0;
  for (var line = 0; line < 200; line++) {
    final end = code.indexOf('\n', startOfLine);
    if (end < 0 || end + 1 == code.length) return [code];
    startOfLine = end + 1;
  }
  final lines = <String>[];
  for (var at = 0; at < code.length;) {
    final end = code.indexOf('\n', at);
    final next = end < 0 ? code.length : end + 1;
    lines.add(code.substring(at, next));
    at = next;
  }
  final chunks = <String>[];
  var start = 0;
  var comments = 0;
  String? quote;
  for (var line = 0; line < lines.length; line++) {
    final text = lines[line];
    final count = line - start;
    if (count >= 400 ||
        (count >= 200 &&
            comments == 0 &&
            quote == null &&
            lines[line - 1].trim().isEmpty &&
            _topLevel.hasMatch(text))) {
      chunks.add(lines.sublist(start, line).join());
      start = line;
    }
    for (var i = 0; i < text.length;) {
      final open = quote;
      if (comments > 0) {
        if (text.startsWith('/*', i)) {
          comments++;
          i += 2;
        } else if (text.startsWith('*/', i)) {
          comments--;
          i += 2;
        } else {
          i++;
        }
      } else if (open != null) {
        if (text[i] == r'\') {
          i += 2;
        } else if (text.startsWith(open, i)) {
          quote = null;
          i += open.length;
        } else {
          i++;
        }
      } else if (text.startsWith('//', i) || text[i] == '#') {
        break;
      } else if (text.startsWith('/*', i)) {
        comments++;
        i += 2;
      } else if ('"\'`'.contains(text[i])) {
        final mark = text[i];
        quote = text.startsWith(mark * 3, i) ? mark * 3 : mark;
        i += quote.length;
      } else {
        i++;
      }
    }
    if (quote == '"' || quote == "'") quote = null;
  }
  chunks.add(lines.sublist(start).join());
  return chunks;
}

enum CodeBlockMode { code, mermaid, table }

class CodeBlock extends StatefulWidget {
  const CodeBlock({
    super.key,
    required this.code,
    this.language,
    this.mode,
    this.renderedCode,
    this.showLineNumbers = false,
    this.workspace = false,
    this.firstLineNumber = 1,
    this.maxHeight,
    this.sectionBuilder,
    this.replyActions = false,
    this.dense = false,
    this.onPreview,
  });

  final String code;
  final String? language;
  final CodeBlockMode? mode;
  final String? renderedCode;
  final bool showLineNumbers;
  final bool workspace;
  final int firstLineNumber;
  final double? maxHeight;

  final CodeSectionBuilder? sectionBuilder;

  final bool replyActions;

  final bool dense;

  final VoidCallback? onPreview;

  static String trimNewline(String code) => code.endsWith('\n') ? code.substring(0, code.length - 1) : code;

  @override
  State<CodeBlock> createState() => _CodeBlockState();
}

class _CodeBlockState extends State<CodeBlock> {
  TextSpan? _span;

  TextSpan? _shown;
  String? _cachedCode;
  String? _cachedLanguage;
  Brightness? _cachedBrightness;
  Color? _cachedForeground;
  AppAccent? _cachedAccent;
  ThemeSyntaxColors? _cachedSyntax;
  bool? _cachedDense;
  String? _cachedFontFamily;
  double? _cachedFontSize;

  late _CopyButton _copyButton = _CopyButton(copied: false, onTap: _copy);

  bool _wrap = false;
  CodeWrapButton? _wrapButton;

  CodeWrapButton _wrapControl({bool compact = false}) {
    final button = _wrapButton;
    if (button != null && button.wrap == _wrap && button.compact == compact) return button;
    return _wrapButton = CodeWrapButton(
      wrap: _wrap,
      compact: compact,
      onPressed: () {
        Feel.tap();
        setState(() => _wrap = !_wrap);
      },
    );
  }

  static const _highlightEvery = Duration(milliseconds: 250);
  Timer? _cooldown;
  Timer? _copiedReset;

  @override
  void dispose() {
    _cooldown?.cancel();
    _copiedReset?.cancel();
    super.dispose();
  }

  void _cooled() {
    _cooldown = null;
    if (mounted && !identical(_shown, _span)) setState(() {});
  }

  bool get _mermaid =>
      widget.mode == null ? widget.language?.trim().toLowerCase() == 'mermaid' : widget.mode == CodeBlockMode.mermaid;

  String get _source => CodeBlock.trimNewline(widget.code);

  void _setCopied(bool copied) => setState(() => _copyButton = _CopyButton(copied: copied, onTap: _copy));

  void _copy() {
    Clipboard.setData(ClipboardData(text: _source));
    Feel.tap();
    _setCopied(true);
    _copiedReset?.cancel();
    _copiedReset = Timer(const Duration(milliseconds: 1200), () {
      _copiedReset = null;
      if (mounted) _setCopied(false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final brightness = Theme.of(context).brightness;
    final surfaces = DshSurfaces.of(context);
    final accent = surfaces.accent;
    final hasWallpaper = surfaces.hasWallpaper;
    final code = widget.renderedCode ?? _source;
    final themeStyle = DshThemeStyle.of(context);
    final tokyo = widget.workspace || (isDesktop && themeStyle.syntax == null);
    final syntax = tokyo ? tokyoSyntax(brightness) : themeStyle.syntax;
    final foreground = theme.clientStyle.colors['code'] ?? (tokyo ? tokyoForeground(brightness) : dsh.codeWellFg);
    final baseStyle = widget.dense ? AppType.monoSmall(color: foreground) : AppType.mono(color: foreground);
    final style = isDesktop
        ? baseStyle.copyWith(letterSpacing: 0)
        : themeStyle.pack == null
        ? baseStyle
        : themeStyle.codeTextStyle(baseStyle);

    final table = widget.mode == CodeBlockMode.table;
    final diff = !widget.showLineNumbers && normalizedLanguage(widget.language) == 'diff';
    final previous = _cachedCode;
    final sameLook =
        _span != null &&
        _cachedLanguage == widget.language &&
        _cachedBrightness == brightness &&
        _cachedForeground == foreground &&
        _cachedAccent == accent &&
        _cachedSyntax == syntax &&
        _cachedDense == widget.dense &&
        _cachedFontFamily == style.fontFamily &&
        _cachedFontSize == style.fontSize;
    if (table || diff) {
      _span = _shown = null;
      _cachedCode = null;
      _cooldown?.cancel();
      _cooldown = null;
    } else if (!sameLook || previous != code) {
      final grows = sameLook && previous != null && code.length > previous.length && code.startsWith(previous);
      if (grows && _cooldown != null) {
        _shown = TextSpan(
          style: style,
          children: [
            _span!,
            TextSpan(text: code.substring(previous.length)),
          ],
        );
      } else {
        final old = grows ? _span : null;
        _span = _shown = highlightCode(code, widget.language, brightness, style: style, accent: accent, syntax: syntax);
        for (final stale in [?old, ?old?.children?.lastOrNull]) {
          if (identical(stale, _span) || (_span!.children?.any((c) => identical(c, stale)) ?? false)) continue;
          _chunkSpans.removeWhere((_, span) => identical(span, stale));
        }
        _cachedCode = code;
        _cachedLanguage = widget.language;
        _cachedBrightness = brightness;
        _cachedForeground = foreground;
        _cachedAccent = accent;
        _cachedSyntax = syntax;
        _cachedDense = widget.dense;
        _cachedFontFamily = style.fontFamily;
        _cachedFontSize = style.fontSize;
        _cooldown?.cancel();
        _cooldown = grows ? Timer(_highlightEvery, _cooled) : null;
      }
    } else if (!identical(_shown, _span)) {
      _shown = _span;
    }

    Widget body;
    if (table) {
      body = MarkdownFenceTable(source: code);
    } else if (diff) {
      body = DiffLines(lines: parseUnifiedDiff(code), style: style, wrap: _wrap, maxHeight: widget.maxHeight);
    } else {
      final source = codeGrid(context, _shown!, style);
      body = widget.showLineNumbers
          ? NumberedCode(
              source: source,
              style: style,
              firstLine: widget.firstLineNumber,
              lineCount: '\n'.allMatches(code).length + 1,
              dense: widget.dense,
              wrap: _wrap,
              maxHeight: widget.maxHeight,
            )
          : CodeViewport(
              wrap: _wrap,
              maxHeight: widget.maxHeight,
              child: Padding(
                padding: widget.dense
                    ? const EdgeInsets.fromLTRB(12, 4, 12, 12)
                    : const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Text.rich(source),
              ),
            );
    }
    if (SelectionContainer.maybeOf(context) == null) {
      body = SelectionArea(selectionControls: glassSelectionControls, child: body);
    }
    if (widget.sectionBuilder case final section?) return section(body, _wrapControl(compact: true));

    final label = widget.language?.trim();
    final codeRadius = themeStyle.pack == null ? AppShape.md : themeStyle.codeRadius;
    final codeBorderRadius = themeStyle.pack == null
        ? AppShape.radiusMd
        : BorderRadius.all(Radius.circular(codeRadius));
    final codeStyle = themeStyle.components.codeBlockStyle;
    final framed =
        themeStyle.pack != null &&
        MarkdownReplyScope.of(context) &&
        (themeStyle.components.assistantStyle == ThemeAssistantStyle.card ||
            themeStyle.components.assistantStyle == ThemeAssistantStyle.quote ||
            themeStyle.components.assistantStyle == ThemeAssistantStyle.glass);
    final wellBg = hasWallpaper ? dsh.codeWellBg.withValues(alpha: 0.72) : dsh.codeWellBg;
    final wellHeader = hasWallpaper ? dsh.codeWellHeader.withValues(alpha: 0.72) : dsh.codeWellHeader;
    final wellBorder = hasWallpaper ? dsh.codeWellBorder.withValues(alpha: 0.55) : dsh.codeWellBorder;
    final boxFill = switch (codeStyle) {
      ThemeCodeBlockStyle.well => wellBg,
      ThemeCodeBlockStyle.outlined when framed => wellBg,
      ThemeCodeBlockStyle.outlined => colors.surface.withValues(alpha: 0.72),
      ThemeCodeBlockStyle.card => surfaces.card.fallbackFill,
    };
    final headerFill = switch (codeStyle) {
      _ when themeStyle.components.codeHeaderStyle == ThemeCodeHeaderStyle.plain => Colors.transparent,
      ThemeCodeBlockStyle.well => wellHeader,
      ThemeCodeBlockStyle.outlined => dsh.codeWellHeader.withValues(alpha: 0.45),
      ThemeCodeBlockStyle.card => dsh.codeWellHeader.withValues(alpha: hasWallpaper ? 0.50 : 0.7),
    };
    final boxBorderColor = codeStyle == ThemeCodeBlockStyle.outlined ? colors.outlineVariant : wellBorder;
    final boxBorderWidth = themeStyle.pack == null
        ? 0.5
        : (codeStyle == ThemeCodeBlockStyle.outlined
              ? themeStyle.borderWidth.clamp(1.0, 2.0)
              : themeStyle.borderWidth.clamp(0.5, 2.0));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: boxFill,
          shape: themeStyle.shapeFor(
            codeBorderRadius,
            framed ? BorderSide.none : BorderSide(color: boxBorderColor, width: boxBorderWidth),
          ),
        ),
        child: themeStyle.clipFor(
          codeRadius,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(
                color: headerFill,
                child: SizedBox(
                  height: math.max(36, _headerButtonHeight(context) + 8),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final scaler = MediaQuery.textScalerOf(context);
                      final compact = constraints.maxWidth < scaler.scale(400);
                      final iconPreview = constraints.maxWidth < scaler.scale(245);
                      return Row(
                        children: [
                          const SizedBox(width: 16),
                          if (_mermaid) ...[
                            if (theme.clientStyle.icons?.code['mermaid'] case final mark?)
                              ClientGlyph(mark.glyph, size: 14, color: mark.color)
                            else
                              Icon(AppIcons.diagram, size: 14, color: colors.onSurfaceVariant),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: _mermaid
                                ? Text(
                                    l10n.chatMermaidChart,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      fontSize: 12,
                                    ),
                                  )
                                : CodeLanguage(
                                    label == null || label.isEmpty ? 'text' : label,
                                    style: isDesktop ? theme.textTheme.labelMedium! : AppType.monoLabel(),
                                    background: headerFill,
                                  ),
                          ),
                          if (widget.replyActions && widget.onPreview != null)
                            _HeaderButton(
                              icon: AppIcons.preview,
                              label: iconPreview ? null : l10n.chatPreview,
                              tooltip: l10n.chatPreview,
                              onTap: widget.onPreview!,
                            ),
                          if (widget.replyActions && _mermaid)
                            _HeaderButton(
                              icon: AppIcons.preview,
                              label: iconPreview ? null : l10n.chatPreview,
                              tooltip: l10n.chatPreview,
                              onTap: () =>
                                  Navigator.of(context)
                                      .push(MermaidPreviewPage.route(source: code, copySource: _source)),
                            ),
                          if (!table) _wrapControl(compact: compact),
                          _copyButton,
                          const SizedBox(width: 8),
                        ],
                      );
                    },
                  ),
                ),
              ),
              body,
            ],
          ),
        ),
      ),
    );
  }
}

double _headerButtonHeight(BuildContext context) => math.max(28, MediaQuery.textScalerOf(context).scale(12) * 1.35 + 8);

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({required this.icon, required this.onTap, this.label, this.tooltip});

  final IconData icon;
  final String? label;
  final String? tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    final text = label;
    Widget button = InkWell(
      onTap: onTap,
      customBorder: const StadiumBorder(),
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: color),
        duration: AppMotion.of(context, AppMotion.quick),
        curve: AppMotion.std,
        builder: (context, animatedColor, _) {
          final ink = animatedColor ?? color;
          return SizedBox(
            height: text == null ? 28 : _headerButtonHeight(context),
            width: text == null ? 28 : null,
            child: text == null
                ? Icon(icon, size: 16, color: ink)
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 14, color: ink),
                        const SizedBox(width: 4),
                        Text(text, style: theme.textTheme.labelSmall?.copyWith(color: ink, fontSize: 12)),
                      ],
                    ),
                  ),
          );
        },
      ),
    );
    final hint = tooltip ?? label;
    button = Semantics(
      button: true,
      label: hint,
      excludeSemantics: true,
      onTap: onTap,
      child: hint == null ? button : Tooltip(message: hint, child: button),
    );
    return button;
  }
}

class _CopyButton extends StatelessWidget {
  const _CopyButton({required this.copied, required this.onTap});

  final bool copied;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final color = copied ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant;
    return Semantics(
      button: true,
      label: copied ? l10n.commonCopied : l10n.commonCopy,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: copied ? l10n.commonCopied : l10n.commonCopy,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: SizedBox(
            height: _headerButtonHeight(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: SmoothSize(
                duration: AppMotion.of(context, AppMotion.quick),
                curve: AppMotion.std,
                alignment: AlignmentDirectional.centerEnd,
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.quick),
                  child: Row(
                    key: ValueKey(copied),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (copied && AppMotion.fluid(context))
                        DrawnCheck(size: 14, color: color)
                      else
                        Icon(copied ? AppIcons.done : AppIcons.copy, size: 14, color: color),
                      const SizedBox(width: 4),
                      Text(
                        copied ? l10n.commonCopied : l10n.commonCopy,
                        style: theme.textTheme.labelSmall?.copyWith(color: color, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
