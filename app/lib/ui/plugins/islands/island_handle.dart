import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../plugins/seams/seat_models.dart';
import '../../web/web_file_chooser.dart';
import 'island_assets.dart';
import 'island_messages.dart';
import 'island_navigation.dart';
import 'island_platform.dart';
import 'island_recipes.dart';
import 'island_theme.dart';

enum IslandPhase {
  loading,

  ready,

  failed,

  closed,
}

abstract final class IslandTiming {
  static const ready = Duration(seconds: 15);

  static const viewReady = Duration(seconds: 12);

  static const sheetReady = Duration(seconds: 8);

  static Duration? named(Object? name) => switch (name) {
    'view' => viewReady,
    'sheet' => sheetReady,
    _ => null,
  };

  static const bootMs = 9000;
  static const slotMs = 4000;

  static const requestGap = Duration(seconds: 1);

  static const themeSettle = Duration(milliseconds: 160);
}

class IslandHandle extends ChangeNotifier {
  IslandHandle({
    required this.spec,
    required this.url,
    required this.target,
    required this.recipe,
    required this.book,
    required IslandAssets assets,
    required IslandPlatform platform,
    required IslandTheme theme,
    this.onPhase,
  }) : _assets = assets, // ignore: prefer_initializing_formals
       _platform = platform, // ignore: prefer_initializing_formals
       _theme = theme, // ignore: prefer_initializing_formals
       _initialTheme = theme;

  final IslandSpec spec;

  final Uri url;

  final Map<String, Object?> target;
  final IslandRecipe? recipe;
  final IslandRecipeBook book;
  final IslandAssets _assets;
  final IslandPlatform _platform;

  final void Function(IslandHandle handle)? onPhase;

  late final WebViewController controller;
  late final _files = WebFileChooser(
    canChoose: () => _phase == IslandPhase.ready && visible && views > 0 && spec.form != IslandForm.probe,
  );

  IslandPhase get phase => _phase;
  IslandPhase _phase = IslandPhase.loading;

  IslandFailure? get failure => _failure;
  IslandFailure? _failure;

  IslandReady? get ready => _ready;
  IslandReady? _ready;

  double? get contentHeight => _contentHeight;
  double? _contentHeight;

  List<Rect> get hitRects => _hitRects;
  List<Rect> _hitRects = const [];

  int? get webViewId => _webViewId;
  int? _webViewId;

  final Stopwatch clock = Stopwatch();

  Duration? get readyAfter => _readyAfter;
  Duration? _readyAfter;

  int views = 0;
  bool get visible => _visible;
  bool _visible = false;
  set visible(bool value) {
    if (_visible == value) return;
    _visible = value;
    if (!value) _files.invalidate();
  }

  DateTime lastSeen = DateTime.now();
  bool paused = false;
  bool _wantPaused = false;
  bool _attached = false;

  IslandTheme _theme;

  final IslandTheme _initialTheme;
  EdgeInsets _insets = EdgeInsets.zero;
  Timer? _readyTimer;
  final _requests = StreamController<IslandMessage>.broadcast();

  int _load = 0;
  Timer? _requestGate;
  Timer? _themeTimer;
  IslandTheme? _sentTheme;

  Stream<IslandMessage> get requests => _requests.stream;

  Uri get _loadUrl {
    final cell = spec.cell ?? '';
    if (spec.slot == rightPaneTabSlot) {
      if (cell.isEmpty || book.officialRightbar.contains(cell)) return url;
      return url.replace(fragment: 'pua-tab=${Uri.encodeComponent(cell)}');
    }
    if (!spec.maskOfficial) return url;
    final slots = recipe?.slotsFor(spec.slot) ?? [spec.slot];
    return url.replace(fragment: 'pua-island=${slots.map(Uri.encodeComponent).join(',')}');
  }

  static const rightPaneTabSlot = 'sidebar.right.pane.tab';

