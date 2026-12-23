// Portions derived from Libraries.dev Bot avatars (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../theme/motion.dart';
import 'bot_avatar_bakery.dart';
import 'bot_avatar_color.dart';
import 'bot_avatar_engine.dart';
import 'bot_avatar_fur.dart';
import 'bot_avatar_paint.dart';
import 'bot_avatar_types.dart';

export 'bot_avatar_engine.dart' show BotAvatarJump, BotAvatarPose, BotAvatarSim;
export 'bot_avatar_fur.dart' show FurStyle;
export 'bot_avatar_types.dart';

enum BotAvatarPalette {
  theme,

  author,
}

abstract final class BotAvatarColors {
  static List<Color> tones(ColorScheme scheme, Brightness brightness) {
    final base = HSLColor.fromColor(scheme.primary);
    final sat = (base.saturation * 0.8).clamp(0.34, 0.55);
    final light = brightness == Brightness.light;
    final l = light ? 0.68 : 0.62;
    Color tone(double shift, double s, double lightness) =>
        HSLColor.fromAHSL(1, (base.hue + shift) % 360, s.clamp(0.0, 1.0), lightness.clamp(0.0, 1.0)).toColor();
    return [
      tone(-44, sat * 0.9, l + 0.04),
      tone(-20, sat, l),
      tone(0, sat * 1.1, l - 0.04),
      tone(22, sat, l + 0.02),
      tone(46, sat * 0.85, l + 0.06),
    ];
  }
}

int _fnv(String s) {
  var h = 2166136261;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 16777619) & 0xFFFFFFFF;
  }
  return h;
}

int _mixed(String s) {
  var h = _fnv(s);
  h ^= h >> 16;
  h = (h * 0x7feb352d) & 0xFFFFFFFF;
  h ^= h >> 15;
  h = (h * 0x846ca68b) & 0xFFFFFFFF;
  return h ^ (h >> 16);
}

class BotAvatar extends StatefulWidget {
  const BotAvatar({
    super.key,
    this.id,
    this.type,
    this.state = BotAvatarState.idle,
    this.size = 64,
    this.shading = BotAvatarShading.fabric,
    this.palette = BotAvatarPalette.theme,
    this.color,
    this.ink,
    this.face,
    this.brightness,
    this.saturation,
    this.seed,
    this.speed = 1,
    this.paused = false,
    this.live,
    this.interactive = true,
    this.turn = 1,
    this.whirl = 0,
    this.jump = const BotAvatarJump(),
    this.fur = const FurStyle(),
    this.semanticLabel,
    this.excludeFromSemantics = false,
  });

  final String? id;

  final BotAvatarType? type;

  final BotAvatarState state;

  final double size;

  final BotAvatarShading shading;

  final BotAvatarPalette palette;

  final Color? color;

  final Color? ink;

  final BotAvatarFace? face;

  final double? brightness;
  final double? saturation;

  final double? seed;

  final double speed;

  final bool paused;

  final bool? live;

  final bool interactive;

  final double turn;

  final double whirl;

  final BotAvatarJump jump;

  final FurStyle fur;

  final String? semanticLabel;
  final bool excludeFromSemantics;

  static void clearStillCache() => _StillCache.clear();

  static BotAvatarType typeFor(String id) => BotAvatarType.values[_mixed(id) % BotAvatarType.values.length];

  static double seedFor(String id) => (_fnv(id) % 1000) / 1000;

  static int toneFor(String id) => (_mixed(id) ~/ BotAvatarType.values.length) % 5;

  @override
  State<BotAvatar> createState() => _BotAvatarState();
}

const _fadeIn = Duration(milliseconds: 300);
const _wakeFor = 2.2;

class _BotAvatarState extends State<BotAvatar> with SingleTickerProviderStateMixin {
  late final BotAvatarSim _sim;
  late final Ticker _ticker;
  final _frame = _Frame();
  final _rs = BotAvatarRenderState();
  Duration _last = Duration.zero;
  double _wake = 0;
  bool _shown = false;
  bool _listening = false;
  ui.Image? _still;
  String? _stillKey;

  BotAvatarType get _type => widget.type ?? (widget.id != null ? BotAvatar.typeFor(widget.id!) : BotAvatarType.clover);

  @override
  void initState() {
    super.initState();
    final seed = widget.seed ?? BotAvatar.seedFor(widget.id ?? '${identityHashCode(this)}');
    _sim = BotAvatarSim(seed.clamp(0.0, 1.0), widget.state)
      ..setTurn(widget.turn.clamp(0.0, 2.0))
      ..setJump(widget.jump);
    _ticker = createTicker(_tick);
  }

