import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';

abstract final class StartupTrace {
  static const _channel = MethodChannel('dsh/startup');

  @visibleForTesting
  static Duration limit = const Duration(seconds: 4);

  static bool get _on => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static bool _over = false;
  static String? _last;

  static void mark(String stage) {
    if (!_on || _over || stage == _last) return;
    _last = stage;
    debugPrint('[dsh-startup] $stage');
    unawaited(_send('mark', stage));
  }

  static void error(String message) {
    final line = message.split('\n').first;
    mark('error: ${line.length > 160 ? '${line.substring(0, 159)}…' : line}');
  }

  static void finished() {
    if (!_on || _over) return;
    _over = true;
    unawaited(_send('finished', null));
  }

  static Future<void> step(String name, Future<Object?> Function() run, {void Function()? onLate}) async {
    if (!_on) {
      await run();
      return;
    }
    mark('$name…');
    try {
      await run().timeout(limit);
      mark('$name ok');
    } on TimeoutException {
      onLate?.call();
      mark('$name timed out');
    } on Object catch (error) {
      mark('$name failed: $error');
    }
  }

  @visibleForTesting
  static void reset() {
    _over = false;
    _last = null;
  }

  static Future<void> _send(String method, String? stage) async {
    try {
      await _channel.invokeMethod<void>(method, stage);
    } on Object catch (_) {}
  }
}
