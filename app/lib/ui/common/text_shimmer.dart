import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/motion.dart';

class TextShimmer extends StatefulWidget {
  const TextShimmer(
    this.text, {
    super.key,
    this.style,
    this.active = true,
    this.exclusive = false,
    this.sweep = const Duration(seconds: 1),
    this.period = const Duration(seconds: 4),
    this.lead = const Duration(milliseconds: 600),
    this.baseColor,
    this.highlightColor,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.textAlign,
  });

  final String text;
  final TextStyle? style;
  final bool active;

  final bool exclusive;
  final Duration sweep;
  final Duration period;
  final Duration lead;
  final Color? baseColor;
  final Color? highlightColor;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  final TextAlign? textAlign;

  @override
  State<TextShimmer> createState() => _TextShimmerState();
}

class _TextShimmerState extends State<TextShimmer> with SingleTickerProviderStateMixin {
  static _TextShimmerState? _owner;

  AnimationController? _sweep;
  Timer? _timer;
  bool _running = false;

  void _sync() {
    final shouldRun = widget.active && AppMotion.textShimmer(context);
    if (shouldRun == _running) return;
    _running = shouldRun;
    if (shouldRun) {
      _start();
    } else {
      _stop();
    }
  }

  void _start() {
    _timer?.cancel();
    _sweep ??= AnimationController(vsync: this, duration: widget.sweep);
    _sweep!.duration = widget.sweep;
    _timer = Timer(widget.lead, () {
      if (!mounted || !_running) return;
      _timer = Timer.periodic(widget.period, (_) => _play());
      if (widget.exclusive) {
        _owner?._yieldOwnership();
        _owner = this;
      }
      _play();
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _sweep?.reset();
    _release();
  }

  void _yieldOwnership() {
    _sweep?.reset();
  }

  void _play() {
    if (!mounted || !_running) return;
    if (widget.exclusive) {
      _owner ??= this;
      if (!identical(_owner, this)) return;
    }
    unawaited(_sweep!.forward(from: 0));
  }

  void _release() {
    if (identical(_owner, this)) _owner = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(TextShimmer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sweep != widget.sweep) {
      _sweep?.duration = widget.sweep;
    }
    if (oldWidget.exclusive && !widget.exclusive) {
      _release();
    }
    final scheduleChanged =
        oldWidget.exclusive != widget.exclusive || oldWidget.period != widget.period || oldWidget.lead != widget.lead;
    if (oldWidget.active != widget.active) {
      _sync();
    } else if (_running && scheduleChanged) {
      _stop();
      _start();
    }
  }

  @override
  void dispose() {
    _running = false;
    _timer?.cancel();
    _sweep?.dispose();
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = Text(
      widget.text,
      style: widget.style,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      softWrap: widget.softWrap,
      textAlign: widget.textAlign,
    );
    final sweep = _sweep;
    if (!_running || sweep == null || _timer == null) return label;

    final scheme = Theme.of(context).colorScheme;
    final base =
        widget.baseColor ?? widget.style?.color ?? DefaultTextStyle.of(context).style.color ?? scheme.onSurfaceVariant;
    final highlight =
        widget.highlightColor ??
        (base.toARGB32() == scheme.onSurface.toARGB32() ? Color.lerp(base, scheme.surface, 0.42)! : scheme.onSurface);

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: sweep,
        child: label,
        builder: (context, child) {
          if (!sweep.isAnimating) return child!;
          return ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (rect) =>
                LinearGradient(colors: [base, highlight, base])
                    .createShader(Rect.fromLTWH((2 * sweep.value - 1) * rect.width, 0, rect.width, rect.height)),
            child: child,
          );
        },
      ),
    );
  }
}
