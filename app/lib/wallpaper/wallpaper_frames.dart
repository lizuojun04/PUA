import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../performance/refresh_rate.dart';

@immutable
class FrameSource {
  const FrameSource({
    required this.path,
    required this.coverWidth,
    required this.coverHeight,
    this.maxSide = 2048,
    this.loop = true,
    this.revision = 0,
  });

  final String path;

  final int coverWidth;
  final int coverHeight;

  final int maxSide;

  final bool loop;

  final int revision;

  ui.TargetImageSize target(int width, int height) {
    final cover = math.max(coverWidth / width, coverHeight / height);
    final scale = math.min(1.0, math.min(cover, maxSide / math.max(width, height)));
    return ui.TargetImageSize(
      width: math.max(1, (width * scale).round()),
      height: math.max(1, (height * scale).round()),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FrameSource &&
      other.path == path &&
      other.coverWidth == coverWidth &&
      other.coverHeight == coverHeight &&
      other.maxSide == maxSide &&
      other.loop == loop &&
      other.revision == revision;

  @override
  int get hashCode => Object.hash(path, coverWidth, coverHeight, maxSide, loop, revision);
}

class FrameLoop extends ChangeNotifier implements ValueListenable<ui.Image?> {
  FrameLoop(this._open, {this.loop = true, this.maxSide}) {
    unawaited(_advance());
  }

  final Future<ui.Codec> Function() _open;

  final bool loop;

  final int? maxSide;

  static const minInterval = Duration(milliseconds: 33);

  static const unsetInterval = Duration(milliseconds: 100);

  static Duration intervalFor(Duration duration) {
    if (duration <= Duration.zero) return unsetInterval;
    return duration < minInterval ? minInterval : duration;
  }

  ui.Image? _frame;
  ui.Codec? _codec;
  Timer? _timer;
  bool _playing = false;
  bool _decoding = false;
  bool _done = false;
  bool _disposed = false;

  @override
  ui.Image? get value => _frame;

  bool get settled => _done;

  bool get playing => _playing;
  set playing(bool value) {
    if (_disposed || value == _playing) return;
    _playing = value;
    if (value) {
      unawaited(_advance());
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _advance() async {
    _timer = null;
    if (_decoding || _done || _disposed || (_frame != null && !_playing)) return;
    _decoding = true;
    final clock = Stopwatch()..start();
    try {
      final codec = _codec ??= await _open();
      final next = await codec.getNextFrame();
      if (_disposed) {
        next.image.dispose();
        return;
      }
      final last = _frame;
      _frame = next.image;
      final side = math.max(next.image.width, next.image.height);
      _done = !loop || codec.frameCount < 2 || (maxSide != null && side > maxSide!);
      if (!_done && last != null) RefreshRateService.instance.markPassiveFrame();
      notifyListeners();
      last?.dispose();
      if (!_done && _playing) {
        final wait = intervalFor(next.duration) - clock.elapsed;
        _timer = Timer(wait.isNegative ? Duration.zero : wait, () => unawaited(_advance()));
      }
    } catch (error) {
      debugPrint('frames: unreadable: $error');
      _done = true;
      if (!_disposed) notifyListeners();
    } finally {
      _decoding = false;
      if (_done || _disposed) {
        _codec?.dispose();
        _codec = null;
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    if (!_decoding) {
      _codec?.dispose();
      _codec = null;
    }
    _frame?.dispose();
    _frame = null;
    super.dispose();
  }
}

Future<ui.Codec> openFrames(FrameSource source) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(source.path);
  return ui.instantiateImageCodecWithSize(buffer, getTargetSize: source.target);
}

final pictureFramesProvider = Provider.autoDispose.family<FrameLoop, FrameSource>((ref, source) {
  final frames = FrameLoop(() => openFrames(source), loop: source.loop, maxSide: source.maxSide);
  final lifecycle = AppLifecycleListener(onStateChange: (state) => frames.playing = _onScreen(state));
  ref.onDispose(() {
    lifecycle.dispose();
    frames.dispose();
  });
  frames.playing = _onScreen(WidgetsBinding.instance.lifecycleState);
  return frames;
});

bool _onScreen(AppLifecycleState? state) =>
    state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
