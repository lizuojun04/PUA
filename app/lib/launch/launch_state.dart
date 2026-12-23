
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'custom_launch.dart';
import 'launch_media.dart';
import 'startup_trace.dart';

class LaunchSnapshot {
  const LaunchSnapshot({
    required this.sdk,
    required this.systemSplash,
    required this.iconPx,
    required this.background,
    required this.backgroundBottom,
    required this.dark,
    this.icon,
    this.coldEngine = false,
    this.systemIcon = true,
    this.motionAfterReady = false,
  });

  final int sdk;

  final bool systemSplash;

  final int iconPx;

  final ui.Image? icon;

  final Color background;
  final Color backgroundBottom;

  final bool dark;

  final bool coldEngine;

  final bool systemIcon;

  final bool motionAfterReady;

  bool get flat => sdk >= 31;

  Rect iconRect(Size size, double dpr) {
    final width = (size.width * dpr).round();
    final height = (size.height * dpr).round();
    final left = (width - iconPx) ~/ 2;
    final top = (height - iconPx) ~/ 2;
    return Rect.fromLTWH(left / dpr, top / dpr, iconPx / dpr, iconPx / dpr);
  }

  static Future<LaunchSnapshot?> fromMap(Map<Object?, Object?>? raw) async {
    if (raw == null || raw['active'] != true) return null;
    final sdk = raw['sdk'];
    final iconPx = raw['iconPx'];
    final background = raw['background'];
    if (sdk is! int || iconPx is! int || iconPx <= 0 || background is! int) return null;
    final bottom = raw['backgroundBottom'];
    final pixels = raw['icon'];
    ui.Image? icon;
    if (pixels is Uint8List && pixels.length == iconPx * iconPx * 4) {
      icon = await _decode(pixels, iconPx);
    }
    return LaunchSnapshot(
      sdk: sdk,
      systemSplash: raw['systemSplash'] == true,
      iconPx: iconPx,
      icon: icon,
      background: Color(background),
      backgroundBottom: Color(bottom is int ? bottom : background),
      dark: raw['dark'] == true,
      coldEngine: raw['coldEngine'] == true,
      systemIcon: raw['systemIcon'] != false,
      motionAfterReady: raw['motionAfterReady'] == true,
    );
  }

  static Future<ui.Image?> _decode(Uint8List rgba, int side) {
    final done = Completer<ui.Image?>();
    try {
      ui.decodeImageFromPixels(rgba, side, side, ui.PixelFormat.rgba8888, done.complete);
    } catch (_) {
      done.complete(null);
    }
    return done.future.timeout(const Duration(milliseconds: 400), onTimeout: () => null);
  }
}

class LaunchChannel {
  const LaunchChannel([this.channel = const MethodChannel('dsh/launch')]);

  final MethodChannel channel;

  Future<Map<Object?, Object?>?> begin() => _call<Map<Object?, Object?>>('begin');

  Future<bool> reveal() async => await _call<bool>('reveal') ?? false;

  Future<void> mark(String name) => _call<void>('mark', {'name': name});

  Future<void> done() => _call<void>('done');

  Future<Map<Object?, Object?>?> snapshot() => _call<Map<Object?, Object?>>('snapshot');

  void listen(void Function(Rect? icon, {bool removed}) onSystemSplash) {
    channel.setMethodCallHandler((call) async {
      if (call.method != 'systemSplash') return;
      final raw = call.arguments;
      final icon = raw is Map ? raw['icon'] : null;
      final removed = raw is Map && raw['removed'] == true;
      onSystemSplash(
        removed: removed,
        icon is List && icon.length == 4 && icon.every((v) => v is num)
            ? Rect.fromLTWH(
                (icon[0] as num).toDouble(),
                (icon[1] as num).toDouble(),
                (icon[2] as num).toDouble(),
                (icon[3] as num).toDouble(),
              )
            : null,
      );
    });
  }

  void stopListening() => channel.setMethodCallHandler(null);

  Future<T?> _call<T>(String method, [Object? arguments]) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

enum LaunchPhase {
  cover,

  playing,

  leaving,

  gone,
}

class LaunchController extends ChangeNotifier {
  LaunchController({
    required this.snapshot,
    this.custom,
    this.channel = const LaunchChannel(),
    this.handOverWait = const Duration(milliseconds: 700),
    this.native = true,
  });

  static final active = ValueNotifier<LaunchController?>(null);

  final LaunchSnapshot snapshot;

  final CustomLaunch? custom;

  final LaunchChannel channel;

  final Duration handOverWait;

  final bool native;

  LaunchPhase _phase = LaunchPhase.cover;
  LaunchPhase get phase => _phase;

  Rect? _measured;
  late bool _systemIcon = snapshot.systemIcon;
  bool _ready = false;
  bool _firstFrame = false;
  bool _handingOver = false;
  Timer? _handOverTimer;
  bool _engineReady = false;
  bool _motionDone = false;
  bool _reduced = false;
  bool _skipped = false;
  LaunchMedia? _media;
  bool _mediaFailed = false;

  LaunchMedia? get media => _media;

  bool get mediaFailed => _mediaFailed;

  bool get showsCustom => custom != null && !_mediaFailed;

  final _mediaDone = Completer<void>();

  Future<void> get mediaDone => _mediaDone.future;

  void mediaFinished() {
    if (!_mediaDone.isCompleted) _mediaDone.complete();
  }

