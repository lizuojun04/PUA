import 'dart:async';
import 'dart:io' show Platform, exit;

import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;
import 'package:flutter/widgets.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../l10n/l10n.dart';
import '../state/locale_state.dart' show AppLanguageController;
import 'platform.dart';
import 'window_controls.dart';

class DesktopWindow with WindowListener, TrayListener implements WindowControls {
  DesktopWindow._();

  static final instance = DesktopWindow._();

  @visibleForTesting
  static bool reachable(Rect rect, Rect area) {
    final overlap = area.intersect(rect);
    final title = area.intersect(Rect.fromLTWH(rect.left, rect.top, rect.width, 40));
    return overlap.width >= 120 && overlap.height >= 60 && title.height >= 24;
  }

  static const minimumSize = Size(880, 600);
  static const _defaultSize = Size(1180, 760);
  static const _closeToTrayKey = 'desktop.close_to_tray';
  static const _boundsKey = 'desktop.window_bounds';
  static const _maximizedKey = 'desktop.window_maximized';

  final isMaximized = ValueNotifier(false);

  @override
  ValueListenable<bool> get maximized => isMaximized;

  @override
  bool get drawsKeys => true;

  final closeToTray = ValueNotifier(true);

  final _pairRequests = StreamController<void>.broadcast();
  bool _pairPending = false;
  bool _trayReady = false;
  bool _quitting = false;
  Timer? _saveBounds;
  SharedPreferences? _prefs;

  @visibleForTesting
  bool get isTrayReady => _trayReady;

  @visibleForTesting
  void Function(int code) debugExit = exit;

  @visibleForTesting
  Duration debugQuitGrace = const Duration(milliseconds: 250);

  Stream<void> get onPairRequested => _pairRequests.stream;

  bool consumePairRequest() {
    final pending = _pairPending;
    _pairPending = false;
    return pending;
  }

