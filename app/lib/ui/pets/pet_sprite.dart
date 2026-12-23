import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../pets/pet_pack.dart';
import '../../pets/pet_sheets.dart';
import '../../pets/pet_state.dart';
import '../theme/motion.dart';

int petDevicePixels(PetPack pack, PetSize size, double devicePixelRatio, {double customHeight = 30}) {
  int at(double dp) => math.max(1, (dp * devicePixelRatio / pack.contentBox.height).round());
  if (size == PetSize.custom) return at(customHeight);
  int k(PetSize s) => at(s.bodyHeight);
  final small = k(PetSize.small);
  final medium = math.max(small + 1, k(PetSize.medium));
  final large = math.max(medium + 1, k(PetSize.large));
  return switch (size) {
    PetSize.small => small,
    PetSize.medium => medium,
    PetSize.large || PetSize.custom => large,
  };
}

double petScale(PetPack pack, PetSize size, double devicePixelRatio, {double customHeight = 30}) => pack.pixelArt
    ? petDevicePixels(pack, size, devicePixelRatio, customHeight: customHeight) / devicePixelRatio
    : (size == PetSize.custom ? customHeight : size.bodyHeight) / pack.contentBox.height;

const petBlend = Duration(milliseconds: 180);

class PetSprite extends StatefulWidget {
  const PetSprite({
    super.key,
    required this.pack,
    required this.anim,
    required this.scale,
    this.flip = false,
    this.onEnd,
    this.onShown,
    this.bundle,
    this.still = false,
    this.paused = false,
    this.minFrameMs = 0,
  });

  final PetPack pack;
  final PetAnimation anim;

  final double scale;

  final bool flip;
  final VoidCallback? onEnd;

  final VoidCallback? onShown;

  final AssetBundle? bundle;

  final bool still;

  final bool paused;

  final int minFrameMs;

  @override
  State<PetSprite> createState() => PetSpriteState();
}

