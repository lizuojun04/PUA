import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../l10n/l10n.dart';
import '../common/empty_view.dart';
import '../common/expand_reveal.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'web_back.dart';
import 'web_file_chooser.dart';
import 'web_handle.dart';
import 'web_navigation.dart';
import 'web_target.dart';
import 'web_view_guard.dart';

class WebViewPage extends StatefulWidget {
  const WebViewPage({
    super.key,
    required this.url,
    required this.title,
    this.subtitle,
    this.allowOpenExternal = false,
    this.externalDisabledReason,
    this.reloadAfterBackground,
    this.lightBackground = const Color(0xFFFFFFFF),
    this.darkBackground = const Color(0xFF151517),
    this.dshWeb = false,
    this.phoneLayout = true,
    this.openTarget,
    this.leading,
    this.root = false,
    this.link,
    this.onSession,
  });

  final Uri url;
  final String title;
  final String? subtitle;

  final bool allowOpenExternal;
  final String? externalDisabledReason;

  final Duration? reloadAfterBackground;

  final Color lightBackground;
  final Color darkBackground;

  final bool dshWeb;

  final bool phoneLayout;

  final DshWebTarget? openTarget;

  final Widget Function(double size)? leading;

  final bool root;

  final DshWebLink? link;

  final ValueChanged<String?>? onSession;

  bool get _adapt => dshWeb && phoneLayout;

  @override
  State<WebViewPage> createState() => _WebViewPageState();
}

const dshWebDesktopWidth = 1024.0;

const dshWebDrawerWidth = 768.0;

enum WebChrome {
  bar,

  seat,

  inline,

  side,
}

abstract final class WebChromeMetrics {
  static const barHeight = 52.0;

  static const edge = 12.0;

  static const button = 40.0;

  static const inlineTop = 10.0;

  static const seatTop = 11.0;
  static const seatLeft = 12.0;

  static const officialButton = 28.0;
  static const gap = 8.0;

  static const seatButton = 28.0;

  static const seatShift = seatButton + gap;

  static const seatClearance = seatLeft + seatShift + officialButton + gap;

  static const band = 52.0;
  static const rail = 56.0;

  static const phoneHeight = 480.0;

  static const compactHeight = 300.0;

  static const gestureFloor = 12.0;
}

@immutable
class WebPageInsets {
  const WebPageInsets({
    required this.chrome,
    this.rootTop = 0,
    this.rootBottom = 0,
    this.left = 0,
    this.right = 0,
    this.layerTop = 0,
    this.bottom = 0,
    this.lead = 0,
    this.leadHeight = 0,
    this.status = 0,
    this.band = 0,
    this.frameBottom = 0,
    this.keyboard = 0,
    this.compact = false,
  });

  factory WebPageInsets.resolve({
    required Size size,
    required EdgeInsets padding,
    required double keyboard,
    required bool dshWeb,
    required bool adapt,
  }) {
    final typing = keyboard > 0;
    final gesture = math.max(padding.bottom, WebChromeMetrics.gestureFloor);
    final topChrome = padding.top + WebChromeMetrics.barHeight;
    if (!dshWeb) {
      final fade = topChrome + 24;
      final bottom = typing ? 0.0 : gesture;
      return WebPageInsets(chrome: WebChrome.bar, rootTop: fade, layerTop: fade, bottom: bottom, rootBottom: bottom);
    }
    if (!adapt) {
      if (size.width - padding.horizontal < dshWebDrawerWidth) {
        const b = WebChromeMetrics.seatButton;
        const top = WebChromeMetrics.seatTop;
        return WebPageInsets(
          chrome: WebChrome.seat,
          rootTop: padding.top,
          rootBottom: gesture,
          left: padding.left,
          right: padding.right,
          layerTop: padding.top + top + b + 6,
          bottom: gesture,
          leadHeight: top + b,
          keyboard: keyboard,
        );
      }
      return WebPageInsets(
        chrome: WebChrome.bar,
        rootTop: topChrome,
        rootBottom: gesture,
        left: padding.left,
        right: padding.right,
        layerTop: topChrome,
        bottom: gesture,
        keyboard: keyboard,
      );
    }
    if (size.width - padding.horizontal < dshWebDesktopWidth || size.height < WebChromeMetrics.phoneHeight) {
      const b = WebChromeMetrics.button;
      const top = WebChromeMetrics.inlineTop;
      if (typing && size.height - keyboard - padding.top < WebChromeMetrics.compactHeight) {
        return WebPageInsets(
          chrome: WebChrome.inline,
          rootTop: padding.top,
          rootBottom: gesture,
          left: padding.left,
          right: padding.right,
          layerTop: padding.top,
          bottom: gesture,
          keyboard: keyboard,
          compact: true,
        );
      }
      return WebPageInsets(
        chrome: WebChrome.inline,
        rootTop: padding.top,
        rootBottom: gesture,
        left: padding.left,
        right: padding.right,
        layerTop: padding.top + top + b + 6,
        bottom: gesture,
        lead: WebChromeMetrics.edge + b * 2 + 8 + 8,
        leadHeight: top + b,
        keyboard: keyboard,
      );
    }
    return WebPageInsets(
      chrome: WebChrome.side,
      left: padding.left,
      right: padding.right,
      layerTop: padding.top,
      bottom: gesture,
      status: padding.top,
      band: WebChromeMetrics.band,
      frameBottom: typing ? 0 : gesture,
      keyboard: keyboard,
    );
  }

