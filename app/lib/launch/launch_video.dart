import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'custom_launch.dart';
import 'launch_media.dart';

abstract interface class ClipListener {
  void clipShowing();

  void clipDone();
}

class LaunchClipChannel {
  LaunchClipChannel._() {
    _channel.setMethodCallHandler((call) async {
      final raw = call.arguments;
      final id = raw is Map ? raw['texture'] : null;
      if (id is! int) return;
      final clip = _open[id];
      switch (call.method) {
        case 'showing':
          if (clip != null) {
            clip.clipShowing();
          } else {
            _earlyShowing.add(id);
          }
        case 'done':
          if (clip != null) {
            clip.clipDone();
          } else {
            _earlyDone.add(id);
          }
      }
    });
  }

  static final instance = LaunchClipChannel._();

  static const _channel = MethodChannel('dsh/launch_clip');
  final _open = <int, ClipListener>{};
  final _earlyShowing = <int>{};
  final _earlyDone = <int>{};

  Future<({int texture, int rotation, bool showing})?> open(String path, {bool loop = false, double volume = 0}) async {
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('open', {
        'path': path,
        'loop': loop,
        'volume': volume.clamp(0.0, 1.0),
      });
      final id = raw?['texture'];
      return id is int
          ? (texture: id, rotation: raw?['rotation'] as int? ?? 0, showing: raw?['showing'] == true)
          : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  void listen(int texture, ClipListener listener) {
    _open[texture] = listener;
    if (_earlyShowing.remove(texture)) listener.clipShowing();
    if (_earlyDone.remove(texture)) listener.clipDone();
  }

  Future<void> play(int texture) => _quiet('play', texture);

  Future<void> pause(int texture) => _quiet('pause', texture);

  Future<void> setVolume(int texture, double volume) => _quiet('volume', texture, {'volume': volume.clamp(0.0, 1.0)});

  Future<void> close(int texture) {
    _open.remove(texture);
    _earlyShowing.remove(texture);
    _earlyDone.remove(texture);
    return _quiet('close', texture);
  }

  Future<void> _quiet(String method, int texture, [Map<String, Object?> more = const {}]) async {
    try {
      await _channel.invokeMethod<Object?>(method, {'texture': texture, ...more});
    } on MissingPluginException catch (_) {} on PlatformException catch (_) {}
  }
}

class LaunchClip extends LaunchMedia implements ClipListener {
  LaunchClip._(this._poster, this._size, this._length, this._volume) {
    _life = AppLifecycleListener(onStateChange: _lifecycle);
  }

  late final AppLifecycleListener _life;

  bool _behind = _isBehind(WidgetsBinding.instance.lifecycleState);

  bool _running = false;

  final _ran = Stopwatch();

  static bool _isBehind(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.paused || AppLifecycleState.hidden || AppLifecycleState.detached => true,
    _ => false,
  };

  void _lifecycle(AppLifecycleState state) {
    _behind = _isBehind(state);
    _follow();
  }

  void _follow() {
    final id = _texture;
    final run = id != null && _wantPlay && !_disposed && !_behind && _onDone != null;
    if (run == _running) return;
    _running = run;
    _safety?.cancel();
    if (run) {
      _ran.start();
      _safety = Timer(_length - _ran.elapsed, clipDone);
      unawaited(LaunchClipChannel.instance.play(id));
    } else {
      _ran.stop();
      if (id != null && !_disposed) unawaited(LaunchClipChannel.instance.pause(id));
    }
  }

  final ui.Image _poster;
  final Size _size;

  final double _volume;

  final Duration _length;

  int? _texture;
  int _rotation = 0;
  bool _shown = false;
  bool _wantPlay = false;
  bool _ended = false;
  bool _disposed = false;
  VoidCallback? _onDone;
  Timer? _safety;

  static Future<LaunchMedia?> open(CustomLaunch custom) async {
    final poster = custom.poster;
    if (poster == null) return null;
    final codec = await ui.instantiateImageCodecFromBuffer(await ui.ImmutableBuffer.fromFilePath(poster));
    final ui.Image image;
    try {
      image = (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
    final clip = LaunchClip._(
      image,
      Size(custom.width.toDouble(), custom.height.toDouble()),
      Duration(milliseconds: (custom.durationMs ?? 60000) + 2000),
      custom.audio && custom.sound ? 1 : 0,
    );
    unawaited(clip._prepare(custom.path));
    return clip;
  }

  Future<void> _prepare(String path) async {
    final opened = await LaunchClipChannel.instance.open(path, volume: _volume);
    if (opened == null) {
      if (!_disposed) clipDone();
      return;
    }
    final id = opened.texture;
    if (_disposed) {
      unawaited(LaunchClipChannel.instance.close(id));
      return;
    }
    _texture = id;
    _rotation = opened.rotation;
    LaunchClipChannel.instance.listen(id, this);
    if (opened.showing) clipShowing();
    _follow();
  }

  @override
  void clipShowing() {
    if (_shown || _disposed) return;
    _shown = true;
    notifyListeners();
  }

  @override
  void clipDone() {
    _ended = true;
    _safety?.cancel();
    _ran.stop();
    final done = _onDone;
    _onDone = null;
    _running = false;
    done?.call();
  }

  @override
  Size get size => _size;

  @override
  Widget view() => ListenableBuilder(
    listenable: this,
    builder: (context, _) => Stack(
      fit: StackFit.expand,
      children: [
        RawImage(image: _poster, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
        if (_texture != null && _shown)
          RotatedBox(
            quarterTurns: _rotation ~/ 90,
            child: Texture(textureId: _texture!, filterQuality: FilterQuality.medium),
          ),
      ],
    ),
  );

  @override
  void play({VoidCallback? onDone}) {
    if (_wantPlay) return;
    _wantPlay = true;
    _onDone = onDone ?? () {};
    if (_ended) {
      clipDone();
      return;
    }
    _follow();
  }

  @override
  void dispose() {
    _disposed = true;
    _life.dispose();
    _safety?.cancel();
    if (_texture case final id?) unawaited(LaunchClipChannel.instance.close(id));
    _poster.dispose();
    super.dispose();
  }
}
