import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/motion.dart';
import 'fluid_bits.dart';

class TextScramble extends StatefulWidget {
  const TextScramble(
    this.text, {
    super.key,
    this.style,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.duration = const Duration(milliseconds: 220),
    this.step = const Duration(milliseconds: 35),
    this.textAlign,
    this.softWrap,
    this.animateOnMount = false,
  });

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow overflow;
  final Duration duration;
  final Duration step;
  final TextAlign? textAlign;
  final bool? softWrap;

  final bool animateOnMount;

  @override
  State<TextScramble> createState() => _TextScrambleState();
}

const _cjkPool = '一二三文语思行点线光风影时明清静合序解';
const _upperPool = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
const _lowerPool = 'abcdefghijklmnopqrstuvwxyz';
const _digitPool = '0123456789';

bool _isCjkIdeograph(int cp) => (cp >= 0x4E00 && cp <= 0x9FFF) || (cp >= 0x3400 && cp <= 0x4DBF);
bool _isAsciiDigit(int cp) => cp >= 0x30 && cp <= 0x39;
bool _isAsciiUpper(int cp) => cp >= 0x41 && cp <= 0x5A;
bool _isAsciiLower(int cp) => cp >= 0x61 && cp <= 0x7A;

@visibleForTesting
String scrambleTextFrame(String target, double progress, {math.Random? random}) {
  if (target.isEmpty || progress >= 1.0) return target;
  final runes = target.runes.toList(growable: false);
  final resolved = (runes.length * progress.clamp(0.0, 1.0)).floor();
  if (resolved >= runes.length) return target;

  final rng = random ?? math.Random();
  final cjkPoolRunes = <int>[
    for (var i = resolved; i < runes.length; i++)
      if (_isCjkIdeograph(runes[i])) runes[i],
    ..._cjkPool.runes,
  ];
  final upperRunes = _upperPool.runes.toList(growable: false);
  final lowerRunes = _lowerPool.runes.toList(growable: false);
  final digitRunes = _digitPool.runes.toList(growable: false);

  int pick(List<int> pool, int current) {
    if (pool.length <= 1) return pool.first;
    var candidate = pool[rng.nextInt(pool.length)];
    if (candidate == current) {
      candidate = pool[(pool.indexOf(candidate) + 1) % pool.length];
    }
    return candidate;
  }

  final out = List<int>.filled(runes.length, 0);
  for (var i = 0; i < runes.length; i++) {
    final cp = runes[i];
    if (i < resolved) {
      out[i] = cp;
    } else if (_isCjkIdeograph(cp)) {
      out[i] = pick(cjkPoolRunes, cp);
    } else if (_isAsciiDigit(cp)) {
      out[i] = pick(digitRunes, cp);
    } else if (_isAsciiUpper(cp)) {
      out[i] = pick(upperRunes, cp);
    } else if (_isAsciiLower(cp)) {
      out[i] = pick(lowerRunes, cp);
    } else {
      out[i] = cp;
    }
  }
  return String.fromCharCodes(out);
}

class _TextScrambleState extends State<TextScramble> {
  final _random = math.Random();
  Timer? _timer;
  String? _display;
  bool _mountedOnce = false;

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _display = null;
  }

  void _start() {
    _timer?.cancel();
    _timer = null;
    if (widget.text.isEmpty || widget.duration <= Duration.zero) {
      _display = null;
      return;
    }
    final stepMs = math.max(16, widget.step.inMilliseconds);
    final totalSteps = math.max(1, (widget.duration.inMilliseconds / stepMs).ceil());
    var tick = 0;
    _display = scrambleTextFrame(widget.text, 0, random: _random);
    _timer = Timer.periodic(Duration(milliseconds: stepMs), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      tick++;
      if (tick >= totalSteps) {
        timer.cancel();
        _timer = null;
        setState(() => _display = null);
      } else {
        setState(() => _display = scrambleTextFrame(widget.text, tick / totalSteps, random: _random));
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = AppMotion.textScramble(context);
    if (!enabled) {
      if (_timer != null || _display != null) {
        _cancel();
      }
      _mountedOnce = true;
      return;
    }
    if (!_mountedOnce) {
      _mountedOnce = true;
      if (widget.animateOnMount && widget.text.isNotEmpty) {
        _start();
      }
    }
  }

  @override
  void didUpdateWidget(TextScramble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text == widget.text) return;
    if (AppMotion.textScramble(context)) {
      _start();
    } else {
      _cancel();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _plainText(String value) => Text(
    value,
    style: widget.style,
    maxLines: widget.maxLines,
    overflow: widget.overflow,
    textAlign: widget.textAlign,
    softWrap: widget.softWrap,
  );

  @override
  Widget build(BuildContext context) {
    final finalText = _plainText(widget.text);
    if (!AppMotion.textScramble(context)) {
      return FluidTextSwap(value: widget.text, child: finalText);
    }
    final display = _display;
    if (display == null) return finalText;
    return Semantics(
      label: widget.text,
      excludeSemantics: true,
      child: Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          Opacity(opacity: 0, child: finalText),
          Positioned.fill(child: _plainText(display)),
        ],
      ),
    );
  }
}