class PetSpriteState extends State<PetSprite> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final _repaint = ValueNotifier<int>(0);
  ui.Image? _image;
  PetPack? _imagePack;

  ui.Image? _fromImage;
  PetAnimation? _fromAnim;
  int _fromFrame = 0;
  double _blend = 1;
  Ticker? _fade;

  PetAnimation? _shown;
  int _frame = 0;
  int? _pendingNextFrame;
  Timer? _timer;
  final _clock = Stopwatch()..start();
  Duration? _due;
  Duration? _remaining;
  VoidCallback? _pending;
  bool _reduced = false;
  bool _ticking = true;
  bool _appVisible = true;
  bool _ended = false;
  int _generation = 0;

  @visibleForTesting
  int get frame => _frame;

  @visibleForTesting
  PetAnimation? get shown => _shown;

  @visibleForTesting
  bool get blending => _fromImage != null;

  @override
  void initState() {
    super.initState();
    _appVisible = _visibleIn(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
  }

  static bool _visibleIn(AppLifecycleState? state) => switch (state) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasPaused = _paused;
    _appVisible = _visibleIn(state);
    if (_paused != wasPaused) _pauseChanged();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = AppMotion.reduced(context);
    final ticking = TickerMode.valuesOf(context).enabled;
    final first = _shown == null && _generation == 0;
    if (first || reduced != _reduced || ticking != _ticking) {
      _reduced = reduced;
      _ticking = ticking;
      if (first) {
        _start();
      } else {
        if (_still) _settleFade();
        _schedule();
      }
    }
  }

  @override
  void didUpdateWidget(PetSprite oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.anim != widget.anim || oldWidget.pack != widget.pack || oldWidget.still != widget.still) {
      _start();
    } else if (oldWidget.paused != widget.paused) {
      _pauseChanged();
    } else if (oldWidget.minFrameMs != widget.minFrameMs) {
      _schedule();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelTimer();
    _clock.stop();
    _stopFade();
    _fade?.dispose();
    _image?.dispose();
    _repaint.dispose();
    super.dispose();
  }

  void _start() {
    final generation = ++_generation;
    _cancelTimer();
    _ended = false;
    final pack = widget.pack;
    final anim = widget.anim;
    final ready = PetSheets.instance.peek(pack, anim);
    if (ready != null) {
      _show(anim, ready);
      return;
    }
    final bundle = widget.bundle ?? DefaultAssetBundle.of(context);
    PetSheets.instance.load(pack, anim, bundle).then((image) {
      if (!mounted || generation != _generation) {
        image.dispose();
        return;
      }
      _show(anim, image);
    }, onError: (Object _) {});
  }

  void _show(PetAnimation anim, ui.Image image) {
    final previous = _image;
    final previousAnim = _shown;
    _stopFade();
    if (previous != null &&
        previousAnim != null &&
        previousAnim != anim &&
        _imagePack == widget.pack &&
        !widget.pack.pixelArt &&
        !_still &&
        !_paused) {
      _fromImage = previous;
      _fromAnim = previousAnim;
      _fromFrame = _frame;
      _blend = 0;
      (_fade ??= createTicker(_onFade)).start();
    } else {
      previous?.dispose();
    }
    _image = image;
    _imagePack = widget.pack;
    _shown = anim;
    _frame = 0;
    _repaint.value++;
    _schedule();
    widget.onShown?.call();
  }

  void _onFade(Duration elapsed) {
    _blend = (elapsed.inMicroseconds / petBlend.inMicroseconds).clamp(0.0, 1.0);
    if (_blend >= 1) _stopFade();
    _repaint.value++;
  }

  void _settleFade() {
    if (_fromImage == null) return;
    _stopFade();
    _repaint.value++;
  }

  void _stopFade() {
    _fade?.stop();
    _fromImage?.dispose();
    _fromImage = null;
    _fromAnim = null;
    _blend = 1;
  }

  bool get _still => widget.still || _reduced || !_ticking;
  bool get _paused => widget.paused || !_appVisible;

  void _schedule() {
    _cancelTimer();
    final anim = _shown;
    if (anim == null || anim != widget.anim || _ended) return;
    if (_still) {
      if (_frame != 0) {
        _frame = 0;
        _repaint.value++;
      }
      if (!anim.loop && !widget.still) {
        _arm(Duration(milliseconds: anim.durationMs), _end);
      }
      return;
    }
    final (nextFrame, delayMs) = _nextStep(anim, _frame, widget.minFrameMs);
    _pendingNextFrame = nextFrame;
    _arm(Duration(milliseconds: delayMs), _advance);
  }

  static (int?, int) _nextStep(PetAnimation anim, int current, int minFrameMs) {
    final frames = anim.frames;
    if (minFrameMs <= 0 || !anim.loop || frames.length <= 1) {
      final next = current + 1 >= frames.length ? (anim.loop ? 0 : null) : current + 1;
      return (next, frames[current].ms);
    }
    var index = current;
    var totalMs = 0;
    var steps = 0;
    while (steps < frames.length) {
      totalMs += frames[index].ms;
      index = (index + 1) % frames.length;
      steps++;
      if (totalMs >= minFrameMs) break;
    }
    return (index, totalMs);
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
    _due = null;
    _remaining = null;
    _pending = null;
  }

  void _arm(Duration delay, VoidCallback callback) {
    _remaining = delay;
    _pending = callback;
    if (_paused) return;
    _due = _clock.elapsed + delay;
    _timer = Timer(delay, () {
      _timer = null;
      _due = null;
      _remaining = null;
      _pending = null;
      callback();
    });
  }

  void _pauseChanged() {
    if (_paused) {
      _settleFade();
      final due = _due;
      if (due != null) {
        final left = due - _clock.elapsed;
        _remaining = left.isNegative ? Duration.zero : left;
      }
      _timer?.cancel();
      _timer = null;
      _due = null;
    } else {
      final delay = _remaining;
      final callback = _pending;
      if (delay != null && callback != null) _arm(delay, callback);
    }
  }

  void _advance() {
    final anim = _shown;
    if (anim == null || !mounted) return;
    final previousCell = anim.frames[_frame].i;
    final next = _pendingNextFrame;
    if (next == null) {
      _end();
      return;
    }
    _frame = next % anim.frames.length;
    if (anim.frames[_frame].i != previousCell) _repaint.value++;
    _schedule();
  }

  void _end() {
    if (_ended) return;
    _ended = true;
    widget.onEnd?.call();
  }

  @override
  Widget build(BuildContext context) {
    final pack = widget.pack;
    final size = Size(pack.canvas.width * widget.scale, pack.canvas.height * widget.scale);
    return ExcludeSemantics(
      child: SizedBox.fromSize(
        size: size,
        child: CustomPaint(
          painter: _SpritePainter(state: this, pack: pack, scale: widget.scale, flip: widget.flip, repaint: _repaint),
        ),
      ),
    );
  }
}

class _SpritePainter extends CustomPainter {
  _SpritePainter({
    required this.state,
    required this.pack,
    required this.scale,
    required this.flip,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final PetSpriteState state;
  final PetPack pack;
  final double scale;
  final bool flip;

  @override
  void paint(Canvas canvas, Size size) {
    final image = state._image;
    final anim = state._shown;
    if (image == null || anim == null) return;
    if (flip) {
      canvas.save();
      canvas.translate(2 * pack.anchorX * scale, 0);
      canvas.scale(-1, 1);
    }
    final from = state._fromImage;
    final fromAnim = state._fromAnim;
    if (from != null && fromAnim != null && state._blend < 1) {
      final t = state._blend;
      canvas.saveLayer(Offset.zero & size, Paint());
      _draw(canvas, from, fromAnim, state._fromFrame, Paint()..color = Color.fromRGBO(0, 0, 0, 1 - t));
      _draw(
        canvas,
        image,
        anim,
        state._frame,
        Paint()
          ..color = Color.fromRGBO(0, 0, 0, t)
          ..blendMode = BlendMode.plus,
      );
      canvas.restore();
    } else {
      _draw(canvas, image, anim, state._frame, Paint());
    }
    if (flip) canvas.restore();
  }

  void _draw(Canvas canvas, ui.Image image, PetAnimation anim, int index, Paint paint) {
    final frame = anim.frames[index.clamp(0, anim.frames.length - 1)];
    final box = anim.box;
    final dst = Rect.fromLTWH(box.left * scale, box.top * scale, box.width * scale, box.height * scale);
    canvas.drawImageRect(
      image,
      anim.sourceRect(frame.i),
      dst,
      paint
        ..isAntiAlias = false
        ..filterQuality = pack.pixelArt ? FilterQuality.none : FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_SpritePainter old) =>
      old.state != state || old.pack != pack || old.scale != scale || old.flip != flip;
}