  final WebChrome chrome;

  final double rootTop;
  final double rootBottom;

  final double left;
  final double right;

  final double layerTop;
  final double bottom;

  final double lead;
  final double leadHeight;

  final double status;
  final double band;

  final double frameBottom;

  final double keyboard;

  final bool compact;

  double get layerBottom => keyboard > 0 ? keyboard : bottom;

  double chromeBottom(EdgeInsets padding) => switch (chrome) {
    WebChrome.bar => padding.top + WebChromeMetrics.barHeight,
    WebChrome.seat => padding.top + WebChromeMetrics.seatTop + WebChromeMetrics.seatButton,
    WebChrome.inline => padding.top + WebChromeMetrics.inlineTop + WebChromeMetrics.button,
    WebChrome.side => padding.top + band,
  };

  String get script {
    String px(double v) => '${v.toStringAsFixed(1)}px';
    final layout = switch (chrome) {
      WebChrome.inline => 'drawer',
      WebChrome.side => 'desktop',
      WebChrome.bar || WebChrome.seat => '',
    };
    final seat = chrome == WebChrome.seat
        ? ':root:root [data-slot="root"]>[class*="_frame"][data-sidebar-drawer]'
              '{--dsh-frame-leading-clearance:${px(WebChromeMetrics.seatClearance)}!important}'
              ':root:root [data-slot="root"]>[class*="_frame"][data-sidebar-drawer]>[data-shell-leading]'
              '{left:${px(WebChromeMetrics.seatLeft + WebChromeMetrics.seatShift)}!important}'
              ':root:root [data-sidebar-right-panel="fullscreen"] [data-dockkit-strip]'
              '{padding-left:${px(WebChromeMetrics.seatClearance)}!important}'
        : '';
    final vars = [
      '--dsh-app-inset-top:${px(layerTop)}',
      '--dsh-app-inset-bottom:${px(bottom)}',
      '--dsh-app-inset-left:${px(left)}',
      '--dsh-app-inset-right:${px(right)}',
      '--dsh-app-lead:${px(lead)}',
      '--dsh-app-lead-h:${px(leadHeight)}',
      '--dsh-app-status:${px(status)}',
      '--dsh-app-band:${px(band)}',
      '--dsh-app-frame-bottom:${px(frameBottom)}',
    ].join(';');
    final k = px(keyboard);
    final typing = keyboard > 0
        ? ':root #root{bottom:$k!important}'
              ':root body>[class*="_overlay"]{bottom:$k!important}'
              ':root:root[data-dsh-app-layout="drawer"] [class*="_sidebarCol"] [data-slot="sidebar"]>[class*="_root"]'
              '{padding-bottom:$k!important}'
              '@media (max-width:760px),(max-height:600px){'
              ':root:root[data-dsh-app-layout="drawer"] [class*="_panel"]:has(>nav):has([data-slot="settings.section"])'
              '{padding-bottom:$k!important}}'
        : '';
    return [
      '(function () {',
      '  var html = document.documentElement;',
      '  if (!html) return;',
      if (layout.isEmpty)
        "  if (html.hasAttribute('data-dsh-app-layout')) html.removeAttribute('data-dsh-app-layout');"
      else
        "  if (html.getAttribute('data-dsh-app-layout') !== '$layout') html.setAttribute('data-dsh-app-layout', '$layout');",
      "  if (html.hasAttribute('data-dsh-app-compact') !== $compact) html.toggleAttribute('data-dsh-app-compact', $compact);",
      '  function sheet(id, css) {',
      '    var s = document.getElementById(id);',
      '    if (!s) {',
      '      if (!css) return;',
      "      s = document.createElement('style'); s.id = id; document.head.appendChild(s);",
      '    }',
      '    if (s.textContent !== css) s.textContent = css;',
      '  }',
      "  var root = document.getElementById('root');",
      "  var vars = ':root{$vars}';",
      "  sheet('dsh-app-insets', root",
      "    ? vars + '#root{position:fixed!important;top:${px(rootTop)}!important;bottom:${px(rootBottom)}!important;"
          "left:${px(left)}!important;right:${px(right)}!important;height:auto!important;min-height:0!important;margin:0!important}"
          "html,body{overflow:hidden!important;overscroll-behavior:none!important}'",
      "    : vars + 'body{padding-top:${px(rootTop)}!important;padding-bottom:${px(rootBottom)}!important;box-sizing:border-box}');",
      "  sheet('dsh-app-keyboard', root ? ${jsonEncode(typing)} : '');",
      "  sheet('dsh-app-seat', root ? ${jsonEncode(seat)} : '');",
      '  window.__dshAppKeyboard = ${keyboard.toStringAsFixed(1)};',
      '  if (!window.__dshAppReveal) {',
      '    window.__dshAppReveal = function () {',
      '      var k = window.__dshAppKeyboard, a = document.activeElement;',
      "      if (!(k > 0) || !a || !(a.isContentEditable || /^(INPUT|TEXTAREA|SELECT)\$/.test(a.tagName))) return;",
      '      var r = a.getBoundingClientRect();',
      "      if (r.bottom > innerHeight - k) a.scrollIntoView({ block: 'nearest' });",
      '    };',
      "    document.addEventListener('focusin', function () { requestAnimationFrame(window.__dshAppReveal); });",
      '  }',
      '  if (window.__dshAppKeyboard > 0) requestAnimationFrame(window.__dshAppReveal);',
      '})();',
    ].join('\n');
  }

