// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshRemoteException;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderTable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../../../desktop/platform.dart';
import '../../../l10n/l10n.dart';
import '../../../links/chat_links.dart';
import '../open_chat_link.dart';
import '../../../links/page_links.dart' show openReplyPageLink;
import '../../../state/artifacts.dart';
import '../../../state/table_tint_state.dart';
import '../../../state/workspace_state.dart';
import '../../common/edge_fade.dart';
import '../../common/streaming_cursor.dart';
import '../../theme/app_icons.dart';
import '../../plugins/native/native_taps.dart' show openConfirmedLink;
import '../../theme/theme.dart';
import '../artifact_preview.dart';
import '../dsh_ui/dsh_ui.dart';
import '../dsh_ui/dsh_ui_app_block.dart';
import 'code_block.dart';
import 'file_reference.dart';
import 'html_block.dart';
import 'markdown_blocks.dart';
import 'markdown_fence.dart';
import 'markdown_image.dart';
import 'markdown_math.dart';
import 'markdown_prepare.dart';
import 'markdown_split.dart';
import 'math_syntax.dart';
import 'picture_links.dart';
import 'stream_repair.dart';
import 'table_resize.dart';
import 'table_syntax.dart';
import 'windows_markdown_paths.dart';

const _cursorSentinel = '\uE000';

final Map<String, HtmlTag?> _htmlTags = {
  'details': const HtmlTag.block(MarkdownDisclosure.build),
  'summary': const HtmlTag.block(),
  'dl': HtmlTag.wrapper,
  'dt': HtmlTag.bold,
  'dd': HtmlTag.wrapper,
  'address': HtmlTag.italic,
  'time': HtmlTag.content,
  'dfn': HtmlTag.italic,
  'output': HtmlTag.code,
  'bdi': HtmlTag.content,
  'bdo': HtmlTag.content,
  'wbr': HtmlTag.content,
  'button': HtmlTag.content,
  'form': HtmlTag.wrapper,
  'textarea': HtmlTag.code,
  'fieldset': HtmlTag.wrapper,
  'legend': HtmlTag.bold,
  'label': HtmlTag.content,
};

final _markdownHtml = GptMarkdownConfig(htmlTags: _htmlTags).markdownHtml;

class MarkdownPatterns extends InheritedWidget {
  const MarkdownPatterns({super.key, required this.patterns, required super.child});

  final List<InlinePattern> patterns;

  static List<InlinePattern>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MarkdownPatterns>()?.patterns;

  @override
  bool updateShouldNotify(MarkdownPatterns old) => !identical(old.patterns, patterns);
}

class MarkdownBody extends StatefulWidget {
  const MarkdownBody({
    super.key,
    required this.text,
    this.streaming = false,
    this.reveal = false,
    this.selectable = true,
    this.secondary = false,
    this.style,
    this.repairBareViews = false,
    this.replyTypography = false,
  });

  final String text;
  final bool streaming;

  final bool reveal;
  final bool selectable;

  final bool secondary;
  final TextStyle? style;

  final bool repairBareViews;

  final bool replyTypography;

  static const _maxColumnWidth = 260.0;

  @visibleForTesting
  static int blockLength = 2000;

  static final _themes = <String, Expando<GptMarkdownThemeData>>{};
  static final _secondaryThemes = <String, Expando<GptMarkdownThemeData>>{};

  static GptMarkdownThemeData _themeFor(
    ThemeData theme,
    bool secondary,
    L10n l10n,
    TableTint tint, {
    bool reply = false,
  }) {
    final cache = (secondary ? _secondaryThemes : _themes).putIfAbsent(
      '${l10n.localeName}|${tint.name}${reply ? '|reply' : ''}',
      () => Expando<GptMarkdownThemeData>('markdownTheme'),
    );
    return cache[theme] ??= _buildTheme(
      theme,
      l10n,
      secondary: secondary,
      tint: tint,
      reply: reply ? theme.extension<DshThemeStyle>() : null,
    );
  }