  @override
  void didUpdateWidget(BotAvatar old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) {
      _sim.setState(widget.state);
      _wake = _wakeFor;
    }
    _sim
      ..setTurn(widget.turn.clamp(0.0, 2.0))
      ..setJump(widget.jump);
  }

  @override
  void dispose() {
    _ticker.dispose();
    if (_listening) BotAvatarBakery.instance.removeListener(_landed);
    _still?.dispose();
    _rs.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _landed() {
    if (mounted) setState(() {});
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    _sim.update(dt * widget.speed);
    if (_wake > 0) _wake = math.max(0, _wake - dt);
    if (_wake == 0 && !_liveByProps && !_sim.jumping) setState(() {});
    _frame.tick();
  }

  bool get _liveByProps => widget.live ?? widget.state == BotAvatarState.working;

  void _poke() {
    _sim.poke();
    setState(() => _wake = _wakeFor);
  }

  BotAvatarLook _look(BuildContext context) {
    final type = _type;
    final preset = type.preset;
    final w = widget;
    Color picked;
    double brightness, saturation;
    if (w.color != null || w.palette == BotAvatarPalette.author) {
      picked = w.color ?? preset.color;
      brightness = w.brightness ?? preset.brightness ?? 1;
      saturation = w.saturation ?? preset.saturation ?? 1.5;
    } else {
      final theme = Theme.of(context);
      final tones = BotAvatarColors.tones(theme.colorScheme, theme.brightness);
      picked = tones[w.id != null ? BotAvatar.toneFor(w.id!) : type.index % tones.length];
      brightness = w.brightness ?? 1;
      saturation = w.saturation ?? 1;
    }
    final body = bodyColor(picked, brightness: brightness, saturation: saturation);
    return BotAvatarLook(
      type: type,
      color: body,
      ink: w.ink,
      face: w.face,
      shading: w.shading,
      vivid: saturation.clamp(1.5, 2.5) - 1.5,
      fur: w.fur,
      whirl: w.whirl.clamp(0.0, 2.0),
    );
  }

  ui.Image? _stillImage(BotAvatarLook look, double dpr) {
    final key = '${look.id}|${widget.state.name}|${widget.size}|$dpr';
    if (_stillKey == key && _still != null) return _still;
    _still?.dispose();
    _still = _StillCache.get(key, () {
      final box = widget.size, full = box * botAvatarOverscan;
      final rec = ui.PictureRecorder();
      final c = Canvas(rec)..scale(dpr);
      final rs = BotAvatarRenderState();
      paintBotAvatar(c, box, BotAvatarPose.rest(widget.state), look, rs, dpr: dpr, still: true);
      rs.dispose();
      final pic = rec.endRecording();
      final img = pic.toImageSync((full * dpr).ceil(), (full * dpr).ceil());
      pic.dispose();
      return img;
    });
    _stillKey = key;
    return _still;
  }

  @override
  Widget build(BuildContext context) {
    final look = _look(context);
    final reduced = AppMotion.reduced(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final ready = botAvatarReady(look, widget.size, dpr);
    if (ready != !_listening) {
      if (ready) {
        BotAvatarBakery.instance.removeListener(_landed);
      } else {
        BotAvatarBakery.instance.addListener(_landed);
      }
      _listening = !ready;
    }
    _shown |= ready;
    final live =
        !reduced &&
        !widget.paused &&
        widget.speed > 0 &&
        (_liveByProps || _wake > 0 || (_ticker.isActive && _sim.jumping));
    if (live && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!live && _ticker.isActive) {
      _ticker.stop();
      _wake = 0;
    }
    final box = widget.size;
    final CustomPainter painter;
    if (live || !ready) {
      _still?.dispose();
      _still = null;
      _stillKey = null;
      painter = _LivePainter(live ? _sim.pose : BotAvatarPose.rest(widget.state), look, _rs, dpr, !live, _frame);
    } else {
      painter = _StillPainter(_stillImage(look, dpr)!);
    }
    Widget child = RepaintBoundary(
      child: CustomPaint(size: Size.square(box), painter: painter),
    );
    child = AnimatedOpacity(
      opacity: _shown ? 1 : 0,
      duration: AppMotion.of(context, _fadeIn),
      curve: Curves.easeOut,
      child: child,
    );
    if (widget.interactive && !reduced && !widget.paused) {
      child = GestureDetector(behavior: HitTestBehavior.opaque, onTap: _poke, child: child);
    }
    if (widget.excludeFromSemantics) return child;
    return Semantics(
      image: true,
      label: widget.semanticLabel ?? '${_type.preset.label} bot, ${botAvatarStateLabels[widget.state]}',
      child: ExcludeSemantics(child: child),
    );
  }
}

class _Frame extends ChangeNotifier {
  void tick() => notifyListeners();
}

Offset _origin(double box) =>
    Offset(-box * (botAvatarOverscan - 1) / 2, -box * ((botAvatarOverscan - 1) / 2 + botAvatarRise));

class _LivePainter extends CustomPainter {
  _LivePainter(this.pose, this.look, this.rs, this.dpr, this.still, Listenable frame) : super(repaint: frame);

  final BotAvatarPose pose;
  final BotAvatarLook look;
  final BotAvatarRenderState rs;
  final double dpr;
  final bool still;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(_origin(size.width).dx, _origin(size.width).dy);
    paintBotAvatar(canvas, size.width, pose, look, rs, dpr: dpr, still: still);
  }

  @override
  bool shouldRepaint(_LivePainter old) =>
      old.look.id != look.id || old.dpr != dpr || !identical(old.pose, pose) || old.still != still;
}

class _StillPainter extends CustomPainter {
  _StillPainter(this.image);

  final ui.Image image;

  @override
  void paint(Canvas canvas, Size size) {
    final o = _origin(size.width), full = size.width * botAvatarOverscan;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTWH(o.dx, o.dy, full, full),
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_StillPainter old) => !old.image.isCloneOf(image);
}

abstract final class _StillCache {
  static final _images = <String, ui.Image>{};

  static void clear() {
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
  }

  static ui.Image get(String key, ui.Image Function() make) {
    var img = _images.remove(key);
    img ??= make();
    _images[key] = img;
    while (_images.length > 96) {
      _images.remove(_images.keys.first)!.dispose();
    }
    return img.clone();
  }
}
