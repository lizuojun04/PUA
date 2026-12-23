import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'custom_launch.dart';
import 'launch_video.dart';

abstract class LaunchMedia extends ChangeNotifier {
  Size get size;

  Widget view();

  void play({VoidCallback? onDone});

  static const stillRound = Duration(milliseconds: 1800);

  static Future<LaunchMedia?> open(CustomLaunch custom, {required Size screen}) async {
    try {
      return switch (custom.kind) {
        LaunchMediaKind.image || LaunchMediaKind.animation => await _FramesMedia.open(custom, screen),
        LaunchMediaKind.video => await LaunchClip.open(custom),
      };
    } catch (_) {
      return null;
    }
  }

  static ui.TargetImageSize targetSize(int width, int height, Size screen, LaunchFit fit, {double zoom = 1}) {
    final sx = screen.width / width;
    final sy = screen.height / height;
    final z = fit == LaunchFit.fill ? zoom.clamp(1.0, CustomLaunch.maxZoom) : 1.0;
    final scale = (fit == LaunchFit.fill ? (sx > sy ? sx : sy) : (sx < sy ? sx : sy)) * z;
    if (scale >= 1) return ui.TargetImageSize(width: width, height: height);
    return ui.TargetImageSize(
      width: (width * scale).ceil().clamp(1, width),
      height: (height * scale).ceil().clamp(1, height),
    );
  }
}

class StillLaunchMedia extends LaunchMedia {
  StillLaunchMedia(this.image, {this.owned = true});

  final ui.Image image;

  final bool owned;

  @override
  Size get size => Size(image.width.toDouble(), image.height.toDouble());

  @override
  Widget view() => RawImage(image: image, fit: BoxFit.fill, filterQuality: FilterQuality.medium);

  Timer? _timer;

  @override
  void play({VoidCallback? onDone}) {
    _timer?.cancel();
    _timer = Timer(LaunchMedia.stillRound, () => onDone?.call());
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (owned) image.dispose();
    super.dispose();
  }
}

class _FramesMedia extends LaunchMedia {
  _FramesMedia(this._codec, this._frame);

  final ui.Codec _codec;
  ui.FrameInfo _frame;
  Future<ui.FrameInfo>? _prefetch;
  int _index = 0;
  Timer? _timer;
  bool _playing = false;
  bool _disposed = false;

  static Future<_FramesMedia> open(CustomLaunch custom, Size screen) async {
    final buffer = await ui.ImmutableBuffer.fromFilePath(custom.path);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) => LaunchMedia.targetSize(w, h, screen, custom.fit, zoom: custom.zoom),
    );
    try {
      final first = await codec.getNextFrame();
      return _FramesMedia(codec, first);
    } catch (_) {
      codec.dispose();
      rethrow;
    }
  }

  @override
  Size get size => Size(_frame.image.width.toDouble(), _frame.image.height.toDouble());

  @override
  Widget view() => ListenableBuilder(
    listenable: this,
    builder: (context, _) => RawImage(image: _frame.image, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
  );

  @override
  void play({VoidCallback? onDone}) {
    if (_playing) return;
    _playing = true;
    if (_codec.frameCount <= 1) {
      _timer = Timer(LaunchMedia.stillRound, () => onDone?.call());
      return;
    }
    _schedule(onDone);
  }

  void _schedule(VoidCallback? onDone) {
    var hold = _frame.duration;
    if (hold < const Duration(milliseconds: 20)) hold = const Duration(milliseconds: 100);
    if (_index >= _codec.frameCount - 1) {
      _timer = Timer(hold, () => onDone?.call());
      return;
    }
    final next = _codec.getNextFrame()..ignore();
    _prefetch = next;
    _timer = Timer(hold, () async {
      _prefetch = null;
      try {
        final frame = await next;
        if (_disposed) {
          frame.image.dispose();
          return;
        }
        final old = _frame;
        _frame = frame;
        _index++;
        notifyListeners();
        old.image.dispose();
        _schedule(onDone);
      } catch (_) {
        if (!_disposed) onDone?.call();
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_prefetch?.then<void>((frame) => frame.image.dispose(), onError: (Object _) {}));
    _prefetch = null;
    _frame.image.dispose();
    _codec.dispose();
    super.dispose();
  }
}