  @override
  bool operator ==(Object other) =>
      other is WebPageInsets &&
      other.chrome == chrome &&
      other.rootTop == rootTop &&
      other.rootBottom == rootBottom &&
      other.left == left &&
      other.right == right &&
      other.layerTop == layerTop &&
      other.bottom == bottom &&
      other.lead == lead &&
      other.leadHeight == leadHeight &&
      other.status == status &&
      other.band == band &&
      other.frameBottom == frameBottom &&
      other.keyboard == keyboard &&
      other.compact == compact;

  @override
  int get hashCode => Object.hash(
    chrome,
    rootTop,
    rootBottom,
    left,
    right,
    layerTop,
    bottom,
    lead,
    leadHeight,
    status,
    band,
    frameBottom,
    keyboard,
    compact,
  );
}

class WebKeyboard {
  static const rest = Duration(milliseconds: 100);

  static final _open = <int, double>{};

  static const prefsKey = 'web.keyboard';

  static Future<void>? _restored;

  static Future<void> restore() => _restored ??= () async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final json = jsonDecode(prefs.getString(prefsKey) ?? '{}');
      if (json is! Map) return;
      for (final MapEntry(:key, :value) in json.entries) {
        final width = int.tryParse('$key');
        if (width != null && value is num && value > 0) _open.putIfAbsent(width, value.toDouble);
      }
    } catch (_) {
    }
  }();

  static Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode({for (final e in _open.entries) '${e.key}': e.value}));
    } catch (_) {}
  }

  @visibleForTesting
  static void forgetHeights({bool restore = false}) {
    _open.clear();
    _restored = restore ? null : Future<void>.value();
  }

  double get height => _height;
  double _height = 0;

  double _rest = 0;

  bool report(double raw, double width) {
    final before = _height;
    if (raw == _rest) {
      _height = raw;
    } else if (raw > _rest) {
      final known = _rest == 0 ? _open[width.round()] : null;
      if (known != null) _height = known;
    } else {
      _height = 0;
    }
    return _height != before;
  }

  bool settle(double raw, double width) {
    final before = _height;
    _rest = _height = raw;
    if (raw > 0 && _open[width.round()] != raw) {
      _open[width.round()] = raw;
      unawaited(_save());
    }
    return _height != before;
  }
}

class _WebViewPageState extends State<WebViewPage> {
  late WebViewController _controller;
  late final AppLifecycleListener _lifecycle;
  late final WebViewGuard _guard = WebViewGuard(onGone: _onRendererGone);
  final _files = WebFileChooser();
  int _progress = 0;
  bool _loading = true;
  String? _error;
  DateTime? _hiddenAt;
  Brightness? _bgFor;
  WebPageInsets? _insets;
  WebPageInsets? _appliedInsets;

  final _keyboard = WebKeyboard();
  double _keyboardRaw = 0;
  Timer? _keyboardRest;

  bool _gone = false;

  int _generation = 0;

  bool _dark = false;
  int _textZoom = 100;
  bool _routeVisible = true;
  bool _appHidden = false;