  Future<void> start() async {
    clock.start();
    controller = WebViewController(onPermissionRequest: (request) => unawaited(request.deny()));
    await Future.wait<void>(
      [
        controller.setJavaScriptMode(JavaScriptMode.unrestricted),
        _files.attach(controller),
        controller.setBackgroundColor(Colors.transparent),
        controller.setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: _onNavigation,
            onPageStarted: (_) => _files.invalidate(),
            onPageFinished: (_) => unawaited(_inject()),
            onWebResourceError: (error) {
              if (kDebugMode) {
                debugPrint(
                  '[island] ${spec.slot} resource: code=${error.errorCode} '
                  'type=${error.errorType?.name ?? 'unknown'} mainFrame=${error.isForMainFrame}',
                );
              }
              if (error.isForMainFrame ?? true) _fail(IslandFailure.load);
            },
          ),
        ),
        controller.addJavaScriptChannel('DshGoIsland', onMessageReceived: (m) => _onMessage(m.message)),
      ].map((f) => f.catchError((Object _) {})),
    );
    _webViewId = _identifierOf(controller);
    final id = _webViewId;
    if (_phase == IslandPhase.closed) {
      if (id != null) {
        if (views > 0) await SchedulerBinding.instance.endOfFrame;
        await _platform.destroy(id);
      }
      return;
    }
    if (id != null) {
      await _platform.attach(id, dark: _theme.dark, textZoom: _theme.textZoom);
      if (_phase == IslandPhase.closed) return;
      _attached = true;
      if (_wantPaused && !paused) {
        paused = true;
        await _platform.pause(id);
      }
    }
    if (_phase != IslandPhase.loading) return;
    _readyTimer = Timer(recipe?.ready ?? IslandTiming.ready, () => _fail(IslandFailure.timeout));
    await controller.loadRequest(_loadUrl).catchError((Object _) => _fail(IslandFailure.load));
  }

  static int? _identifierOf(WebViewController c) {
    try {
      final Object? id = (c.platform as dynamic).webViewIdentifier;
      return id is int ? id : null;
    } catch (_) {
      return null;
    }
  }

  NavigationDecision _onNavigation(NavigationRequest request) {
    switch (islandNavigation(url, request.url, isMainFrame: request.isMainFrame)) {
      case IslandNavigation.stay:
        return NavigationDecision.navigate;
      case IslandNavigation.external:
        final uri = Uri.tryParse(request.url);
        if (uri != null) _request(IslandLink(uri));
        return NavigationDecision.prevent;
      case IslandNavigation.block:
        return NavigationDecision.prevent;
    }
  }

  Future<void> _inject() async {
    if (_phase == IslandPhase.closed || _phase == IslandPhase.failed) return;
    try {
      _load++;
      final config = await initConfig();
      await controller.runJavaScript(await _assets.openBridge);
      await controller.runJavaScript(await _assets.runtime);
      await controller.runJavaScript('window.__dshGoIsland && window.__dshGoIsland.init(${jsonEncode(config)});');
    } catch (_) {
    }
  }

  Future<Map<String, Object?>> initConfig() async => {
    'slot': spec.slot,
    'slots': ?recipe?.slots,
    'cell': spec.cell,
    'package': spec.package,
    'mode': spec.form.name,
    'mask': spec.maskOfficial && spec.slot != rightPaneTabSlot,
    'stretch': (recipe?.stretch ?? IslandStretch.none).name,
    'pad': [recipe?.padX ?? 0, recipe?.padY ?? 0],
    'labels': book.labels,
    'target': target,
    'css': await _assets.css,
    'theme': _theme.toJson(),
    'insets': {'top': _insets.top, 'bottom': _insets.bottom},
    'load': _load,
    'bootMs': IslandTiming.bootMs,
    'slotMs': IslandTiming.slotMs,
  };

  void _onMessage(String raw) {
    if (_phase == IslandPhase.closed || !_fromCurrentLoad(raw)) return;
    final message = parseIslandMessage(raw);
    switch (message) {
      case null:
        return;
      case IslandReady():
        if (_phase != IslandPhase.loading) return;
        _readyTimer?.cancel();
        _ready = message;
        _readyAfter = clock.elapsed;
        _setPhase(IslandPhase.ready);
      case IslandGaveUp(:final failure, :final detail):
        if (kDebugMode && detail.isNotEmpty) debugPrint('[island] ${spec.slot} says: ${failure.name} $detail');
        _fail(failure);
      case IslandSize(:final height):
        if (_contentHeight == height) return;
        _contentHeight = height;
        notifyListeners();
      case IslandHit(:final rects):
        _hitRects = rects;
        notifyListeners();
      case IslandLink() || IslandOpenSession():
        if (_phase == IslandPhase.ready) _request(message);
    }
  }

  bool _fromCurrentLoad(String raw) {
    if (raw.length > IslandMessageLimits.maxBytes) return false;
    try {
      final json = jsonDecode(raw);
      final load = json is Map ? json['load'] : null;
      return load is! int || load == _load;
    } on FormatException {
      return false;
    }
  }

  void _request(IslandMessage message) {
    if (_requestGate?.isActive ?? false) return;
    _requestGate = Timer(IslandTiming.requestGap, () {});
    if (!_requests.isClosed) _requests.add(message);
  }

  void _setPhase(IslandPhase phase) {
    if (_phase == phase) return;
    _phase = phase;
    notifyListeners();
    onPhase?.call(this);
  }

  void _fail(IslandFailure failure) {
    if (_phase == IslandPhase.closed || _phase == IslandPhase.failed) return;
    _files.invalidate();
    _readyTimer?.cancel();
    _failure = failure;
    if (kDebugMode) {
      debugPrint('[island] ${spec.slot} ${spec.cell ?? ''} gave up: ${failure.name}');
      if (failure != IslandFailure.evicted && failure != IslandFailure.renderer) {
        unawaited(inspect().then((i) => debugPrint('[island] ${spec.slot} trace: ${jsonEncode(i)}')));
      }
    }
    _setPhase(IslandPhase.failed);
  }

  void giveUp(IslandFailure failure) => _fail(failure);

  void setTheme(IslandTheme theme) {
    if (theme == _theme || _phase == IslandPhase.closed) return;
    _theme = theme;
    _themeTimer?.cancel();
    _themeTimer = Timer(IslandTiming.themeSettle, () => unawaited(_sendTheme()));
  }

  Future<void> _sendTheme() async {
    final theme = _theme;
    final sent = _sentTheme ?? _initialTheme;
    if (theme == sent || _phase == IslandPhase.closed) return;
    _sentTheme = theme;
    final id = _webViewId;
    if (id != null && sent.dark != theme.dark) await _platform.setDark(id, theme.dark);
    if (id != null && sent.textZoom != theme.textZoom) await _platform.setTextZoom(id, theme.textZoom);
    await _run('window.__dshGoIsland && window.__dshGoIsland.setTheme(${jsonEncode(theme.toJson())});');
  }

  Future<void> setInsets(EdgeInsets insets) async {
    if (insets == _insets) return;
    _insets = insets;
    await _run(
      'window.__dshGoIsland && window.__dshGoIsland.setInsets(${jsonEncode({'top': insets.top, 'bottom': insets.bottom})});',
    );
  }

  Future<void> _run(String script) async {
    if (_phase == IslandPhase.closed) return;
    try {
      await controller.runJavaScript(script);
    } catch (_) {}
  }

  Future<Object?> inspect() async {
    try {
      final raw = await controller.runJavaScriptReturningResult(
        'JSON.stringify(window.__dshGoIsland ? window.__dshGoIsland.inspect() : null)',
      );
      final text = raw is String ? raw : '$raw';
      final decoded = jsonDecode(text);
      return decoded is String ? jsonDecode(decoded) : decoded;
    } catch (_) {
      return null;
    }
  }

  Future<void> pause() async {
    _wantPaused = true;
    if (_phase == IslandPhase.closed || paused || !_attached) return;
    final id = _webViewId;
    if (id == null) return;
    paused = true;
    await _platform.pause(id);
  }

  Future<void> resume() async {
    _wantPaused = false;
    if (_phase == IslandPhase.closed || !paused) return;
    paused = false;
    final id = _webViewId;
    if (id != null && _attached) await _platform.resume(id);
  }

  Future<void> close({IslandFailure? because}) async {
    if (_phase == IslandPhase.closed) return;
    _files.dispose();
    _readyTimer?.cancel();
    _themeTimer?.cancel();
    _requestGate?.cancel();
    if (because != null) _failure ??= because;
    _setPhase(IslandPhase.closed);
    final id = _webViewId;
    if (id != null) {
      if (views > 0) await SchedulerBinding.instance.endOfFrame;
      await _platform.destroy(id);
    }
    await _requests.close();
  }

  @override
  void dispose() {
    _files.dispose();
    _readyTimer?.cancel();
    _themeTimer?.cancel();
    _requestGate?.cancel();
    if (!_requests.isClosed) unawaited(_requests.close());
    super.dispose();
  }
}
