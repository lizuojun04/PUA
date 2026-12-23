import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../launch/launch_video.dart';
import 'clip_texture.dart';

final wallpaperVideoProvider = Provider.autoDispose.family<WallpaperVideo, String>((ref, path) {
  final video = WallpaperVideo(path);
  final link = ref.keepAlive();
  Timer? linger;
  ref.onCancel(() {
    video.active = false;
    linger?.cancel();
    final hold = WallpaperVideo.linger;
    if (hold <= Duration.zero || video._failed) {
      link.close();
    } else {
      linger = Timer(hold, link.close);
    }
  });
  ref.onResume(() {
    linger?.cancel();
    linger = null;
    video.active = true;
  });
  ref.onDispose(() {
    linger?.cancel();
    linger = null;
    video.dispose();
  });
  return video;
});

class WallpaperVideo extends ChangeNotifier implements ClipTexture, ClipListener {
  WallpaperVideo(this.path, {LaunchClipChannel? channel}) : _channel = channel ?? LaunchClipChannel.instance {
    _life = AppLifecycleListener(onStateChange: _lifecycle);
    unawaited(_open());
  }

  @visibleForTesting
  static Duration linger = const Duration(seconds: 15);

  final String path;
  final LaunchClipChannel _channel;
  late final AppLifecycleListener _life;

  int? _texture;
  int _rotation = 0;
  bool _showing = false;
  bool _failed = false;
  bool _disposed = false;
  bool _playing = false;
  bool _active = true;
  double _volume = 0;

  bool _front = switch (WidgetsBinding.instance.lifecycleState) {
    AppLifecycleState.paused || AppLifecycleState.hidden || AppLifecycleState.detached => false,
    _ => true,
  };

  @override
  int? get texture => _showing ? _texture : null;

  @override
  int get quarterTurns => _rotation ~/ 90;

  bool get active => _active;
  set active(bool value) {
    if (_disposed || value == _active) return;
    _active = value;
    _follow();
  }

  double get volume => _volume;
  set volume(double value) {
    final v = value.clamp(0.0, 1.0);
    if (v == _volume) return;
    _volume = v;
    if (_texture case final id?) unawaited(_channel.setVolume(id, v));
  }

  Future<void> _open() async {
    final opened = await _channel.open(path, loop: true, volume: _volume);
    if (opened == null) {
      _failed = true;
      return;
    }
    final id = opened.texture;
    if (_disposed) {
      unawaited(_channel.close(id));
      return;
    }
    _texture = id;
    _rotation = opened.rotation;
    _channel.listen(id, this);
    if (opened.showing) clipShowing();
    unawaited(_channel.setVolume(id, _volume));
    _follow();
  }

  void _lifecycle(AppLifecycleState state) {
    _front = switch (state) {
      AppLifecycleState.paused || AppLifecycleState.hidden || AppLifecycleState.detached => false,
      AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    };
    _follow();
  }

  void _follow() {
    final id = _texture;
    final want = _front && _active;
    if (id == null || _disposed || _playing == want) return;
    _playing = want;
    unawaited(want ? _channel.play(id) : _channel.pause(id));
  }

  @override
  void clipShowing() {
    if (_showing || _disposed) return;
    _showing = true;
    notifyListeners();
  }

  @override
  void clipDone() {}

  @override
  void dispose() {
    _disposed = true;
    _life.dispose();
    if (_texture case final id?) unawaited(_channel.close(id));
    super.dispose();
  }
}