  static GptMarkdownThemeData _buildTheme(
    ThemeData theme,
    L10n l10n, {
    bool secondary = false,
    TableTint tint = TableTint.follow,
    DshThemeStyle? reply,
  }) {
    final colors = theme.colorScheme;
    final dsh = theme.extension<DshColors>()!;
    final dark = theme.brightness == Brightness.dark;
    final surfaces = theme.extension<DshSurfaces>();
    final wallpaperGuarded = surfaces?.wallpaperGuarded ?? false;
    final wallpaperInlineCode = wallpaperGuarded && reply?.inlineCodeBg == null && reply?.inlineCodeFg == null;
    final tableFills = tableTintFills(
      tint,
      headerColor: wallpaperGuarded ? colors.onSurface.withValues(alpha: dark ? 0.10 : 0.08) : dsh.codeWellHeader,
      stripeColor: colors.onSurface.withValues(alpha: dark ? 0.06 : 0.05),
    );
    final shrink = secondary ? 0.9 : 1.0;
    final headingColor =
        reply?.heading ?? (reply?.components.headingStyle == ThemeHeadingStyle.accent ? colors.primary : null);
    final custom = theme.clientStyle.colors;
    final linkColor = custom['link'] ?? reply?.link ?? colors.primary;
    TextStyle heading(int level, double size, {double height = 1.45}) {
      final style = TextStyle(
        fontSize: size * shrink,
        fontWeight: FontWeight.w600,
        height: height,
        color: custom['h$level'] ?? headingColor ?? (secondary ? colors.onSurfaceVariant : colors.onSurface),
        leadingDistribution: TextLeadingDistribution.even,
      );
      return reply == null ? style : reply.headingTextStyle(reply.applyFontRole(style, reply.typography.uiFont));
    }

    return GptMarkdownThemeData(
      brightness: theme.brightness,
      h1: heading(1, 20, height: 1.4),
      h2: heading(2, 18, height: 1.4),
      h3: heading(3, 16.5),
      h4: heading(4, 16),
      h5: heading(5, 15),
      h6: heading(6, 15),
      hrLineThickness: 0.5,
      hrLineColor: colors.outlineVariant,
      hrLinePadding: const EdgeInsets.symmetric(vertical: 12),
      linkColor: linkColor,
      linkHoverColor: linkColor,
      autoAddDividerLineAfterH1: false,
      inlineCode: InlineCodeStyle(
        fontFamily: AppType.monoFamily,
        fontFamilyFallback: AppType.monoFallback,
        fontSizeFactor: 0.875,
        color: reply?.inlineCodeFg ?? dsh.codeWellFg,
        backgroundColor: wallpaperInlineCode
            ? (dark ? Colors.white.withValues(alpha: 0.07) : colors.onSurface.withValues(alpha: 0.065))
            : (reply?.inlineCodeBg ?? dsh.codeWellBg),
        borderColor: wallpaperInlineCode
            ? (dark ? Colors.white.withValues(alpha: 0.10) : colors.onSurface.withValues(alpha: 0.10))
            : dsh.codeWellBorder,
        borderWidth: 0.5,
        borderRadius: const Radius.circular(AppShape.xs),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      ),
      styleSheet: GptMarkdownStyleSheet(
        blockQuote: BlockQuoteStyle(
          barWidth: 3,
          barColor: colors.outlineVariant,
          barRadius: const Radius.circular(2),
          textStyle: TextStyle(color: colors.onSurfaceVariant),
        ),
        list: ListStyle(
          bulletColor: colors.onSurfaceVariant,
          bulletSize: 5,
          markerTextStyle: TextStyle(color: colors.onSurfaceVariant),
        ),
        alert: AlertStyle(
          borderRadius: const Radius.circular(AppShape.sm),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 14, 10),
          margin: EdgeInsets.zero,
          titleStyle: const TextStyle(fontWeight: FontWeight.w600),
          titleGap: 4,
          note: AlertStyle(title: l10n.chatAlertNote, color: dsh.info, icon: AppIcons.info),
          tip: AlertStyle(title: l10n.chatAlertTip, color: dsh.success, icon: AppIcons.tip),
          important: AlertStyle(title: l10n.chatAlertImportant, color: dsh.ansi[5], icon: AppIcons.important),
          warning: AlertStyle(title: l10n.chatAlertWarning, color: dsh.warning, icon: AppIcons.warning),
          caution: AlertStyle(title: l10n.chatAlertCaution, color: dsh.danger, icon: AppIcons.caution),
        ),
        highlight: HighlightStyle(backgroundColor: dsh.warningContainer, color: dsh.onWarningContainer),
        link: LinkStyle(
          color: linkColor,
          hoverColor: linkColor,
          decoration: TextDecoration.underline,
          decorationThickness: 0.6,
        ),
        hr: HrStyle(thickness: 0.5, color: colors.outlineVariant),
        table: TableStyle(
          borderColor: custom['border'] ?? DshPalette.tableRule,
          borderWidth: 0.5,
          borderRadius: Radius.zero,
          headerBackground: tableFills.header,
          rowStripeColor: tableFills.stripe,
          cellPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          columnWidth: const _CappedIntrinsicColumnWidth(_maxColumnWidth),
          overflow: TableOverflow.scroll,
        ),
      ),
    );
  }

  // gpt_markdown has no strong colour slot. Leave nested markup to its parser.
  static final _bold = InlinePattern(
    pattern: RegExp(
      r'(?<![\\*])\*\*(?!\s)([^*\n\x60\[<~=&\\]+?)(?<!\s)\*\*(?!\*)|'
      r'(?<![\\\w])__(?!\s)([^_\n\x60\[<~=&\\]+?)(?<!\s)__(?!\w)',
    ),
    builder: (context, match, style) => TextSpan(
      text: match[1] ?? match[2],
      style: style.copyWith(fontWeight: FontWeight.bold, color: Theme.of(context).clientStyle.colors['bold']),
    ),
  );
  static final _boldOnly = [_bold];
  static final _boldWith = Expando<List<InlinePattern>>();

  static final _highlight = InlinePattern(
    pattern: RegExp(r'(?<![=\\])==(?!=|\s)([^=\n]*?\S)==(?!=)'),
    builder: (context, match, style) {
      final dsh = DshColors.of(context);
      return TextSpan(
        text: match[1],
        style: style.copyWith(backgroundColor: dsh.warningContainer, color: dsh.onWarningContainer),
      );
    },
  );
  static final _highlights = [_highlight];
  static final _highlightWith = Expando<List<InlinePattern>>();

  static final _cursorPattern = InlinePattern(
    pattern: RegExp(_cursorSentinel),
    builder: (context, match, style) => _cursorSpan(style),
  );

  static InlineSpan _cursorSpan(TextStyle style) {
    final fontSize = style.fontSize ?? 16;
    final lineHeight = fontSize * (style.height ?? 1.6);
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: Padding(
        padding: const EdgeInsets.only(left: 2),
        child: RepaintBoundary(child: StreamingCursor(height: lineHeight * 0.66)),
      ),
    );
  }

  static final _streamingPatterns = [_cursorPattern];

  static final _streamingWith = Expando<List<InlinePattern>>('streamingWith');

  static void _onLinkTap(BuildContext context, String url, String title) {
    if (!context.mounted) return;
    if (openReplyPageLink(context, url)) return;
    final uri = linkToOpen(url);
    if (uri != null) {
      unawaited(openChatLink(context, uri));
      return;
    }
    final scope = MarkdownImageScope.maybeOf(context);
    final site = bareDomainLink(url);
    if (scope == null) {
      if (site != null) unawaited(openConfirmedLink(context, site));
      return;
    }
    final path = workspaceLinkPath(url, baseDir: scope.baseDir);
    if (path == null) return;
    if (site != null) {
      unawaited(_openFileOrSite(context, scope.sessionId, path, site));
      return;
    }
    _preview(context, scope.sessionId, path);
  }

  static void _preview(BuildContext context, String sessionId, String path) {
    unawaited(
      openPreview(
        context,
        ArtifactPreviewPage(
          sessionId: sessionId,
          artifact: Artifact(
            path: path,
            origin: ArtifactOrigin.linked,
            turn: MarkdownImageScope.maybeOf(context)?.turn ?? 0,
            snapshotImage:
                MarkdownImageScope.maybeOf(context)?.turn != null && artifactKindOf(path) == ArtifactKind.image,
          ),
        ),
      ),
    );
  }

  static Future<void> _openFileOrSite(BuildContext context, String sessionId, String path, Uri site) async {
    WorkspaceSource? source;
    try {
      source = ProviderScope.containerOf(context, listen: false).read(workspaceSourceProvider(sessionId));
    } catch (_) {}
    var file = false;
    if (source != null) {
      try {
        await source.stat(path);
        file = true;
      } on DshRemoteException catch (e) {
        file = e.code == 'workspace-file/not-regular-file';
      } catch (_) {}
    }
    if (!context.mounted) return;
    if (file) {
      _preview(context, sessionId, path);
    } else {
      await openConfirmedLink(context, site);
    }
  }

  static const _fileEndings = {
    'md',
    'py',
    'rs',
    'sh',
    'pl',
    'pm',
    'so',
    'cc',
    'ps',
    'ml',
    'mk',
    'sv',
    'tf',
    'bz',
    'gz',
    'xz',
    'js',
    'ts',
    'go',
    'rb',
    'cs',
    'kt',
    'hs',
    'el',
    'ex',
    'fs',
    'jl',
    'db',
    'hh',
    'cp',
    'vb',
    'nb',
    'zip',
    'mov',
    'pro',
  };

  static const _siteEndings = {
    'com',
    'net',
    'org',
    'edu',
    'gov',
    'mil',
    'int',
    'info',
    'biz',
    'dev',
    'app',
    'xyz',
    'top',
    'site',
    'online',
    'tech',
    'cloud',
    'page',
    'blog',
    'shop',
    'store',
    'art',
    'wiki',
    'news',
    'live',
    'life',
    'world',
    'today',
    'space',
    'website',
    'link',
    'club',
    'name',
    'mobi',
    'asia',
    'email',
    'studio',
    'design',
    'media',
    'network',
    'games',
    'chat',
    'fun',
    'icu',
    'vip',
    'ltd',
    'group',
    'global',
    'run',
    'codes',
    'tools',
    'software',
    'one',
    'plus',
    'social',
    'ink',
  };

  static final _hostLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  static final _whitespace = RegExp(r'\s');
  static final _whitespaceRun = RegExp(r'\s+');
  static final _hostTerminator = RegExp('[/?#]');
  static final _alphaEnding = RegExp(r'^[a-z]{2,}$');

  static InlineSpan _link(LinkBuildDetails link) => markdownLink(link, site: bareDomainLink(link.url));

  @visibleForTesting
  static Uri? bareDomainLink(String url) {
    var target = url.trim();
    if (target.startsWith('<') && target.endsWith('>')) {
      target = target.substring(1, target.length - 1).trim();
    }
    if (target.isEmpty || target.contains(_whitespace)) return null;
    final uri = Uri.tryParse(target);
    if (uri == null || uri.hasScheme || uri.hasAuthority) return null;
    final end = target.indexOf(_hostTerminator);
    final host = (end < 0 ? target : target.substring(0, end)).toLowerCase();
    final labels = host.split('.');
    if (labels.length < 2 || !labels.every(_hostLabel.hasMatch)) return null;
    final ending = labels.last;
    if (!_alphaEnding.hasMatch(ending) || _fileEndings.contains(ending)) return null;
    final site = ending.length == 2 || _siteEndings.contains(ending) || labels.first == 'www';
    return site ? Uri.tryParse('https://$target') : null;
  }

  @visibleForTesting
  static Uri? linkToOpen(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return null;
    return switch (uri.scheme.toLowerCase()) {
      'http' || 'https' when uri.host.isNotEmpty => uri,
      'mailto' => uri,
      'xhsdiscover' => redNoteWebLink(uri),
      _ => null,
    };
  }

  @visibleForTesting
  static String? workspaceLinkPath(String url, {String? baseDir}) => resolveWorkspaceLink(url, baseDir: baseDir);

  static Widget _codeBuilder(BuildContext context, String name, String code, bool closed) {
    final reveal = closed ? context.getInheritedWidgetOfExactType<_RevealStreaming>() : null;
    if (reveal != null) return reveal.blocks['$name\n$code'] ??= _buildCode(context, name, code, closed);
    return _buildCode(context, name, code, closed);
  }

  static Widget _buildCode(BuildContext context, String name, String code, bool closed) {
    final info = name.trim();
    final language = info.isEmpty ? null : info.split(_whitespaceRun).first;
    final source = code.replaceAll(_cursorSentinel, '');
    if (language == 'dsh-ui') {
      return DshUiBlock(
        source: source,
        streaming: !closed && (code.contains(_cursorSentinel) || _RevealStreaming.of(context)),
        closed: closed,
      );
    }
    if (language == 'dsh-app') {
      return DshUiAppBlock(
        source: source,
        streaming: !closed && (code.contains(_cursorSentinel) || _RevealStreaming.of(context)),
        closed: closed,
      );
    }
    if (language == pendingMathLanguage) {
      final style = AppType.chatBody(context);
      return MathSource(
        source: source,
        style: style,
        trailing: code.contains(_cursorSentinel) ? _cursorSpan(style) : null,
      );
    }
    final tag = language?.toLowerCase();
    Widget builtin(BuildContext context) {
      if ((tag == 'html' || tag == 'htm') && htmlPreviewSupported) {
        return HtmlFenceBlock(code: source, closed: closed);
      }
      if (closed && tag == 'math') {
        return MathFormula(tex: code.trim(), style: AppType.chatBody(context), display: true);
      }
      return CodeBlock(code: source, language: language, replyActions: true);
    }

    if (language == null || !_hasProviderScope(context)) return builtin(context);
    // The reveal cache retains closed fences across plugin changes.
    return Consumer(
      builder: (context, ref, _) => pluginFence(context, ref, language, source, closed) ?? builtin(context),
    );
  }

  static Widget _headingBuilder(BuildContext context, int level, Widget content, HeadingStyle style) {
    final theme = GptMarkdownTheme.of(context);
    final heading = [theme.h1, theme.h2, theme.h3, theme.h4, theme.h5, theme.h6][level - 1];
    final size = (heading ?? const TextStyle()).merge(style.textStyle).fontSize ?? MarkdownImageFont.of(context);
    return MarkdownImageFont(
      size: size,
      child: Semantics(
        header: true,
        container: true,
        child: MarkdownReplyScope.of(context) ? _ReplyHeading(level: level, child: content) : content,
      ),
    );
  }

  static Widget _checkboxBuilder(BuildContext context, bool checked, Widget content, CheckboxStyle style) {
    final colors = Theme.of(context).colorScheme;
    return TaskBox(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        textBaseline: TextBaseline.alphabetic,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        children: [
          Text.rich(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: TaskBox.gap),
                child: Icon(
                  checked ? AppIcons.checkboxOn : AppIcons.checkboxOff,
                  size: TaskBox.size,
                  color: checked ? colors.primary : colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
          Flexible(child: content),
        ],
      ),
    );
  }

  @visibleForTesting
  static String prepareSource(String text, {bool streaming = false, bool repairBareViews = false}) {
    final source = _prepareMarkdown(text, repairBareViews: repairBareViews, streaming: streaming);
    return streaming ? repairStreamingMarkdown(source, cursor: _cursorSentinel) : source;
  }

  static const _revealPace = 120.0;

  static const _revealFade = 0.24;

  static String _prepareMarkdown(String text, {required bool repairBareViews, bool streaming = false}) {
    final repaired = repairBareViews ? fenceBareDshUiViews(text) : text;
    String prepareSyntax(String source) => prepareTables(normalizeMath(source, streaming: streaming));
    return prepareSyntax(normalizeWindowsMarkdownPaths(repaired, prepare: prepareSyntax, html: _markdownHtml));
  }

  static InlineSpan _inlineCodeBuilder(BuildContext context, String code, TextStyle style, InlineCodeStyle codeStyle) =>
      CodeTextSpan(
        text: code.replaceAll(_cursorSentinel, ''),
        codeStyle: codeStyle,
        style: style.copyWith(fontFeatures: AppType.monoFeatures),
      );

  @override
  State<MarkdownBody> createState() => _MarkdownBodyState();
}

