import 'dart:async';
import 'dart:io' show Platform;

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'performance_policy.dart';

class PassiveMotionHandle {
  bool _active = false;

  void setActive(bool active) {
    if (_active == active) return;
    _active = active;
    RefreshRateService.instance._adjustPassiveTickers(active ? 1 : -1);
  }

  void dispose() => setActive(false);
}

class RefreshRateService {
  RefreshRateService._();

  static final RefreshRateService instance = RefreshRateService._();

  @visibleForTesting
  static MethodChannel channel = const MethodChannel('dsh/app');

  @visibleForTesting
  static String operatingSystem = Platform.operatingSystem;

  static const idleAfter = Duration(milliseconds: 700);

  static const motionGap = Duration(milliseconds: 45);

  static const motionFrames = 2;

  static const renewEvery = Duration(seconds: 1);

  RefreshRateMode _mode = RefreshRateMode.auto;
  bool _active = false;
  bool _started = false;
  Timer? _idle;

  Duration _anchor = Duration.zero;
  DateTime _anchorAt = DateTime(0);
  Duration _heldAt = Duration.zero;
  Duration _lastFrame = Duration.zero;
  Duration _renewedAt = Duration.zero;
  int _motionRun = 0;
  int _passiveTickers = 0;
  bool _passiveFrame = false;
  bool _pointerMoved = false;
  int? _activeTickersOverride;

  RefreshRateMode get mode => _mode;

  @visibleForTesting
  int get passiveTickerCount => _passiveTickers;

  void start() {
    if (_started || _systemDecides) return;
    _started = true;
    if (!_testing) {
      WidgetsBinding.instance.addPersistentFrameCallback(_onFrame);
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointerEvent);
    }
    _sendMode();
  }

  void _onPointerEvent(PointerEvent event) {
    if (event is PointerDownEvent ||
        event is PointerMoveEvent ||
        event is PointerUpEvent ||
        event is PointerScrollEvent ||
        event is PointerPanZoomUpdateEvent) {
      _pointerMoved = true;
    }
  }

  void _adjustPassiveTickers(int delta) {
    _passiveTickers = (_passiveTickers + delta).clamp(0, 1 << 20);
  }

  void markPassiveFrame() {
    _passiveFrame = true;
  }

  static bool get _testing => Platform.environment.containsKey('FLUTTER_TEST');

  static bool get _renews => operatingSystem == 'ohos';

  static bool get _systemDecides => operatingSystem == 'ios';

  Future<void> setMode(RefreshRateMode mode) async {
    if (_mode == mode || _systemDecides) return;
    _mode = mode;
    _idle?.cancel();
    _idle = null;
    if (mode != RefreshRateMode.auto) {
      _active = false;
      _motionRun = 0;
    }
    _sendMode();
  }

  void _onFrame(Duration timeStamp) {
    final passiveFrame = _passiveFrame;
    final pointerMoved = _pointerMoved;
    _passiveFrame = false;
    _pointerMoved = false;
    if (_mode != RefreshRateMode.auto) return;
    final activeTickers = _activeTickersOverride ?? SchedulerBinding.instance.transientCallbackCount;
    if (!pointerMoved && activeTickers <= _passiveTickers && (_passiveTickers > 0 || passiveFrame)) {
      return;
    }
    _motionRun = timeStamp - _lastFrame <= motionGap ? _motionRun + 1 : 0;
    _lastFrame = timeStamp;
    if (_motionRun < motionFrames) return;
    _hold(timeStamp);
    if (_active && (!_renews || timeStamp - _renewedAt < renewEvery)) return;
    _active = true;
    _renewedAt = timeStamp;
    _sendActive(true);
  }

  void _hold(Duration timeStamp) {
    _heldAt = timeStamp;
    if (_idle != null) return;
    _anchor = timeStamp;
    _anchorAt = clock.now();
    _idle = Timer(idleAfter, _idleCheck);
  }

  void _idleCheck() {
    final lastAt = _anchorAt.add(_heldAt - _anchor);
    final left = idleAfter - clock.now().difference(lastAt);
    if (left > Duration.zero) {
      _anchor = _heldAt;
      _anchorAt = lastAt;
      _idle = Timer(left, _idleCheck);
      return;
    }
    _idle = null;
    _release();
  }

  void _release() {
    if (!_active) return;
    _active = false;
    _sendActive(false);
  }

  void _sendMode() => _send('setRefreshRateMode', {'mode': _mode.name});

  void _sendActive(bool active) => _send('setFrameActive', {'active': active});

  void _send(String method, Map<String, Object?> arguments) {
    unawaited(channel.invokeMethod<void>(method, arguments).catchError((Object _) {}));
  }

  @visibleForTesting
  void frameForTest(Duration timeStamp, {int? activeTickers, bool pointerMoved = false}) {
    _activeTickersOverride = activeTickers;
    if (pointerMoved) _pointerMoved = true;
    try {
      _onFrame(timeStamp);
    } finally {
      _activeTickersOverride = null;
    }
  }

  @visibleForTesting
  void resetForTest() {
    _idle?.cancel();
    _idle = null;
    _mode = RefreshRateMode.auto;
    _active = false;
    _started = false;
    _lastFrame = Duration.zero;
    _renewedAt = Duration.zero;
    _motionRun = 0;
    _passiveTickers = 0;
    _passiveFrame = false;
    _pointerMoved = false;
    _activeTickersOverride = null;
  }
}
