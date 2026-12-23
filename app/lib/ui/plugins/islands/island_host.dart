import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../plugins/seams/seat_models.dart';
import '../../../state/hosts_state.dart';
import 'island_assets.dart';
import 'island_budget.dart';
import 'island_gate.dart';
import 'island_handle.dart';
import 'island_messages.dart';
import 'island_platform.dart';
import 'island_theme.dart';

class IslandHost extends ChangeNotifier {
  IslandHost({IslandPlatform? platform, IslandAssets? assets, this.islandMb = IslandBudgetRules.extraIslandMb})
    : platform = platform ?? IslandPlatform.instance,
      assets = assets ?? IslandAssets.shared {
    _events = this.platform.events.listen(_onPlatform);
    _lifecycle = AppLifecycleListener(onHide: _onHide, onShow: _onShow);
    unawaited(_loadDevice());
  }

  final IslandPlatform platform;
  final IslandAssets assets;

  final int islandMb;

  final _live = <String, IslandHandle>{};

  final _failed = <String, Timer>{};
  final _hiddenTimers = <String, Timer>{};
  StreamSubscription<IslandPlatformEvent>? _events;
  AppLifecycleListener? _lifecycle;
  Timer? _backgroundTimer;
  bool _background = false;

  IslandDevice get device => _device;
  IslandDevice _device = IslandDevice.unknown;

  bool get supported => _device.totalMem > 0;

  int? maxOverride;

  int get max => maxOverride ?? maxLiveIslands(_device, islandMb: islandMb);

  bool get rendererLost => _rendererLost;
  bool _rendererLost = false;

  Iterable<IslandHandle> get live => _live.values;

  Future<void> _loadDevice() async {
    _device = await platform.device();
    if (kDebugMode) debugPrint('[island] device: webView=${_device.webView ?? 'unknown'}');
    notifyListenersIfLive();
  }

  List<LiveIsland> get _liveView => [
    for (final h in _live.values)
      if (h.phase != IslandPhase.closed)
        LiveIsland(key: h.spec.key, form: h.spec.form, visible: h.visible && h.views > 0, lastSeen: h.lastSeen),
  ];

  IslandBudgetSnapshot snapshot({required bool Function(IslandSpec spec) allowHost}) {
    return IslandBudgetSnapshot(
      supported: supported,
      max: max,
      live: _liveView,
      rendererLost: _rendererLost,
      failed: {..._failed.keys},
      allowHost: allowHost,
    );
  }

  bool hasRoomFor(IslandSpec spec) =>
      supported && !_rendererLost && evictionsFor(spec.form, _liveView, max, key: spec.key) != null;

  Future<IslandHandle?> acquire(
    IslandSpec spec, {
    required Uri url,
    required IslandTheme theme,
    List<String> labels = const [],
    bool visible = true,
  }) async {
    final warm = _live[spec.key];
    if (warm != null && warm.phase != IslandPhase.closed && warm.phase != IslandPhase.failed && warm.url == url) {
      attachView(warm);
      setVisible(warm, visible);
      return warm;
    }
    if (warm != null) await _close(warm);
    if (!supported || _rendererLost) return null;
    final book = await assets.recipes;
    final target = book.targetFor(spec, labels: labels);
    if (target == null) return null;
    if (_live.containsKey(spec.key)) return acquire(spec, url: url, theme: theme, labels: labels, visible: visible);
    final evict = evictionsFor(spec.form, _liveView, max, key: spec.key);
    if (evict == null) return null;
    for (final key in evict) {
      final handle = _live[key];
      if (handle != null) {
        handle.giveUp(IslandFailure.evicted);
        unawaited(_close(handle));
      }
    }
    final handle =
        IslandHandle(
            spec: spec,
            url: url,
            target: target,
            recipe: book.recipeFor(spec.slot),
            book: book,
            assets: assets,
            platform: platform,
            theme: theme,
            onPhase: _onPhase,
          )
          ..views = 1
          ..visible = visible
          ..lastSeen = DateTime.now();
    _live[spec.key] = handle;
    if (!visible || _background) unawaited(handle.pause());
    notifyListeners();
    await handle.start();
    return handle;
  }