  Future<void> init() async {
    if (!isDesktop) return;
    final prefs = _prefs = await SharedPreferences.getInstance();
    closeToTray.value = prefs.getBool(_closeToTrayKey) ?? !Platform.isLinux;
    AppLocale.use(
      AppLocale.resolve(AppLanguageController.initial.locale, WidgetsBinding.instance.platformDispatcher.locales),
    );
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);
    windowManager.addListener(this);
    final bounds = await _storedBounds(prefs);
    final maximized = prefs.getBool(_maximizedKey) ?? false;
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        size: bounds?.size ?? _defaultSize,
        minimumSize: minimumSize,
        center: bounds == null,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
      () async {
        if (bounds != null) await windowManager.setBounds(bounds);
        if (maximized) await windowManager.maximize();
        await windowManager.show();
        await windowManager.focus();
      },
    );
    isMaximized.value = maximized;
    await _initTray();
  }

  Future<void> setCloseToTray(bool value) async {
    closeToTray.value = value;
    await _prefs?.setBool(_closeToTrayKey, value);
  }

  Widget dragArea({required Widget child}) => isDesktop ? DragToMoveArea(child: child) : child;

  Widget resizeArea({required Widget child}) => isDesktop ? DragToResizeArea(child: child) : child;

  @override
  void minimize() => unawaited(windowManager.minimize());

  @override
  void startDragging() => unawaited(windowManager.startDragging());

  @override
  void toggleMaximize() => unawaited(_toggleMaximize());

  Future<void> _toggleMaximize() async {
    final maximized = await windowManager.isMaximized();
    if (maximized) {
      await windowManager.unmaximize();
      isMaximized.value = false;
    } else {
      await windowManager.maximize();
      isMaximized.value = true;
    }
  }

  @override
  void close() => unawaited(closeToTray.value && _trayReady ? windowManager.hide() : quit());

  Future<void> bringForward() async {
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> quit() async {
    if (_quitting) return;
    _quitting = true;
    try {
      await _saveNow();
    } on Object catch (_) {}
    await _destroyTray();
    windowManager.removeListener(this);
    try {
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } on Object catch (_) {}
    if (debugQuitGrace > Duration.zero) {
      await Future<void>.delayed(debugQuitGrace);
    }
    debugExit(0);
  }

  Future<Rect?> _storedBounds(SharedPreferences prefs) async {
    final raw = prefs.getStringList(_boundsKey);
    if (raw == null || raw.length != 4) return null;
    final v = raw.map(double.tryParse).toList();
    if (v.any((e) => e == null)) return null;
    final rect = Rect.fromLTWH(v[0]!, v[1]!, v[2]!, v[3]!);
    if (rect.width < minimumSize.width || rect.height < minimumSize.height) return null;
    final displays = await screenRetriever.getAllDisplays();
    final visible = displays.any((d) {
      final area = (d.visiblePosition ?? Offset.zero) & (d.visibleSize ?? d.size);
      return reachable(rect, area);
    });
    return visible ? rect : null;
  }

  Future<void> _initTray() async {
    try {
      await trayManager.setIcon('desktop/app_icon.png');
      await _setTrayMenu(appL10n);
      trayManager.addListener(this);
      _trayReady = true;
    } on Object catch (e, s) {
      debugPrint('Tray unavailable: $e\n$s');
    }
  }

  Future<void> _destroyTray() async {
    if (!_trayReady) return;
    _trayReady = false;
    try {
        trayManager.removeListener(this);
        await trayManager.destroy();
    } on Object catch (_) {}
  }

  Future<void> _setTrayMenu(L10n l10n) => trayManager.setContextMenu(
    Menu(
      items: [
        MenuItem(key: 'open', label: l10n.desktopWindowTrayOpen),
        MenuItem(key: 'pair', label: l10n.desktopWindowTrayPair),
        MenuItem.separator(),
        MenuItem(key: 'quit', label: l10n.desktopWindowTrayQuit),
      ],
    ),
  );

  Future<void> refreshTrayMenu({Locale? locale}) async {
    if (!_trayReady) return;
    final l10n = locale == null ? appL10n : AppLocale.lookup(locale);
    try {
        await _setTrayMenu(l10n);
    } on Object catch (_) {}
  }

  void _handleTrayAction(String key) {
    switch (key) {
      case 'open':
        unawaited(bringForward());
      case 'pair':
        _pairPending = !_pairRequests.hasListener;
        unawaited(bringForward());
        _pairRequests.add(null);
      case 'quit':
        unawaited(quit());
    }
  }

  @visibleForTesting
  Future<void> debugInitTray() => _initTray();

  @visibleForTesting
  void debugReset() {
    _saveBounds?.cancel();
    _saveBounds = null;
    _prefs = null;
    _pairPending = false;
    _trayReady = false;
    _quitting = false;
    closeToTray.value = true;
    isMaximized.value = false;
    debugExit = exit;
    debugQuitGrace = const Duration(milliseconds: 250);
  }

  Future<void> _saveNow() async {
    _saveBounds?.cancel();
    final prefs = _prefs;
    if (prefs == null) return;
    final maximized = await windowManager.isMaximized();
    await prefs.setBool(_maximizedKey, maximized);
    if (maximized || await windowManager.isMinimized()) return;
    final r = await windowManager.getBounds();
    await prefs.setStringList(_boundsKey, [r.left, r.top, r.width, r.height].map((e) => e.toString()).toList());
  }

  void _saveSoon() {
    _saveBounds?.cancel();
    _saveBounds = Timer(const Duration(milliseconds: 500), () => unawaited(_saveNow()));
  }

  @override
  void onWindowClose() => close();

  @override
  void onWindowMaximize() {
    isMaximized.value = true;
    _saveSoon();
  }

  @override
  void onWindowUnmaximize() {
    isMaximized.value = false;
    _saveSoon();
  }

  @override
  void onWindowResized() => _saveSoon();

  @override
  void onWindowMoved() => _saveSoon();

  @override
  void onTrayIconMouseDown() => unawaited(bringForward());

  @override
  void onTrayIconRightMouseDown() => unawaited(trayManager.popUpContextMenu());

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final key = menuItem.key;
    if (key != null) _handleTrayAction(key);
  }
}