class _MarkdownBodyState extends State<MarkdownBody> {
  StreamingMarkdownRepair? _repair;
  StreamingMarkdownPreparation? _preparation;

  late String _source = _prepare();

  String _prepare() {
    final streaming = widget.streaming && !widget.reveal;
    final repairBareViews = widget.repairBareViews;
    String prepare(String text) =>
        MarkdownBody._prepareMarkdown(text, repairBareViews: repairBareViews, streaming: streaming);
    if (widget.streaming && widget.text.length >= MarkdownBody.blockLength) {
      _preparation ??= StreamingMarkdownPreparation(prepare);
    }
    final source = _preparation?.prepare(widget.text) ?? prepare(widget.text);
    _repair = streaming ? (_repair ?? StreamingMarkdownRepair()) : null;
    return _repair == null ? source : _repair!.repair(source, cursor: _cursorSentinel);
  }

  bool _scoped = true;

  final _blocks = <String, Widget>{};

  late bool _blocked = _wantsBlocks();

  final _split = MarkdownBlockSplit(html: _markdownHtml, minLength: MarkdownBody.blockLength);

  final _built = <({String text, bool live, Widget widget})>[];
  TextStyle? _builtStyle;
  bool _customBold = false;

  int _shown = 0;

  bool _wantsBlocks() => widget.streaming || widget.reveal || widget.text.length >= MarkdownBody.blockLength;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scoped = _hasProviderScope(context);
  }

  @override
  void didUpdateWidget(MarkdownBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final modeChanged =
        oldWidget.streaming != widget.streaming ||
        oldWidget.reveal != widget.reveal ||
        oldWidget.repairBareViews != widget.repairBareViews;
    if (modeChanged) _preparation = null;
    if (oldWidget.text != widget.text || modeChanged) {
      _source = _prepare();
    }
    _blocked = _blocked || _wantsBlocks();
    if (oldWidget.reveal != widget.reveal) {
      _built.clear();
      _blocks.clear();
    }
  }

  GptMarkdown _markdown(String data, TextStyle body, {required bool live, List<InlinePattern>? patterns}) {
    final context = this.context;
    final pictures = PictureLinks(data, _markdownHtml);
    if (_customBold && (data.contains('**') || data.contains('__'))) {
      patterns = patterns == null
          ? MarkdownBody._boldOnly
          : MarkdownBody._boldWith[patterns] ??= [MarkdownBody._bold, ...patterns];
    }
    return GptMarkdown(
      pictures.source,
      style: body,
      followLinkColor: false,
      htmlTags: _htmlTags,
      isStreaming: widget.reveal && live,
      animation: widget.reveal ? GptMarkdownAnimation.fade : GptMarkdownAnimation.none,
      blockAnimation: widget.reveal ? GptMarkdownBlockAnimation.fadeIn : GptMarkdownBlockAnimation.none,
      charactersPerSecond: MarkdownBody._revealPace,
      revealFadeSeconds: MarkdownBody._revealFade,
      inlinePatterns: !data.contains('==')
          ? patterns
          : patterns == null
          ? MarkdownBody._highlights
          : MarkdownBody._highlightWith[patterns] ??= [MarkdownBody._highlight, ...patterns],
      inlineLinkBuilder: pictures.deferred.isEmpty
          ? MarkdownBody._link
          : (link) => markdownLink(
              link,
              site: MarkdownBody.bareDomainLink(link.url),
              preview: !pictures.deferred.contains(link.url),
            ),
      onLinkTap: (url, title) => MarkdownBody._onLinkTap(context, url, title),
      codeBuilder: MarkdownBody._codeBuilder,
      inlineCodeBuilder: MarkdownBody._inlineCodeBuilder,
      checkboxBuilder: MarkdownBody._checkboxBuilder,
      headingBuilder: MarkdownBody._headingBuilder,
      inlineLatexBuilder: MarkdownMath.inline,
      blockLatexBuilder: MarkdownMath.block,
      imageBuilder: pictures.previews.isEmpty
          ? markdownImageBuilder
          : (context, url, width, height) {
              final preview = pictures.previews[url];
              return MarkdownImage(url: preview?.$1 ?? url, companion: preview?.$2, width: width, height: height);
            },
      orderedListBuilder: MarkdownLists.ordered,
      unOrderedListBuilder: MarkdownLists.unordered,
    );
  }

  _MarkdownBlocks _blocksFor(TextStyle body) {
    if (_builtStyle != body) {
      _built.clear();
      _blocks.clear();
      _builtStyle = body;
    }
    final blocks = _split.update(_source);
    final children = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      final text = blocks[i];
      final live = widget.streaming && i == blocks.length - 1;
      var built = i < _built.length ? _built[i] : null;
      if (built == null || built.live != live || !(identical(built.text, text) || built.text == text)) {
        final Widget block = widget.reveal
            ? _RevealBlock(
                text: text,
                fromEmpty: _shown > 0 && i >= _shown,
                build: (text) => _markdown(text, body, live: live),
              )
            : _markdown(text, body, live: live, patterns: live ? MarkdownBody._streamingPatterns : null);
        built = (text: text, live: live, widget: RepaintBoundary(child: block));
        if (i < _built.length) {
          _built[i] = built;
        } else {
          _built.add(built);
        }
      } else if (!identical(built.text, text)) {
        _built[i] = (text: text, live: live, widget: built.widget);
      }
      children.add(built.widget);
    }
    if (_built.length > blocks.length) _built.removeRange(blocks.length, _built.length);
    _shown = blocks.length;
    return _MarkdownBlocks(style: body, children: children);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final themeStyle = DshThemeStyle.of(context);
    final reply = widget.replyTypography && themeStyle.pack != null;
    final baseBody =
        widget.style ??
        (widget.secondary
            ? AppType.chatBody(context, scale: 0.9, color: theme.colorScheme.onSurfaceVariant)
            : AppType.chatBody(context, color: themeStyle.onAssistantBubble ?? theme.colorScheme.onSurface));
    final body = (widget.replyTypography && themeStyle.components.useReadingFontForReply)
        ? themeStyle.readingTextStyle(baseBody)
        : baseBody;
    final source = _source;
    final extra = MarkdownPatterns.maybeOf(context);
    final customBold = theme.clientStyle.colors.containsKey('bold');
    if (_customBold != customBold) {
      _customBold = customBold;
      _built.clear();
    }

    final Widget text = _blocked && extra == null
        ? _blocksFor(body)
        : _markdown(
            source,
            body,
            live: widget.streaming,
            patterns: switch ((widget.streaming && !widget.reveal, extra)) {
              (true, null) => MarkdownBody._streamingPatterns,
              (false, null) => null,
              (true, final extra?) => MarkdownBody._streamingWith[extra] ??= [
                ...MarkdownBody._streamingPatterns,
                ...extra,
              ],
              (false, final extra?) => extra,
            },
          );

    Widget withTint(TableTint tint) => GptMarkdownTheme(
      gptThemeData: MarkdownBody._themeFor(theme, widget.secondary, l10n, tint, reply: reply),
      child: text,
    );

    Widget markdown = _scoped
        ? Consumer(builder: (context, ref, _) => withTint(ref.watch(tableTintProvider)))
        : withTint(TableTint.follow);
    markdown = ScrollConfiguration(
      behavior: isDesktop ? const MarkdownTableScrollBehavior() : const EdgeFadeScrollBehavior(),
      child: markdown,
    );
    if (reply) {
      markdown = MarkdownReplyScope(child: markdown);
    } else if (MarkdownReplyScope.of(context)) {
      markdown = MarkdownReplyScope(reply: false, child: markdown);
    }
    if (widget.reveal) markdown = _RevealStreaming(streaming: widget.streaming, blocks: _blocks, child: markdown);
    if (widget.selectable) markdown = SelectionArea(selectionControls: glassSelectionControls, child: markdown);
    return MarkdownImageFont(
      size: body.fontSize!,
      child: MarkdownGalleryScope(child: markdown),
    );
  }
}