  void _onPhase(IslandHandle handle) {
    if (handle.phase == IslandPhase.failed) {
      final failure = handle.failure;
      final memory = failure == null ? null : IslandBudgetRules.memoryFor(failure);
      if (memory != null) {
        final key = handle.spec.key;
        _failed.remove(key)?.cancel();
        _failed[key] = Timer(memory, () {
          _failed.remove(key);
          notifyListenersIfLive();
        });
      }
      unawaited(_close(handle));
    }
  }

  bool _disposed = false;

  void notifyListenersIfLive() {
    if (!_disposed) notifyListeners();
  }

  void attachView(IslandHandle handle) {
    handle.views++;
    handle.lastSeen = DateTime.now();
    _hiddenTimers.remove(handle.spec.key)?.cancel();
    if (handle.visible && !_background) unawaited(handle.resume());
    notifyListeners();
  }

  void detachView(IslandHandle handle) {
    handle.views = (handle.views - 1).clamp(0, 1 << 20);
    handle.lastSeen = DateTime.now();
    if (handle.views == 0) {
      handle.visible = false;
      unawaited(handle.pause());
      final grace = handle.spec.form == IslandForm.probe || handle.spec.form == IslandForm.overlay
          ? Duration.zero
          : IslandBudgetRules.hiddenGrace;
      _hiddenTimers.remove(handle.spec.key)?.cancel();
      _hiddenTimers[handle.spec.key] = Timer(grace, () {
        _hiddenTimers.remove(handle.spec.key);
        if (handle.views == 0) unawaited(_close(handle));
      });
    }
    notifyListeners();
  }

  void setVisible(IslandHandle handle, bool visible) {
    if (handle.visible == visible) return;
    handle.visible = visible;
    handle.lastSeen = DateTime.now();
    if (!visible) {
      unawaited(handle.pause());
    } else if (!_background) {
      unawaited(handle.resume());
    }
    notifyListeners();
  }

  void reopen() {
    if (!_rendererLost) return;
    _rendererLost = false;
    notifyListeners();
  }

  Future<void> _close(IslandHandle handle, {IslandFailure? because}) async {
    _hiddenTimers.remove(handle.spec.key)?.cancel();
    if (_live[handle.spec.key] == handle) _live.remove(handle.spec.key);
    notifyListeners();
    await handle.close(because: because);
  }

  Future<void> closeWhere(bool Function(IslandHandle h) test, IslandFailure because) async {
    for (final handle in [..._live.values.where(test)]) {
      handle.giveUp(because);
      await _close(handle, because: because);
    }
  }

  void _onPlatform(IslandPlatformEvent event) {
    switch (event) {
      case IslandRendererGone():
        _rendererLost = true;
        unawaited(closeWhere((_) => true, IslandFailure.renderer));
      case IslandTrimMemory(:final level):
        if (level >= 10) {
          unawaited(closeWhere((h) => !(h.visible && h.views > 0) || _background, IslandFailure.evicted));
        }
    }
  }

  void _onHide() {
    _background = true;
    for (final h in _live.values) {
      unawaited(h.pause());
    }
    _backgroundTimer?.cancel();
    _backgroundTimer = Timer(IslandBudgetRules.backgroundGrace, () {
      unawaited(closeWhere((_) => true, IslandFailure.evicted));
    });
  }

  void _onShow() {
    _background = false;
    _backgroundTimer?.cancel();
    _backgroundTimer = null;
    for (final h in _live.values) {
      if (h.visible && h.views > 0) unawaited(h.resume());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in _failed.values) {
      t.cancel();
    }
    unawaited(_events?.cancel());
    _lifecycle?.dispose();
    _backgroundTimer?.cancel();
    for (final t in _hiddenTimers.values) {
      t.cancel();
    }
    for (final h in [..._live.values]) {
      unawaited(h.close());
    }
    _live.clear();
    super.dispose();
  }
}

final islandHostProvider = Provider<IslandHost>((ref) {
  final host = IslandHost();
  ref.onDispose(host.dispose);
  return host;
});

final liveIslandBudgetProvider = Provider<IslandBudget>((ref) {
  final host = ref.watch(islandHostProvider);
  void changed() => ref.invalidateSelf();
  host.addListener(changed);
  ref.onDispose(() => host.removeListener(changed));
  final active = ref.watch(activeHostProvider);
  final gates = <HostRef, bool>{
    HostRef.local: ref.watch(islandHostGateProvider(HostRef.local)),
    active: ref.watch(islandHostGateProvider(active)),
  };
  return host.snapshot(allowHost: (spec) => gates[spec.host] ?? false);
});
