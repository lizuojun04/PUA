// Portions derived from Libraries.dev Image (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:flutter/painting.dart';

import 'reveal.dart';

enum ImageGenerationPhase { idle, reveal, visible, hide }

class FxCycle {
  FxCycle({required this.reveal, required this.load, required this.onPhase, this.onError, this.fadeOutMs = 300});

  final FxReveal reveal;

  final Future<RevealImage> Function(ImageProvider src) load;
  final void Function(ImageGenerationPhase phase, ImageProvider? src) onPhase;
  final void Function(Object error, StackTrace? stack)? onError;

  final double fadeOutMs;

  ImageGenerationPhase phase = ImageGenerationPhase.idle;

  ImageProvider? currentSrc;

  Timer? _timer;
  bool _running = false;
  bool _disposed = false;

  void _emit(ImageGenerationPhase p) {
    phase = p;
    onPhase(p, currentSrc);
  }

  void _clearTimer() {
    _timer?.cancel();
    _timer = null;
  }

  bool get _handingOff => phase == ImageGenerationPhase.reveal && reveal.phase == RevealPhase.boil;

  void triggerOnce(ImageProvider src) {
    if (phase != ImageGenerationPhase.idle && !_handingOff) return;
    _clearTimer();
    _running = true;
    currentSrc = src;
    load(src).then(
      (img) {
        if (_disposed || !_running || currentSrc != src) {
          img.dispose();
          return;
        }
        reveal.startReveal(img, () {
          if (!_running) return;
          _emit(ImageGenerationPhase.visible);
          _clearTimer();
        });
        _emit(ImageGenerationPhase.reveal);
      },
      onError: (Object error, StackTrace stack) {
        if (_disposed || currentSrc != src) return;
        currentSrc = null;
        _running = false;
        onError?.call(error, stack);
      },
    );
  }

  void cancel() {
    currentSrc = null;
    _running = false;
    if (_handingOff) {
      reveal.dropPending();
      _emit(ImageGenerationPhase.idle);
    }
  }

  void triggerHide() {
    if (phase != ImageGenerationPhase.reveal &&
        phase != ImageGenerationPhase.visible &&
        reveal.phase != RevealPhase.boil) {
      return;
    }
    _running = false;
    _emit(ImageGenerationPhase.hide);
    reveal.startHide(fadeOutMs);
    _clearTimer();
    _timer = Timer(Duration(microseconds: (fadeOutMs * 1000).round()), () {
      _timer = null;
      currentSrc = null;
      _emit(ImageGenerationPhase.idle);
    });
  }

  void triggerBoil() {
    if (phase != ImageGenerationPhase.reveal && phase != ImageGenerationPhase.visible) return;
    _clearTimer();
    reveal.startBoil();
    currentSrc = null;
    _running = false;
    _emit(ImageGenerationPhase.idle);
  }

  void stop() {
    _running = false;
    _clearTimer();
    reveal.clear();
    currentSrc = null;
    phase = ImageGenerationPhase.idle;
  }

  void dispose() {
    _disposed = true;
    _running = false;
    _clearTimer();
  }
}