class _CappedIntrinsicColumnWidth extends TableColumnWidth {
  const _CappedIntrinsicColumnWidth(this.limit);

  final double limit;

  double _widest(Iterable<RenderBox> cells, double Function(RenderBox) measure) {
    if (cells.isNotEmpty) {
      // gpt_markdown exposes only a uniform border. Keep its rich cells and inner rules.
      final table = cells.first.parent;
      if (table case RenderTable(:final border?) when border.bottom != BorderSide.none) {
        table.border = TableBorder.symmetric(inside: border.horizontalInside);
      }
      final width = manualColumnWidth(cells.first);
      if (width != null) return width;
    }
    var widest = 0.0;
    for (final cell in cells) {
      final width = measure(cell);
      if (width >= limit) return limit;
      if (width > widest) widest = width;
    }
    return widest;
  }

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      _widest(cells, (cell) => cell.getMinIntrinsicWidth(double.infinity));

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      _widest(cells, (cell) => cell.getMaxIntrinsicWidth(double.infinity));
}

class _ReplyHeading extends StatelessWidget {
  const _ReplyHeading({required this.level, required this.child});

  final int level;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final themeStyle = DshThemeStyle.of(context);
    final colors = Theme.of(context).colorScheme;
    return switch (themeStyle.components.headingStyle) {
      ThemeHeadingStyle.underline when level <= 2 => DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.outlineVariant)),
        ),
        child: SizedBox(
          width: double.infinity,
          child: Padding(padding: const EdgeInsets.only(bottom: 4), child: child),
        ),
      ),
      ThemeHeadingStyle.marker => DecoratedBox(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: themeStyle.rule ?? colors.primary, width: 3)),
        ),
        child: Padding(padding: const EdgeInsets.only(left: 11), child: child),
      ),
      _ => child,
    };
  }
}

