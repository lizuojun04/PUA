import 'dart:io' show Platform;

import 'package:flutter/services.dart' show BinaryMessenger;
import 'package:flutter/widgets.dart';

import '../../clipboard/paste_button_messenger.dart';
import '../../desktop/channels.dart';
import '../../desktop/wheel_scroll.dart';

class FrameClock {
  FrameClock({this.maxStep = const Duration(milliseconds: 34)});

  static final instance = FrameClock();

  final Duration maxStep;

  bool enabled = false;

  Duration? _last;
  Duration _skipped = Duration.zero;

  Duration adjust(Duration raw) {
    final last = _last;
    _last = raw;
    if (enabled && last != null) {
      final step = raw - last;
      if (step > maxStep) _skipped += step - maxStep;
    }
    return raw - _skipped;
  }

  @visibleForTesting
  void reset() {
    _last = null;
    _skipped = Duration.zero;
    enabled = false;
  }
}

class SteadyFrameBinding extends WidgetsFlutterBinding {
  @override
  void handleBeginFrame(Duration? rawTimeStamp) {
    super.handleBeginFrame(rawTimeStamp == null ? null : FrameClock.instance.adjust(rawTimeStamp));
  }

  static double wheelFactor = 1;
  static int wheelDuration = 0;
  late final _wheel = WheelScroll(super.handlePointerEvent);

  @override
  void handlePointerEvent(PointerEvent event) {
    if (wheelDuration == 0 && wheelFactor == 1) return super.handlePointerEvent(event);
    _wheel.handle(event, factor: wheelFactor, durationMs: wheelDuration);
  }

  @override
  BinaryMessenger createBinaryMessenger() =>
      withDesktopChannels(clipboardMessengerFor(Platform.operatingSystem, super.createBinaryMessenger()));
}