  Rect iconSquare(Size size, double dpr) => _measured ?? snapshot.iconRect(size, dpr);

  bool get systemIcon => _systemIcon;

  static bool _gaveUp = false;

  static void giveUp() => _gaveUp = true;

  @visibleForTesting
  static void resetGaveUp() => _gaveUp = false;

  static Future<LaunchController?> begin({LaunchChannel channel = const LaunchChannel(), Size? screen}) async {
    try {
      final customFuture = CustomLaunch.load().catchError((Object _) => null);
      unawaited(customFuture);
      final snapshot = await LaunchSnapshot.fromMap(await channel.begin());
      if (snapshot == null) return null;
      final stored = await customFuture;
      final custom = stored != null && stored.on ? stored : null;
      if (_gaveUp) {
        snapshot.icon?.dispose();
        return null;
      }
      final controller = LaunchController(snapshot: snapshot, custom: custom, channel: channel);
      channel.listen(controller.handOver);
      if (custom != null) unawaited(controller.openMedia(screen ?? _screen()));
      active.value = controller;
      return controller;
    } catch (_) {
      unawaited(channel.done());
      return null;
    }
  }

  static Size _screen() {
    final views = ui.PlatformDispatcher.instance.views;
    return views.isEmpty ? const Size(1080, 2400) : views.first.physicalSize;
  }

  Future<void> openMedia(Size screen) async {
    final custom = this.custom;
    if (custom == null) return;
    final media = await LaunchMedia.open(custom, screen: screen);
    if (_phase == LaunchPhase.gone) {
      media?.dispose();
      return;
    }
    if (media == null) {
      _mediaFailed = true;
    } else {
      _media = media;
    }
    notifyListeners();
    _leaveIfDone();
  }

  @visibleForTesting
  void useMedia(LaunchMedia media) {
    _media = media;
    notifyListeners();
  }

  void firstFrame() {
    if (_firstFrame) return;
    _firstFrame = true;
    if (native) unawaited(channel.mark('firstFrame'));
    if (snapshot.motionAfterReady) {
      _handOverTimer = Timer(readyCap, _play);
      return;
    }
    if (!snapshot.systemSplash) return _play();
    _handOverTimer = Timer(handOverWait, _play);
  }

  Future<void> handOver(Rect? icon, {bool removed = false}) async {
    if (_handingOver || _phase == LaunchPhase.gone) return;
    _handingOver = true;
    _handOverTimer?.cancel();
    if (removed) return _play();
    if (_phase == LaunchPhase.cover) {
      _measured = icon;
      _systemIcon = icon != null;
      notifyListeners();
      SchedulerBinding.instance.scheduleFrame();
      await SchedulerBinding.instance.endOfFrame;
      SchedulerBinding.instance.scheduleFrame();
      await SchedulerBinding.instance.endOfFrame;
    }
    await channel.reveal();
    if (native) unawaited(channel.mark('handedOver'));
    _play();
  }

  void ready() {
    if (_ready) return;
    _ready = true;
    if (native) unawaited(channel.mark('ready'));
    if (_phase == LaunchPhase.playing) {
      _leaveIfDone();
    } else if (_phase == LaunchPhase.cover && _firstFrame && snapshot.motionAfterReady) {
      _play();
    } else if (_phase == LaunchPhase.cover && _firstFrame && !_handingOver && !_coldHold) {
      _handOverTimer?.cancel();
      _handOverTimer = Timer(readyWait, _play);
    }
  }

  static const readyWait = Duration(milliseconds: 200);

  static const readyCap = Duration(milliseconds: 1200);

  bool get _coldHold => !_skipped && !_reduced;

  bool get holds => _coldHold && !_motionDone;

  bool launchFelt = false;

  void skip() {
    if (_skipped || _phase == LaunchPhase.leaving || _phase == LaunchPhase.gone) return;
    _skipped = true;
    if (native) unawaited(channel.mark('skipped'));
    if (_phase != LaunchPhase.playing) return;
    _phase = LaunchPhase.leaving;
    notifyListeners();
  }

  void engineReady() {
    if (_engineReady) return;
    _engineReady = true;
    if (native) unawaited(channel.mark('engine'));
  }

  void motionDone() {
    if (_motionDone) return;
    _motionDone = true;
    _leaveIfDone();
  }

  bool get reduced => _reduced;
  set reduced(bool value) {
    if (_reduced == value) return;
    _reduced = value;
    _leaveIfDone();
  }

  void _leaveIfDone() {
    if (_phase != LaunchPhase.playing || !_ready || holds) return;
    _phase = LaunchPhase.leaving;
    notifyListeners();
  }

  void _play() {
    _handOverTimer?.cancel();
    if (_phase != LaunchPhase.cover) return;
    _phase = _skipped ? LaunchPhase.leaving : LaunchPhase.playing;
    notifyListeners();
    _leaveIfDone();
  }

  void gone() {
    if (_phase == LaunchPhase.gone) return;
    _phase = LaunchPhase.gone;
    _handOverTimer?.cancel();
    if (native) {
      channel.stopListening();
      unawaited(channel.done());
      if (_ready) StartupTrace.finished();
    }
    if (identical(active.value, this)) active.value = null;
    notifyListeners();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _media?.dispose();
      _media = null;
      snapshot.icon?.dispose();
    });
  }
}