class _MarkdownBlocks extends StatelessWidget {
  const _MarkdownBlocks({required this.style, required this.children});

  final TextStyle style;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    textDirection: TextDirection.ltr,
    spacing: blockGap(context, GptMarkdownConfig(style: style)),
    children: children,
  );
}

class _RevealBlock extends StatefulWidget {
  const _RevealBlock({required this.text, required this.fromEmpty, required this.build});

  final String text;

  final bool fromEmpty;
  final Widget Function(String text) build;

  @override
  State<_RevealBlock> createState() => _RevealBlockState();
}

class _RevealBlockState extends State<_RevealBlock> {
  late bool _empty = widget.fromEmpty;

  @override
  void initState() {
    super.initState();
    if (_empty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _empty = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.build(_empty ? '' : widget.text);
}

bool _hasProviderScope(BuildContext context) {
  try {
    ProviderScope.containerOf(context, listen: false);
    return true;
  } on StateError {
    return false;
  }
}

class _RevealStreaming extends InheritedWidget {
  const _RevealStreaming({required this.streaming, required this.blocks, required super.child});

  final bool streaming;

  final Map<String, Widget> blocks;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_RevealStreaming>()?.streaming ?? false;

  @override
  bool updateShouldNotify(_RevealStreaming oldWidget) => streaming != oldWidget.streaming;
}