  @override
  void initState() {
    super.initState();
    widget.link?._attach(this);
    unawaited(WebKeyboard.restore());
    _appHidden = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.hidden || AppLifecycleState.paused => true,
      _ => false,
    };
    _open();
    _lifecycle = AppLifecycleListener(onHide: _onHide, onShow: _onShow);
    _syncPause();
  }

  void _open() {
    _files.invalidate();
    final controller = _controller = WebViewController();
    _loading = true;
    _progress = 0;
    _error = null;
    _appliedInsets = null;
    _sidebarOpen = false;
    unawaited(_setUp(controller));
  }

  Future<void> _setUp(WebViewController controller) async {
    await Future.wait(
      [
        controller.setJavaScriptMode(JavaScriptMode.unrestricted),
        _files.attach(controller),
        controller.setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: widget.dshWeb ? _onDshWebNavigation : null,
            onPageStarted: (_) {
              if (!mounted || _gone || controller != _controller) return;
              _files.invalidate();
              _set(() {
                _loading = true;
                _error = null;
              });
            },
            onProgress: (p) {
              if (!mounted || _gone || controller != _controller) return;
              _set(() => _progress = p);
            },
            onPageFinished: (_) {
              if (!mounted || _gone || controller != _controller) return;
              _set(() => _loading = false);
              _appliedInsets = null;
              _applyInsets();
              if (widget._adapt) unawaited(_injectPhoneLayout());
              if (widget.dshWeb) unawaited(_injectBackBridge());
              if (widget.dshWeb) unawaited(_injectOpenBridge());
              if (widget.dshWeb) unawaited(_injectSidebarBridge());
              if (widget.dshWeb && widget.onSession != null) {
                unawaited(_injectStateBridge());
              }
            },
            onWebResourceError: (error) {
              if (!mounted || _gone || controller != _controller) return;
              if (kDebugMode) {
                debugPrint(
                  '[webview] resource: code=${error.errorCode} '
                  'type=${error.errorType?.name ?? 'unknown'} mainFrame=${error.isForMainFrame}',
                );
              }
              if (error.isForMainFrame ?? true) {
                _set(() {
                  _loading = false;
                  _error = error.description;
                });
              }
            },
          ),
        ),
        if (widget.dshWeb && (widget.openTarget != null || widget.link != null))
          controller.addJavaScriptChannel('DshAppOpen', onMessageReceived: _onOpened),
        if (widget.dshWeb && widget.link != null)
          controller.addJavaScriptChannel('DshAppCompose', onMessageReceived: (m) => widget.link?._composed(m.message)),
        if (widget.dshWeb && widget.onSession != null)
          controller.addJavaScriptChannel('DshAppState', onMessageReceived: _onState),
        if (widget.dshWeb) controller.addJavaScriptChannel('DshAppSidebar', onMessageReceived: _onSidebar),
      ].map((f) => f.catchError((_) {})),
    );
    if (!mounted || controller != _controller) return;
    await _guard.attach(controller, dark: _dark, textZoom: _textZoom);
    if (!mounted || controller != _controller) return;
    await controller.loadRequest(widget.url).catchError((_) {});
  }

  void _onRendererGone(bool crashed) {
    if (_gone || !mounted) return;
    _files.invalidate();
    setState(() {
      _gone = true;
      _loading = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_guard.destroy());
    });
  }

  void _reopen() {
    setState(() {
      _gone = false;
      _generation++;
      _targetSent = false;
      _bgFor = null;
      _open();
    });
    _syncLook();
  }

  NavigationDecision _onDshWebNavigation(NavigationRequest request) {
    final decision = dshWebNavigation(widget.url, request.url, request.isMainFrame);
    if (decision == DshWebNavigation.external) {
      unawaited(launchUrl(Uri.parse(request.url), mode: LaunchMode.externalApplication).catchError((_) => false));
    }
    return decision == DshWebNavigation.stay ? NavigationDecision.navigate : NavigationDecision.prevent;
  }

  static final _sources = <String, String>{};

  static Future<String> _source(String key, Future<String> Function() load) async => _sources[key] ??= await load();

  static Future<String> _openBridge() =>
      _source('open', () => rootBundle.loadString('assets/web/dsh_web_open.js', cache: false));

  bool _targetSent = false;

  bool _sidebarOpen = false;

  Future<void> _injectOpenBridge() async {
    if (_error != null) return;
    final link = widget.link;
    try {
      final bridge = await _openBridge();
      if (!mounted || (link?._retired ?? false)) return;
      await _controller.runJavaScript(bridge);
      if (_pendingScripts.isNotEmpty) {
        final scripts = [..._pendingScripts];
        _pendingScripts.clear();
        for (final script in scripts) {
          if (!mounted || (link?._retired ?? false)) return;
          await _controller.runJavaScript(script);
        }
      }
      final target = widget.openTarget;
      if (_targetSent || target == null || target.isHome) return;
      _targetSent = true;
      await _controller.runJavaScript(target.openScript);
    } catch (_) {
    }
  }

  static Future<String> _backBridgeSource() =>
      _source('back', () => rootBundle.loadString('assets/web/dsh_web_back.js', cache: false));

  Future<void> _injectBackBridge() async {
    try {
      await _controller.runJavaScript(await _backBridgeSource());
    } catch (_) {
    }
  }

  static Future<String> _sidebarBridge() =>
      _source('sidebar', () => rootBundle.loadString('assets/web/dsh_web_sidebar.js', cache: false));

  Future<void> _injectSidebarBridge() async {
    try {
      await _controller.runJavaScript(await _sidebarBridge());
    } catch (_) {
    }
  }

  void _onSidebar(JavaScriptMessage message) {
    final open = message.message == 'open';
    if (open != _sidebarOpen && mounted) setState(() => _sidebarOpen = open);
  }

  static Future<String> _stateBridge() =>
      _source('state', () => rootBundle.loadString('assets/web/dsh_web_state.js', cache: false));

  Future<void> _injectStateBridge() async {
    try {
      await _controller.runJavaScript(await _stateBridge());
    } catch (_) {}
  }

  void _onState(JavaScriptMessage message) {
    final state = DshWebState.parse(message.message);
    if (state != null && mounted) widget.onSession?.call(state.sessionId);
  }

  final _pendingScripts = <String>[];

  Future<void> _run(String script) async {
    if (_loading || _error != null || _gone) {
      _pendingScripts.add(script);
      return;
    }
    try {
      await _controller.runJavaScript(script);
    } catch (_) {}
  }

  void _onOpened(JavaScriptMessage message) {
    final problem = DshWebOpenResult.parse(message.message)?.problem;
    if (problem == null || !mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(problem)));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible = TickerMode.valuesOf(context).enabled;
    _syncPause();
    _syncLook();
    _followKeyboard();
  }

  void _syncPause() {
    final pause = !_routeVisible || _appHidden;
    unawaited(pause ? _guard.pause() : _guard.resume());
  }

  void _followKeyboard() {
    final raw = MediaQuery.viewInsetsOf(context).bottom;
    if (raw == _keyboardRaw) return;
    _keyboardRaw = raw;
    final width = MediaQuery.sizeOf(context).width;
    _keyboard.report(raw, width);
    _keyboardRest?.cancel();
    _keyboardRest = Timer(WebKeyboard.rest, () {
      if (mounted && _keyboard.settle(_keyboardRaw, width)) setState(() {});
    });
  }

  void _syncLook() {
    final brightness = Theme.of(context).brightness;
    final dark = brightness == Brightness.dark;
    final zoom = MediaQuery.textScalerOf(context).scale(100).round().clamp(50, 300);
    if (_bgFor != brightness) {
      _bgFor = brightness;
      if (!_gone) {
        unawaited(_controller.setBackgroundColor(_background(brightness)).catchError((_) {}));
      }
    }
    if (dark != _dark) {
      _dark = dark;
      if (!_gone) unawaited(_guard.setDark(dark));
    }
    if (zoom != _textZoom) {
      _textZoom = zoom;
      if (!_gone) unawaited(_guard.setTextZoom(zoom));
    }
  }

  void _applyInsets() {
    final insets = _insets;
    if (_loading || _gone || insets == null || _appliedInsets == insets) {
      return;
    }
    _appliedInsets = insets;
    unawaited(_controller.runJavaScript(insets.script).catchError((_) {}));
  }

  static Future<String> _phoneLayout() => _source('phone', () async {
    final font = await rootBundle.load('assets/fonts/JetBrainsMono-Regular.ttf');
    final fontFace =
        '@font-face{font-family:"JetBrains Mono";font-weight:400;'
        'font-style:normal;font-display:swap;'
        'src:url(data:font/ttf;base64,${base64Encode(font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes))}) format("truetype")}\n';
    final css = fontFace + await rootBundle.loadString('assets/web/dsh_web_phone.css', cache: false);
    final js = await rootBundle.loadString('assets/web/dsh_web_phone.js', cache: false);
    return [
      '(function () {',
      "  if (document.getElementById('dsh-app-phone')) return;",
      "  var s = document.createElement('style'); s.id = 'dsh-app-phone';",
      '  s.textContent = ${jsonEncode(css)};',
      '  document.head.appendChild(s);',
      '})();',
      js,
    ].join('\n');
  });

  Future<void> _injectPhoneLayout() async {
    try {
      await _controller.runJavaScript(await _phoneLayout());
    } catch (_) {
    }
  }

  void _toggleSidebar() {
    if (_gone) return;
    unawaited(_controller.runJavaScript('window.__dshApp && window.__dshApp.toggleSidebar()').catchError((_) {}));
  }

  Color _background(Brightness b) => b == Brightness.dark ? widget.darkBackground : widget.lightBackground;

  void _set(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  void _onHide() {
    _hiddenAt = DateTime.now();
    _appHidden = true;
    _syncPause();
  }

  Future<void> _onShow() async {
    _appHidden = false;
    _syncPause();
    final after = widget.reloadAfterBackground;
    final hidden = _hiddenAt;
    _hiddenAt = null;
    if (after == null || hidden == null || _gone || DateTime.now().difference(hidden) <= after) return;
    final controller = _controller;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS && widget.dshWeb) {
      try {
        final count = await controller
            .runJavaScriptReturningResult(
              "typeof window.__dshAppPendingAttachmentCount === 'function' ? window.__dshAppPendingAttachmentCount() : null",
            )
            .timeout(const Duration(seconds: 1));
        if (count is num && count.isFinite && count > 0 && count == count.truncateToDouble()) return;
      } on Object catch (_) {}
    }
    if (!mounted || _gone || _hiddenAt != null || !identical(controller, _controller)) return;
    await controller.reload();
  }

  @override
  void dispose() {
    widget.link?._detach(this);
    _keyboardRest?.cancel();
    _files.dispose();
    _guard.dispose();
    if (!_gone) WebViewGuard.release(_controller);
    _lifecycle.dispose();
    super.dispose();
  }

  late final _backs = WebBackDispatcher(
    askPage: () => widget.dshWeb && !_gone && !_loading && _error == null
        ? _controller.runJavaScriptReturningResult(WebBack.script)
        : null,
    canGoBack: () => _gone ? Future.value(false) : _controller.canGoBack(),
    goBack: () => _controller.goBack(),
    leave: _leave,
    isActive: () => mounted,
  );

  Future<void> _back() => _backs.press();

  Future<void> _leave() async {
    if (!mounted) return;
    if (widget.root) {
      await SystemNavigator.pop();
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openExternal() async {
    final current = _gone ? null : await _controller.currentUrl();
    final uri = Uri.tryParse(current ?? '') ?? widget.url;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bg = _background(theme.brightness);
    final media = MediaQuery.of(context);
    final keyboard = _keyboard.height;
    final padding = media.padding.copyWith(bottom: media.viewPadding.bottom);
    final insets = WebPageInsets.resolve(
      size: media.size,
      padding: padding,
      keyboard: keyboard,
      dshWeb: widget.dshWeb,
      adapt: widget._adapt,
    );
    final shrink = widget.dshWeb ? 0.0 : keyboard;
    if (insets != _insets) {
      _insets = insets;
      WidgetsBinding.instance.addPostFrameCallback((_) => _applyInsets());
    }
    final fadeHeight = insets.rootTop;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: dshSystemOverlay(ThemeData.estimateBrightnessForColor(bg)),
        child: Scaffold(
          backgroundColor: bg,
          resizeToAvoidBottomInset: false,
          body: Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: widget.dshWeb
                    ? EdgeInsets.zero
                    : EdgeInsets.only(left: padding.left, right: padding.right, bottom: shrink),
                child: _gone
                    ? const SizedBox.expand()
                    : WebViewWidget(key: ValueKey(_generation), controller: _controller),
              ),
              if (!widget.dshWeb)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: fadeHeight,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: featherFade(
                          color: bg,
                          height: fadeHeight,
                          solidUntil: padding.top + WebChromeMetrics.barHeight / 2,
                        ),
                      ),
                    ),
                  ),
                ),
              if (_gone)
                Positioned.fill(
                  child: ColoredBox(
                    color: bg,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        padding.left,
                        insets.chromeBottom(padding),
                        padding.right,
                        insets.layerBottom + shrink,
                      ),
                      child: RendererGone(label: context.l10n.webPageClosed, onReopen: _reopen),
                    ),
                  ),
                )
              else if (_error case final error?)
                Positioned.fill(
                  child: ColoredBox(
                    color: bg,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        padding.left,
                        insets.chromeBottom(padding),
                        padding.right,
                        insets.layerBottom + shrink,
                      ),
                      child: _LoadError(detail: error, onRetry: () => unawaited(_controller.loadRequest(widget.url))),
                    ),
                  ),
                ),
              if (_loading)
                Positioned(
                  top: padding.top,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(
                    value: _progress <= 0 ? null : _progress / 100,
                    minHeight: 2,
                    borderRadius: BorderRadius.zero,
                    backgroundColor: Colors.transparent,
                  ),
                ),
              switch (insets.chrome) {
                WebChrome.seat => _seatControls(padding),
                WebChrome.inline => _inlineControls(padding, hidden: insets.compact),
                WebChrome.side => _sideControls(padding),
                WebChrome.bar => _bar(context, padding),
              },
            ],
          ),
        ),
      ),
    );
  }

  Widget _seatControls(EdgeInsets padding) => Positioned(
    key: const ValueKey('web-controls-seat'),
    left: padding.left + WebChromeMetrics.seatLeft,
    top: padding.top + WebChromeMetrics.seatTop,
    child: IgnorePointer(
      ignoring: _sidebarOpen,
      child: AnimatedOpacity(
        opacity: _sidebarOpen ? 0 : 1,
        duration: AppMotion.of(context, AppMotion.standard),
        curve: AppMotion.std,
        child: GlassOverNativeView(child: _leading(WebChromeMetrics.seatButton, mark: true)),
      ),
    ),
  );

  Widget _inlineControls(EdgeInsets padding, {required bool hidden}) => Positioned(
    key: const ValueKey('web-controls-inline'),
    left: padding.left + WebChromeMetrics.edge,
    top: padding.top + WebChromeMetrics.inlineTop,
    child: IgnorePointer(
      ignoring: hidden,
      child: AnimatedOpacity(
        opacity: hidden ? 0 : 1,
        duration: AppMotion.of(context, AppMotion.standard),
        curve: AppMotion.std,
        child: GlassOverNativeView(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _leading(WebChromeMetrics.button),
              const SizedBox(width: 8),
              GlassIconButton(
                icon: AppIcons.menu,
                tooltip: context.l10n.webChatsWorkspaces,
                size: WebChromeMetrics.button,
                onPressed: _loading || _error != null || _gone ? null : _toggleSidebar,
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _sideControls(EdgeInsets padding) => Positioned(
    key: const ValueKey('web-controls-side'),
    left: padding.left + (WebChromeMetrics.rail - WebChromeMetrics.button) / 2,
    top: padding.top + (WebChromeMetrics.band - WebChromeMetrics.button) / 2,
    child: GlassOverNativeView(child: _leading(WebChromeMetrics.button)),
  );

  Widget _leading(double size, {bool mark = false}) =>
      widget.leading?.call(size) ??
      (mark
          ? WebMarkButton(size: size, tooltip: context.l10n.commonBack, label: context.l10n.commonBack, onTap: _back)
          : GlassIconButton(
              icon: AppIcons.back,
              tooltip: context.l10n.commonBack,
              size: size,
              iconSize: math.min(22, size * 0.6),
              onPressed: _back,
            ));

  Widget _bar(BuildContext context, EdgeInsets padding) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Positioned(
      key: const ValueKey('web-controls-bar'),
      left: 0,
      right: 0,
      top: padding.top,
      height: WebChromeMetrics.barHeight,
      child: GlassOverNativeView(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            padding.left + WebChromeMetrics.edge,
            4,
            padding.right + WebChromeMetrics.edge,
            4,
          ),
          child: Row(
            children: [
              _leading(44),
              if (!widget.dshWeb) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: GlassSurface(
                      tier: GlassTier.chrome,
                      stadium: true,
                      grouped: true,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      child: Text.rich(
                        TextSpan(
                          text: widget.title,
                          style: theme.textTheme.titleSmall,
                          children: [
                            if (widget.subtitle case final sub?)
                              TextSpan(
                                text: ' · $sub',
                                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GlassIconButton(
                  icon: AppIcons.refresh,
                  tooltip: context.l10n.webRefresh,
                  onPressed: () => _gone ? _reopen() : unawaited(_controller.reload()),
                ),
                const SizedBox(width: 8),
                GlassIconButton(
                  icon: AppIcons.browser,
                  tooltip: widget.allowOpenExternal
                      ? context.l10n.webOpenInBrowser
                      : (widget.externalDisabledReason ?? context.l10n.webBrowserUnavailable),
                  onPressed: widget.allowOpenExternal ? () => unawaited(_openExternal()) : null,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class RendererGone extends StatelessWidget {
  const RendererGone({super.key, required this.label, required this.onReopen});

  final String label;
  final VoidCallback onReopen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary);
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: style),
          Text(' · ', style: style),
          TextButton(
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 40),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: theme.textTheme.bodyMedium,
            ),
            onPressed: onReopen,
            child: Text(context.l10n.webReopen),
          ),
        ],
      ),
    );
  }
}

class _LoadError extends StatefulWidget {
  const _LoadError({required this.detail, required this.onRetry});

  final String detail;
  final VoidCallback onRetry;

  @override
  State<_LoadError> createState() => _LoadErrorState();
}

class _LoadErrorState extends State<_LoadError> {
  bool _detail = false;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyView(
              icon: AppIcons.offline,
              title: context.l10n.webPageNotOpened,
              message: context.l10n.webCheckConnection,
              action: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
                onPressed: widget.onRetry,
                child: Text(context.l10n.commonRetry),
              ),
            ),
            if (widget.detail.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: colors.textTertiary),
                onPressed: () => setState(() => _detail = !_detail),
                child: Text(_detail ? context.l10n.commonCollapse : context.l10n.commonDetails),
              ),
              ExpandReveal(
                open: _detail,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 40),
                  child: SelectableText(
                    widget.detail,
                    textAlign: TextAlign.center,
                    style: AppType.monoLabel(color: colors.textTertiary),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class DshWebLink {
  _WebViewPageState? _page;
  bool _retired = false;
  Completer<WebComposeResult>? _composing;
  final _correlateComposeReplies = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  final _composeReplies = <String, Completer<WebComposeResult>>{};
  int _composeNumber = 0;

  final _queued = <String>[];

  bool get attached => _page != null;

  void retire() {
    _retired = true;
    _queued.clear();
    _page?._pendingScripts.clear();
    _page = null;
    for (final reply in [?_composing, ..._composeReplies.values]) {
      if (!reply.isCompleted) reply.complete(const WebComposeResult());
    }
  }

  void _attach(_WebViewPageState page) {
    if (_retired) return;
    _page = page;
    final queued = [..._queued];
    _queued.clear();
    for (final script in queued) {
      unawaited(page._run(script));
    }
  }

  Future<void> _send(String script) async {
    if (_retired) return;
    final page = _page;
    if (page == null) {
      _queued.add(script);
    } else {
      await page._run(script);
    }
  }

  void _detach(_WebViewPageState page) {
    if (_page == page) _page = null;
  }

  Future<void> open(DshWebTarget target) => _send(target.openScript);

  Future<WebComposeResult> compose(
    String text, {
    List<({String name, String? type, String base64})> files = const [],
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (_retired) return const WebComposeResult();
    final done = Completer<WebComposeResult>();
    final requestId = _correlateComposeReplies ? '${++_composeNumber}' : null;
    if (requestId == null) {
      _composing = done;
    } else {
      _composeReplies[requestId] = done;
    }
    final draft = {
      'requestId': ?requestId,
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) 'composerAttachmentCount': true,
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) 'requireOpenedTarget': true,
      'text': text,
      'files': [
        for (final f in files) {'name': f.name, 'type': ?f.type, 'data': f.base64},
      ],
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) 'guardTextFallback': true,
    };
    final script = 'window.__dshAppCompose && window.__dshAppCompose(${jsonEncode(draft)});';
    try {
      await _send(script);
      return await done.future.timeout(timeout, onTimeout: () => const WebComposeResult());
    } finally {
      if (requestId != null) {
        _composeReplies.remove(requestId);
        _queued.remove(script);
        _page?._pendingScripts.remove(script);
      }
    }
  }

  void _composed(String message) {
    Completer<WebComposeResult>? done;
    if (_correlateComposeReplies) {
      try {
        final reply = jsonDecode(message);
        if (reply is! Map || reply['requestId'] is! String) return;
        done = _composeReplies.remove(reply['requestId']);
      } on FormatException {
        return;
      }
    } else {
      done = _composing;
    }
    if (done == null || done.isCompleted) return;
    done.complete(WebComposeResult.parse(message));
  }
}

class WebComposeResult {
  const WebComposeResult({this.text = false, this.files = 0});

  static WebComposeResult parse(String message) {
    try {
      final json = jsonDecode(message);
      if (json is! Map) return const WebComposeResult();
      final files = json['files'];
      return WebComposeResult(text: json['text'] == true, files: files is int ? files : 0);
    } on FormatException {
      return const WebComposeResult();
    }
  }

  final bool text;

  final int files;
}

class DshWebState {
  const DshWebState(this.sessionId);

  static DshWebState? parse(String message) {
    try {
      final json = jsonDecode(message);
      if (json is! Map || !json.containsKey('session')) return null;
      final id = json['session'];
      if (id == null) return const DshWebState(null);
      if (id is! String || id.isEmpty || id.length > 200) return null;
      return DshWebState(id);
    } on FormatException {
      return null;
    }
  }

  final String? sessionId;
}
